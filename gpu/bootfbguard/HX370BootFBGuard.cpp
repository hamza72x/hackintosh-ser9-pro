// HX370BootFBGuard: on GPU boots (boot-arg nmxamd=1) keep Apple's generic boot framebuffer (IONDRVFramebuffer,
// ".Display_boot") off the Radeon 890M, so NMXGPU's NMXAMDFB is the only framebuffer on it.
//
// Without it both attach to the same PCI device: CoreDisplay binds the desktop to the generic one, which has no GPU
// display pipe, so WindowServer renders on the GPU but never presents (NMXAccel: 0 display transactions, frozen
// screen), and the phantom second display gives an 8192x4320 virtual canvas (docs/TRIED.md #50-54). GA403WM renames the
// device "#display" for the same reason; we can't, since normal boots (no NMXGPU) need the generic framebuffer.
//
// How: match the GPU's "display" node in the IOFramebuffer match category with a higher probe score than
// IONDRVFramebuffer. Only one driver per category attaches, so when probe() accepts (nmxamd=1) the generic driver never
// starts; when it declines (normal boot) matching falls through to IONDRVFramebuffer as before.
// Injected by OpenCore (depends only on KPIs): no approval, no SIP change.
#include <IOKit/IOService.h>
#include <IOKit/IOLib.h>

class HX370BootFBGuard : public IOService {
    OSDeclareDefaultStructors(HX370BootFBGuard)
public:
    IOService *probe(IOService *provider, SInt32 *score) override;
    bool start(IOService *provider) override;
};
OSDefineMetaClassAndStructors(HX370BootFBGuard, IOService)

IOService *HX370BootFBGuard::probe(IOService *provider, SInt32 *score)
{
    int amd = 0;
    if (!(PE_parse_boot_argn("nmxamd", &amd, sizeof(amd)) && amd)) return nullptr;   // normal boot: generic FB as usual
    return IOService::probe(provider, score) ? this : nullptr;
}

bool HX370BootFBGuard::start(IOService *provider)
{
    if (!IOService::start(provider)) return false;
    IOLog("HX370BootFBGuard: GPU boot (nmxamd=1): holding the IOFramebuffer slot of %s so the generic boot framebuffer "
          "stays off the 890M; NMXGPU's framebuffer is the only display\n", provider->getName());
    return true;
}
