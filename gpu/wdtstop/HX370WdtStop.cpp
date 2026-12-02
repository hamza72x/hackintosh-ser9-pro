// HX370WdtStop: stops the AMD FCH hardware watchdog that OpenCore's WdtArm.efi starts at every boot.
// Injected by OpenCore (Boot KC, depends only on KPIs): no approval, no SIP change.
//
// Normal boot (no "hxtest=1" in boot-args): stop the watchdog at once.
// GPU test boot ("hxtest=1", set one-shot together with nmxamd=1 and removed again by local.hx370.gpu-oneshot): never
// stop it, but let user space restart its 300 s countdown through sysctl debug.hx370_wdt_pet (write any value).
// The LaunchDaemon local.hx370.wdt-pet does that every 20 s while the default gateway answers a ping, so a test boot
// that is healthy and reachable over SSH stays up for live work, and one that freezes or loses the network is reset
// by the chipset within 300 s. Its result is read afterwards from NMXGPU's NVRAM breadcrumbs.
// The kernel also decides on its own (TRIED #72): at 150 s, if NMXGPU's framebuffer (NMXAMDFB) is up, the takeover
// that can freeze (~36 s) is over, so the watchdog stops. Without this, a boot that waits at the FileVault password
// (daemons on the locked data volume can't run, nothing pets) was reset every 5 minutes.
//
// Registers (sp5100_tco, tools/wdt.py): watchdog at 0xFEB00000 (alias 0xFED80B00), CONTROL +0 (bit0 start/stop,
// bit7 trigger), COUNT +4. Stopping = CONTROL with bit0 cleared (tco_timer_stop).
#include <IOKit/IOService.h>
#include <IOKit/IOLib.h>
#include <IOKit/IOMemoryDescriptor.h>
#include <kern/thread_call.h>
#include <sys/sysctl.h>
#include <sys/errno.h>

class HX370WdtStop : public IOService {
    OSDeclareDefaultStructors(HX370WdtStop)
    thread_call_t fCall = nullptr;
public:
    bool start(IOService *provider) override;
    void stop(IOService *provider) override;
    static void later(thread_call_param_t p0, thread_call_param_t);
    static bool stopWatchdog(const char *why);
    static bool pet();
};
OSDefineMetaClassAndStructors(HX370WdtStop, IOService)

static bool readBase(IOPhysicalAddress base, uint32_t *ctl, IOMemoryMap **out)
{
    IOMemoryDescriptor *md = IOMemoryDescriptor::withPhysicalAddress(base, 8, kIODirectionInOut);
    if (!md) return false;
    IOMemoryMap *m = md->map(kIOMapInhibitCache);
    md->release();
    if (!m) return false;
    *ctl = *(volatile uint32_t *)m->getVirtualAddress();
    *out = m;
    return true;
}

bool HX370WdtStop::stopWatchdog(const char *why)
{
    static const IOPhysicalAddress bases[] = {0xFEB00000ULL, 0xFED80B00ULL};
    for (IOPhysicalAddress base : bases) {
        uint32_t c = 0; IOMemoryMap *m = nullptr;
        if (!readBase(base, &c, &m)) continue;
        if (c == 0xFFFFFFFFu) { m->release(); continue; }   // not decoded at this address
        volatile uint32_t *ctl = (volatile uint32_t *)m->getVirtualAddress();
        if (c & 1u) *ctl = c & ~1u;                         // clear START: the countdown stops
        uint32_t after = *ctl;
        IOLog("HX370WdtStop: %s: watchdog at 0x%llx control 0x%08x -> 0x%08x\n", why, (unsigned long long)base, c, after);
        m->release();
        return (after & 1u) == 0;
    }
    IOLog("HX370WdtStop: %s: no watchdog found\n", why);
    return false;
}

// restart the countdown: CONTROL with TRIGGER (bit 7) set, only while the watchdog runs (sp5100_tco tco_timer_ping)
bool HX370WdtStop::pet()
{
    static const IOPhysicalAddress bases[] = {0xFEB00000ULL, 0xFED80B00ULL};
    for (IOPhysicalAddress base : bases) {
        uint32_t c = 0; IOMemoryMap *m = nullptr;
        if (!readBase(base, &c, &m)) continue;
        if (c == 0xFFFFFFFFu) { m->release(); continue; }
        bool running = c & 1u;
        if (running) *(volatile uint32_t *)m->getVirtualAddress() = c | 0x80u;
        m->release();
        return running;
    }
    return false;
}

static int hxPetHandler SYSCTL_HANDLER_ARGS
{
    int v = 0;
    int err = sysctl_handle_int(oidp, &v, 0, req);
    if (err || !req->newptr) return err;
    return HX370WdtStop::pet() ? 0 : ENODEV;
}
SYSCTL_PROC(_debug, OID_AUTO, hx370_wdt_pet, CTLTYPE_INT | CTLFLAG_RW | CTLFLAG_LOCKED, nullptr, 0, hxPetHandler, "I",
            "HX370: restart the FCH watchdog countdown (GPU test boots only)");

// stop the watchdog for good on this boot (local.hx370.gpu-default writes it once a GPU boot is healthy, so a network
// outage later can't reset a working machine)
static int hxStopHandler SYSCTL_HANDLER_ARGS
{
    int v = 0;
    int err = sysctl_handle_int(oidp, &v, 0, req);
    if (err || !req->newptr) return err;
    return HX370WdtStop::stopWatchdog("GPU boot healthy (debug.hx370_wdt_stop)") ? 0 : ENODEV;
}
SYSCTL_PROC(_debug, OID_AUTO, hx370_wdt_stop, CTLTYPE_INT | CTLFLAG_RW | CTLFLAG_LOCKED, nullptr, 0, hxStopHandler, "I",
            "HX370: stop the FCH watchdog for the rest of this boot");
static bool hxPetRegistered;

void HX370WdtStop::later(thread_call_param_t, thread_call_param_t)
{
    OSDictionary *m = IOService::serviceMatching("NMXAMDFB");
    IOService *fb = m ? IOService::copyMatchingService(m) : nullptr;
    if (m) m->release();
    bool up = fb && fb->getProperty("NMXScanoutBridgeVersion");
    if (fb) fb->release();
    if (up) stopWatchdog("GPU test boot: NMXGPU's framebuffer is up at 150 s");
    else IOLog("HX370WdtStop: GPU test boot: no NMXGPU framebuffer at 150 s, watchdog left running\n");
}

// FCH::PM::S5_RESET_STATUS (PMx0C0, ACPI MMIO 0xFED80300 + 0xC0): why the last power-off or reset happened (the
// register Linux prints as "Previous system reset reason"). Read once and published, for the shutdown->restart
// investigation (TRIED #86).
static void logS5ResetStatus(IOService *svc)
{
    IOMemoryDescriptor *md = IOMemoryDescriptor::withPhysicalAddress(0xFED80300ULL + 0xC0, 4, kIODirectionIn);
    if (!md) return;
    IOMemoryMap *m = md->map(kIOMapInhibitCache);
    md->release();
    if (!m) return;
    uint32_t v = *(volatile uint32_t *)m->getVirtualAddress();
    m->release();
    static const char *bit[32] = {"ThermalTrip", "FourSecondPwrBtn", "Shutdown", "ThermalTripFromTemp",
        "RemotePowerDownFromASF", "ShutDownFan0", nullptr, nullptr, nullptr, nullptr, nullptr, nullptr, nullptr, nullptr,
        nullptr, nullptr, "UserRst", "SoftPciRst", "DoInit", "DoReset", "DoFullReset", "SleepReset", "KbReset",
        "LtReset", "FailBootRst", "WatchdogIssueReset", "RemoteResetFromASF", "SyncFlood", "HangReset",
        "EcWatchdogRst", nullptr, nullptr};
    char txt[256] = ""; size_t n = 0;
    for (int i = 0; i < 32 && n < sizeof(txt) - 32; i++)
        if (v & (1u << i)) n += snprintf(txt + n, sizeof(txt) - n, "%s%s", n ? " " : "", bit[i] ? bit[i] : "bit");
    svc->setProperty("S5ResetStatus", (unsigned long long)v, 32);
    svc->setProperty("S5ResetReason", txt);
    IOLog("HX370WdtStop: previous reset/power-off reason (FCH S5_RESET_STATUS) 0x%08x: %s\n", v, txt);
}

bool HX370WdtStop::start(IOService *provider)
{
    if (!IOService::start(provider)) return false;
    logS5ResetStatus(this);
    registerService();
    int test = 0;
    if (!(PE_parse_boot_argn("hxtest", &test, sizeof(test)) && test)) {
        stopWatchdog("normal boot");
        return true;
    }
    sysctl_register_oid(&sysctl__debug_hx370_wdt_pet); sysctl_register_oid(&sysctl__debug_hx370_wdt_stop); hxPetRegistered = true;
    fCall = thread_call_allocate(&HX370WdtStop::later, this);
    if (fCall) { uint64_t dl; clock_interval_to_deadline(150, kSecondScale, &dl); thread_call_enter_delayed(fCall, dl); }
    IOLog("HX370WdtStop: GPU test boot (hxtest=1): watchdog left running; debug.hx370_wdt_pet restarts it\n");
    return true;
}

void HX370WdtStop::stop(IOService *provider)
{
    if (hxPetRegistered) { sysctl_unregister_oid(&sysctl__debug_hx370_wdt_pet); sysctl_unregister_oid(&sysctl__debug_hx370_wdt_stop); hxPetRegistered = false; }
    if (fCall) { thread_call_cancel(fCall); thread_call_free(fCall); fCall = nullptr; }
    IOService::stop(provider);
}
