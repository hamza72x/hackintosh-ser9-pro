# NMXAccel: defer start until NMXGPU's framebuffer (NMXAMDFB) has published, i.e. its first modeset is done.
import sys
from pathlib import Path
p = Path(sys.argv[1]); s = p.read_text()
def once(a, b, where="after"):
    global s
    assert s.count(a) == 1, ("not unique", a[:70], s.count(a))
    s = s.replace(a, a + b if where == "after" else b + a)
helper = r'''
/* hx370: NMXAccel's family start overlapping NMXGPU's first 4K modeset hangs the machine (0 of 2 boots survive; NMXGPU
 * alone: 4 of 6). Start only once NMXAMDFB has published (its first modeset is done); until then decline and let a
 * one-time publish notification re-offer the PCI device. */
static IONotifier *hxDeferNote;
static IOService *hxDeferPCI;
static bool hxAmdFbPublished(void) {
    OSDictionary *m = IOService::serviceMatching("NMXAMDFB"); if (!m) return false;
    IOService *s = IOService::copyMatchingService(m); m->release();
    bool ok = s && s->getProperty("NMXScanoutBridgeVersion"); if (s) s->release();
    return ok;
}
/* the re-offer runs on a thread call 1 s later, never inside the publish notification: registerService() from a
 * notification handler re-enters IOKit matching (deadlock risk at exactly the moment the framebuffer publishes) */
static thread_call_t hxReofferCall;
static void hxReoffer(thread_call_param_t, thread_call_param_t) {
    if (IOService *pci = hxDeferPCI) { hxDeferPCI = nullptr; hxStage("reoffer"); pci->registerService(); pci->release(); }
}
static bool hxFbUp(void *, void *, IOService *fb, IONotifier *) {
    if (!fb || !fb->getProperty("NMXScanoutBridgeVersion") || !hxDeferPCI) return true;
    if (!hxReofferCall) hxReofferCall = thread_call_allocate(&hxReoffer, nullptr);
    if (hxReofferCall) { uint64_t dl; clock_interval_to_deadline(1, kSecondScale, &dl); thread_call_enter_delayed(hxReofferCall, dl); }
    return true;
}
'''
once('static bool hxArmConsume(void) {', helper, where="before")
a = '            if (!hxArmConsume()) { hxStage("disarmed"); ALOG("hx370: nmxaccel-arm not set - not starting (one-shot guard)"); return false; }\n'
b = '''            if (!hxAmdFbPublished()) {
                if (!hxDeferNote) {
                    pci->retain(); hxDeferPCI = pci;
                    if (OSDictionary *fm = IOService::serviceMatching("NMXAMDFB")) {
                        hxDeferNote = IOService::addMatchingNotification(gIOPublishNotification, fm, &hxFbUp, nullptr, nullptr, 0);
                        fm->release();
                    }
                }
                hxStage("defer-until-fb"); ALOG("hx370: NMXAMDFB not published yet - deferring the accelerator start"); return false;
            }
'''
once(a, b, where="before")
p.write_text(s); print("defer patch applied")
