// HX370PCIProbe: diagnostic for the onboard RTL8125 (10EC:8125) and AX200 (8086:2723). On macOS 26 both have an
// empty "Capability Offsets" (every other endpoint is parsed), so no driver finds MSI or power management. This
// kext reads their config space and walks the capability list itself, at probe and again 30 s and 90 s later, and
// publishes what it saw (HX370Cfg@<t>: first 64 bytes, HX370Caps@<t>: id@offset list, HX370PM@<t>: PMCSR).
// Own match category, so it never competes with the real drivers. Read-only. OpenCore-injected (IOPCIFamily is in
// the Boot KC). TRIED #87.
#include <IOKit/IOService.h>
#include <IOKit/IOLib.h>
#include <IOKit/pci/IOPCIDevice.h>
#include <kern/thread_call.h>

class HX370PCIProbe : public IOService {
    OSDeclareDefaultStructors(HX370PCIProbe)
    IOPCIDevice *fDev = nullptr;
    thread_call_t fCall = nullptr;
    int fRound = 0;
public:
    IOService *probe(IOService *provider, SInt32 *score) override;
    bool start(IOService *provider) override;
    void stop(IOService *provider) override;
    void snapshot(const char *when);
    void tryRecover();
    static void later(thread_call_param_t p0, thread_call_param_t);
};
OSDefineMetaClassAndStructors(HX370PCIProbe, IOService)

void HX370PCIProbe::snapshot(const char *when)
{
    IOPCIDevice *d = fDev;
    if (!d) return;
    char hex[64 * 2 + 1]; char caps[256] = ""; size_t n = 0;
    uint8_t cfg[64];
    for (int i = 0; i < 64; i += 4) { uint32_t v = d->configRead32(i); memcpy(cfg + i, &v, 4); }
    for (int i = 0; i < 64; i++) snprintf(hex + 2 * i, 3, "%02x", cfg[i]);
    uint16_t status = d->configRead16(0x06);
    uint8_t ptr = d->configRead8(0x34);
    uint16_t pmcsr = 0xFFFF;
    for (int guard = 0; ptr >= 0x40 && ptr != 0xFF && guard < 48 && n < sizeof(caps) - 16; guard++) {
        uint8_t id = d->configRead8(ptr), next = d->configRead8(ptr + 1);
        if (id == 0x01) pmcsr = d->configRead16(ptr + 4);
        n += snprintf(caps + n, sizeof(caps) - n, "%s%02x@%02x", n ? " " : "", id, ptr);
        ptr = next & 0xFC;
    }
    char k[32];
    snprintf(k, sizeof k, "HX370Cfg@%s", when);  setProperty(k, hex);
    snprintf(k, sizeof k, "HX370Caps@%s", when); setProperty(k, caps);
    snprintf(k, sizeof k, "HX370PM@%s", when);   setProperty(k, (unsigned long long)pmcsr, 16);
    IOLog("HX370PCIProbe: %s %04x:%04x status 0x%04x cap_ptr 0x%02x caps [%s] pmcsr 0x%04x cfg %s\n", when,
          d->configRead16(0), d->configRead16(2), status, d->configRead8(0x34), caps, pmcsr, hex);
}

// The root port (provider of the IOPCI2PCIBridge above us). Its PCIe capability is at 0x58 on these AMD GPP ports.
static IOPCIDevice *rootPortOf(IOPCIDevice *d)
{
    IORegistryEntry *b = d->getParentEntry(gIOServicePlane);           // IOPCI2PCIBridge "IOPP"
    return b ? OSDynamicCast(IOPCIDevice, b->getParentEntry(gIOServicePlane)) : nullptr;
}

void HX370PCIProbe::tryRecover()
{
    IOPCIDevice *d = fDev, *rp = d ? rootPortOf(d) : nullptr;
    if (!rp) { IOLog("HX370PCIProbe: no root port found\n"); return; }
    uint8_t pcie = 0;
    for (uint8_t ptr = rp->configRead8(0x34) & 0xFC, g = 0; ptr >= 0x40 && g < 48; g++) {
        if (rp->configRead8(ptr) == 0x10) { pcie = ptr; break; }
        ptr = rp->configRead8(ptr + 1) & 0xFC;
    }
    char k[48];
    uint32_t bus = rp->configRead32(0x18); uint16_t bctl = rp->configRead16(0x3E);
    uint16_t lctl = pcie ? rp->configRead16(pcie + 0x10) : 0, lsts = pcie ? rp->configRead16(pcie + 0x12) : 0;
    uint16_t dctl = pcie ? rp->configRead16(pcie + 0x08) : 0;
    snprintf(k, sizeof k, "RP bus 0x%08x bctl 0x%04x lctl 0x%04x lsts 0x%04x dctl 0x%04x", bus, bctl, lctl, lsts, dctl);
    setProperty("HX370RootPort", k);
    IOLog("HX370PCIProbe: root port %s, device id 0x%08x\n", k, d->configRead32(0));
    if (d->configRead32(0) != 0xFFFFFFFFu) { setProperty("HX370Recover", "not needed"); return; }
    if (pcie) {                                                           // (b) retrain the link
        rp->configWrite16(pcie + 0x10, lctl | (1u << 5));
        IOSleep(500);
        uint32_t id = d->configRead32(0);
        IOLog("HX370PCIProbe: after link retrain: id 0x%08x lsts 0x%04x\n", id, rp->configRead16(pcie + 0x12));
        if (id != 0xFFFFFFFFu) { setProperty("HX370Recover", "link retrain"); snapshot("retrain"); return; }
    }
    rp->configWrite16(0x3E, bctl | (1u << 6));                            // (c) secondary bus reset pulse
    IOSleep(5);
    rp->configWrite16(0x3E, bctl & ~(1u << 6));
    IOSleep(1000);
    uint32_t id = d->configRead32(0);
    IOLog("HX370PCIProbe: after secondary bus reset: id 0x%08x lsts 0x%04x\n", id, pcie ? rp->configRead16(pcie + 0x12) : 0);
    setProperty("HX370Recover", id != 0xFFFFFFFFu ? "secondary bus reset" : "still dead");
    if (id != 0xFFFFFFFFu) snapshot("sbr");
}

void HX370PCIProbe::later(thread_call_param_t p0, thread_call_param_t)
{
    HX370PCIProbe *me = (HX370PCIProbe *)p0;
    me->fRound++;
    me->snapshot(me->fRound == 1 ? "30s" : "90s");
    if (me->fRound == 1) me->tryRecover();
    if (me->fRound == 1 && me->fCall) {
        uint64_t dl; clock_interval_to_deadline(60, kSecondScale, &dl); thread_call_enter_delayed(me->fCall, dl);
    }
}

IOService *HX370PCIProbe::probe(IOService *provider, SInt32 *score)
{
    fDev = OSDynamicCast(IOPCIDevice, provider);
    if (fDev) snapshot("probe");
    return IOService::probe(provider, score);
}

bool HX370PCIProbe::start(IOService *provider)
{
    if (!IOService::start(provider)) return false;
    fDev = OSDynamicCast(IOPCIDevice, provider);
    snapshot("start");
    fCall = thread_call_allocate(&HX370PCIProbe::later, this);
    if (fCall) { uint64_t dl; clock_interval_to_deadline(30, kSecondScale, &dl); thread_call_enter_delayed(fCall, dl); }
    registerService();
    return true;
}

void HX370PCIProbe::stop(IOService *provider)
{
    if (fCall) { thread_call_cancel(fCall); thread_call_free(fCall); fCall = nullptr; }
    IOService::stop(provider);
}
