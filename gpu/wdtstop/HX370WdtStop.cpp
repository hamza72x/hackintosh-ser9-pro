// HX370WdtStop: stops the AMD FCH hardware watchdog that OpenCore's WdtArm.efi starts at every boot.
// Injected by OpenCore (Boot KC, depends only on KPIs): no approval, no SIP change.
//
// Normal boot (no "hxtest=1" in boot-args): stop the watchdog at once.
// GPU test boot ("hxtest=1", set one-shot together with nmxamd=1 and removed again by local.hx370.gpu-oneshot): never
// stop it. Every test boot ends with a chipset reset after 300 s (WdtArm.efi), frozen or not, so no test can leave the
// machine stuck without a working network; the result is read afterwards from NMXGPU's NVRAM breadcrumbs.
//
// Registers (sp5100_tco, tools/wdt.py): watchdog at 0xFEB00000 (alias 0xFED80B00), CONTROL +0 (bit0 start/stop,
// bit7 trigger), COUNT +4. Stopping = CONTROL with bit0 cleared (tco_timer_stop).
#include <IOKit/IOService.h>
#include <IOKit/IOLib.h>
#include <IOKit/IOMemoryDescriptor.h>
#include <kern/thread_call.h>

class HX370WdtStop : public IOService {
    OSDeclareDefaultStructors(HX370WdtStop)
    thread_call_t fCall = nullptr;
public:
    bool start(IOService *provider) override;
    void stop(IOService *provider) override;
    static void later(thread_call_param_t p0, thread_call_param_t);
    static bool stopWatchdog(const char *why);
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

void HX370WdtStop::later(thread_call_param_t, thread_call_param_t)
{
    stopWatchdog("GPU test boot healthy for 150 s");
}

bool HX370WdtStop::start(IOService *provider)
{
    if (!IOService::start(provider)) return false;
    int test = 0;
    if (!(PE_parse_boot_argn("hxtest", &test, sizeof(test)) && test)) {
        stopWatchdog("normal boot");
        return true;
    }
    IOLog("HX370WdtStop: GPU test boot (hxtest=1): watchdog left running, the chipset resets this boot\n");
    registerService();
    return true;
}

void HX370WdtStop::stop(IOService *provider)
{
    if (fCall) { thread_call_cancel(fCall); thread_call_free(fCall); fCall = nullptr; }
    IOService::stop(provider);
}
