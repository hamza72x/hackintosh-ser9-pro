# Adds NVRAM breadcrumbs ("nmxaccel-stage") and a one-shot arm switch ("nmxaccel-arm"=1) to NMXAccel.
import sys
from pathlib import Path
p = Path(sys.argv[1]); s = p.read_text()
def once(a, b, where="after"):
    global s
    assert s.count(a) == 1, ("not unique", a[:70], s.count(a))
    s = s.replace(a, a + b if where == "after" else b + a)

helpers = r'''
/* hx370: NVRAM breadcrumbs + one-shot arm, so a crash during bring-up leaves a trace and the next boot comes up
 * without NMXAccel. Same method as NMXGPU's nmxgpu-stage (IONVRAM-FORCESYNCNOW). Only from sleepable contexts. */
static IOLock *hxStageLock;
static char hxStageBuf[200]; static size_t hxStageLen;
static void hxNvramPut(const char *key, const char *val, size_t len) {
    IORegistryEntry *o = IORegistryEntry::fromPath("/options", gIODTPlane); if (!o) return;
    if (OSData *d = OSData::withBytes(val, (unsigned)len)) { o->setProperty(key, d); d->release(); }
    if (OSData *one = OSData::withBytes("1", 1)) { o->setProperty("IONVRAM-FORCESYNCNOW-PROPERTY", one); one->release(); }
    o->release();
}
static void hxStage(const char *what) {
    if (ml_at_interrupt_context()) return;
    if (!hxStageLock) hxStageLock = IOLockAlloc();
    if (!hxStageLock) return;
    uint64_t ns; absolutetime_to_nanoseconds(mach_absolute_time(), &ns);
    char e[64]; int n = snprintf(e, sizeof e, "%llu:%s|", ns / 1000000, what); if (n <= 0) return;
    if (n >= (int)sizeof e) n = sizeof e - 1;
    IOLockLock(hxStageLock);
    while (hxStageLen + n > sizeof hxStageBuf - 1 && hxStageLen > 0) {
        size_t cut = 0; while (cut < hxStageLen && hxStageBuf[cut] != '|') cut++;
        cut = cut < hxStageLen ? cut + 1 : hxStageLen;
        memmove(hxStageBuf, hxStageBuf + cut, hxStageLen - cut); hxStageLen -= cut;
    }
    memcpy(hxStageBuf + hxStageLen, e, n); hxStageLen += n;
    char copy[sizeof hxStageBuf]; size_t len = hxStageLen; memcpy(copy, hxStageBuf, len);
    hxNvramPut("nmxaccel-stage", copy, len);
    IOLockUnlock(hxStageLock);
}
/* true once per arming: "nmxaccel-arm" = "1" is consumed (rewritten to "0", forced to flash) before any bring-up */
static bool hxArmConsume(void) {
    IORegistryEntry *o = IORegistryEntry::fromPath("/options", gIODTPlane); if (!o) return false;
    bool armed = false;
    if (OSData *d = OSDynamicCast(OSData, o->getProperty("nmxaccel-arm")))
        armed = d->getLength() >= 1 && ((const char *)d->getBytesNoCopy())[0] == '1';
    o->release();
    if (armed) hxNvramPut("nmxaccel-arm", "0", 1);
    return armed;
}
'''
once('#define ALOG(fmt, ...) do { kprintf(NV_LOG_TAG fmt "\\n", ##__VA_ARGS__); IOLog(NV_LOG_TAG fmt "\\n", ##__VA_ARGS__); } while (0)\n', helpers)
once('        ALOG("probe(%s) score %d", provider ? provider->getName() : "?", score ? (int)*score : 0);\n', '        hxStage("probe");\n')
once('            ALOG("NMXGPU drives %04x:%04x - starting", pci->configRead16(0x00), pci->configRead16(0x02));\n',
     '            if (!hxArmConsume()) { hxStage("disarmed"); ALOG("hx370: nmxaccel-arm not set - not starting (one-shot guard)"); return false; }\n            hxStage("armed-start");\n')
once('        bool r = IOGraphicsAccelerator2::start(provider);\n', '        hxStage("fam-start");\n', where="before")
once('        ALOG("IOGraphicsAccelerator2::start -> %d", r);\n', '        hxStage(r ? "fam-ok" : "fam-FAIL");\n')
once('            registerService(); ALOG("registerService() called — Metal can now find MetalPluginName=%s", "NVMTLDriver");\n', '            hxStage("registered");\n')
once('            enableFromHook("start");\n', '            hxStage("enable");\n', where="before")
once('            fPCI = OSDynamicCast(IOPCIDevice, provider);\n', '            hxStage("enabled");\n', where="before")
once('            const bool layoutOk = familyLayoutMatches();\n', '            hxStage(layoutOk ? "layout-ok" : "layout-BAD");\n')
once('                fFBNote = addMatchingNotification(gIOFirstPublishNotification, fbm, &NVAccel::fbPublished, this, nullptr, 0);\n', '                hxStage("fbwatch");\n')
once('        IOLockLock(me->fRegLock);\n        if (me != gAccel || me->fNmxStopping || !me->fFB) return;\n', '        hxStage("arm");\n')
once('        if (query != kIOReturnSuccess || !q.kva) {\n', '        { char b[24]; snprintf(b, sizeof b, "query %x #%u", query, me->fNmxArmAttempts); if (query != kIOReturnNotReady || me->fNmxArmAttempts < 3) hxStage(b); }\n', where="before")
once('        me->registerFramebufferLocked(1);\n', '        hxStage("regfb");\n', where="before")
once('        if ((gNvHeadsPiped & 1) && gNvAccelArmed) {\n            gNvHeadless = 0;\n', '            hxStage("PIPE-ARMED");\n')
once('        NVDisplayPipe *p = OSTypeAlloc(NVDisplayPipe);\n', '        hxStage("newpipe");\n', where="before")
once('    OSObject *newDisplayMachine() APPLE_KEXT_OVERRIDE { NVDisplayMachine *d = OSTypeAlloc(NVDisplayMachine);', ' hxStage("newdm");')
p.write_text(s)
print("patched", s.count("hxStage("), "stage calls")
