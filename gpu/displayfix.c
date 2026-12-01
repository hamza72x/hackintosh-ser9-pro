/* displayfix: the firmware boot framebuffer (.Display_boot) stays online next to NMXGPU's real 4K output, and macOS
 * makes it the main display, so windows open on a screen nobody sees. Mirroring it is no good either: the mirror set is
 * drawn at the phantom's 1920x1080, and the GPU present path copies that unscaled into the 4K scanout (a small desktop
 * in the middle of the screen). So: keep the largest display (the NMX output) as the only one: un-mirror, switch every
 * other display off with SkyLight's display-enable call, put the big one at the origin (main) in its HiDPI
 * "looks like 1920x1080" mode. Fallback when the enable call is missing: extend, big display main. Idempotent; the
 * LaunchAgent local.hx370.displayfix runs it every 10 s in the login window and in the user session. */
#include <CoreGraphics/CoreGraphics.h>
#include <dlfcn.h>
#include <stdio.h>
typedef CGError (*enable_fn)(CGDisplayConfigRef, CGDirectDisplayID, bool);
static size_t pixels(CGDirectDisplayID d) {
    size_t px = CGDisplayPixelsWide(d) * CGDisplayPixelsHigh(d);
    CGDisplayModeRef m = CGDisplayCopyDisplayMode(d);
    if (m) { px = CGDisplayModeGetPixelWidth(m) * CGDisplayModeGetPixelHeight(m); CGDisplayModeRelease(m); }
    return px;
}
static CGDisplayModeRef hidpi_mode(CGDirectDisplayID d) {   /* 3840x2160 pixels, 1920x1080 points, highest refresh */
    CFStringRef k[] = { kCGDisplayShowDuplicateLowResolutionModes }; CFTypeRef v[] = { kCFBooleanTrue };
    CFDictionaryRef o = CFDictionaryCreate(NULL, (const void **)k, (const void **)v, 1, NULL, NULL);
    CFArrayRef all = CGDisplayCopyAllDisplayModes(d, o); CFRelease(o);
    CGDisplayModeRef best = NULL;
    for (CFIndex i = 0; all && i < CFArrayGetCount(all); i++) {
        CGDisplayModeRef m = (CGDisplayModeRef)CFArrayGetValueAtIndex(all, i);
        if (CGDisplayModeGetPixelWidth(m) == 3840 && CGDisplayModeGetWidth(m) == 1920 &&
            (!best || CGDisplayModeGetRefreshRate(m) > CGDisplayModeGetRefreshRate(best))) best = m;
    }
    if (best) CGDisplayModeRetain(best);
    if (all) CFRelease(all);
    return best;
}
int main(void) {
    CGDirectDisplayID d[8]; uint32_t n = 0;
    if (CGGetOnlineDisplayList(8, d, &n) != kCGErrorSuccess || n == 0) { printf("no displays\n"); return 0; }
    CGDirectDisplayID big = d[0];
    for (uint32_t i = 1; i < n; i++) if (pixels(d[i]) > pixels(big)) big = d[i];
    CGDisplayModeRef want = hidpi_mode(big), cur = CGDisplayCopyDisplayMode(big);
    int modeok = !want || (cur && CGDisplayModeGetWidth(cur) == 1920 && CGDisplayModeGetPixelWidth(cur) == 3840);
    if (cur) CGDisplayModeRelease(cur);
    int clean = CGDisplayIsMain(big) && modeok;
    for (uint32_t i = 0; i < n; i++) if (CGDisplayMirrorsDisplay(d[i]) != kCGNullDirectDisplay) clean = 0;
    enable_fn enable = (enable_fn)dlsym(RTLD_DEFAULT, "SLSConfigureDisplayEnabled");
    if (!enable) enable = (enable_fn)dlsym(RTLD_DEFAULT, "CGSConfigureDisplayEnabled");
    for (uint32_t i = 0; i < n; i++) if (d[i] != big && CGDisplayIsActive(d[i]) && enable) clean = 0;   /* still on */
    if (clean) { if (want) CGDisplayModeRelease(want); return 0; }
    CGDisplayConfigRef c; CGError e = CGBeginDisplayConfiguration(&c);
    if (e) { printf("begin: %d\n", e); return 1; }
    for (uint32_t i = 0; i < n; i++) CGConfigureDisplayMirrorOfDisplay(c, d[i], kCGNullDirectDisplay);
    CGConfigureDisplayOrigin(c, big, 0, 0);
    if (want && !modeok) CGConfigureDisplayWithDisplayMode(c, big, want, NULL);
    int32_t x = (int32_t)CGDisplayPixelsWide(big);
    for (uint32_t i = 0; i < n; i++) if (d[i] != big) {
        if (enable) printf("display %u off: %d\n", d[i], enable(c, d[i], false));
        else { CGConfigureDisplayOrigin(c, d[i], x, 0); x += (int32_t)CGDisplayPixelsWide(d[i]); }
    }
    e = CGCompleteDisplayConfiguration(c, kCGConfigurePermanently);
    printf("main %u%s, %s (%d)\n", big, want ? " HiDPI 1920x1080" : "", e ? "FAILED" : "ok", e);
    if (want) CGDisplayModeRelease(want);
    return e ? 1 : 0;
}
