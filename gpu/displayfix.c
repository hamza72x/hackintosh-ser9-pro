/* displayfix: the firmware boot framebuffer (.Display_boot) stays online next to NMXGPU's real output and macOS makes it
 * the main display, so windows open on a screen nobody sees. Make the largest display (the NMX 4K output) main, at
 * origin (0,0), and mirror every other display onto it. */
#include <CoreGraphics/CoreGraphics.h>
#include <stdio.h>
int main(void) {
    CGDirectDisplayID d[8]; uint32_t n = 0;
    if (CGGetOnlineDisplayList(8, d, &n) != kCGErrorSuccess || n < 2) { printf("displays: %u, nothing to do\n", n); return 0; }
    CGDirectDisplayID big = d[0]; size_t bigpx = 0;
    for (uint32_t i = 0; i < n; i++) {
        size_t px = CGDisplayPixelsWide(d[i]) * CGDisplayPixelsHigh(d[i]);
        CGDisplayModeRef m = CGDisplayCopyDisplayMode(d[i]);
        if (m) { px = CGDisplayModeGetPixelWidth(m) * CGDisplayModeGetPixelHeight(m); CGDisplayModeRelease(m); }
        printf("display %u: id %u px %zu main %d\n", i, d[i], px, CGDisplayIsMain(d[i]));
        if (px > bigpx) { bigpx = px; big = d[i]; }
    }
    CGDisplayConfigRef c; CGError e = CGBeginDisplayConfiguration(&c);
    if (e) { printf("begin: %d\n", e); return 1; }
    CGConfigureDisplayOrigin(c, big, 0, 0);
    for (uint32_t i = 0; i < n; i++) if (d[i] != big) CGConfigureDisplayMirrorOfDisplay(c, d[i], big);
    e = CGCompleteDisplayConfiguration(c, kCGConfigurePermanently);
    printf("main -> %u, others mirrored: %s (%d)\n", big, e ? "FAILED" : "ok", e);
    return e ? 1 : 0;
}
