// dispmode: list the main display's modes (scaled HiDPI included), or switch to one.
//   dispmode              list: index, "looks like" size, backing pixels, Hz, current
//   dispmode W H [Hz] [session]  switch to the HiDPI mode that looks like WxH (backing 2W x 2H), at Hz if given;
//                         permanent, or until logout with 'session' (try a mode safely)
// Build: xcrun clang -framework CoreGraphics -framework CoreFoundation dispmode.c -o dispmode
#include <CoreGraphics/CoreGraphics.h>
#include <stdio.h>
#include <stdlib.h>
int main(int argc, char **argv) {
    CGDirectDisplayID d = CGMainDisplayID();
    const void *k[] = {kCGDisplayShowDuplicateLowResolutionModes}; const void *v[] = {kCFBooleanTrue};
    CFDictionaryRef opt = CFDictionaryCreate(NULL, k, v, 1, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    CFArrayRef modes = CGDisplayCopyAllDisplayModes(d, opt);
    CGDisplayModeRef cur = CGDisplayCopyDisplayMode(d);
    long n = modes ? CFArrayGetCount(modes) : 0;
    size_t W = argc > 2 ? strtoul(argv[1], 0, 10) : 0, H = argc > 2 ? strtoul(argv[2], 0, 10) : 0;
    double hz = argc > 3 ? atof(argv[3]) : 0;
    int session = argc > 4 && argv[4][0] == 's';
    CGDisplayModeRef pick = NULL;
    for (long i = 0; i < n; i++) {
        CGDisplayModeRef m = (CGDisplayModeRef)CFArrayGetValueAtIndex(modes, i);
        size_t w = CGDisplayModeGetWidth(m), h = CGDisplayModeGetHeight(m), pw = CGDisplayModeGetPixelWidth(m), ph = CGDisplayModeGetPixelHeight(m);
        double r = CGDisplayModeGetRefreshRate(m);
        if (!W) printf("%3ld looks like %4zux%-4zu pixels %4zux%-4zu %6.2f Hz%s%s\n", i, w, h, pw, ph, r, pw > w ? " HiDPI" : "",
                       cur && w == CGDisplayModeGetWidth(cur) && pw == CGDisplayModeGetPixelWidth(cur) && r == CGDisplayModeGetRefreshRate(cur) ? "  <- current" : "");
        else if (w == W && h == H && pw == 2 * W && (!hz || (r > hz - 1 && r < hz + 1)) && (!pick || r > CGDisplayModeGetRefreshRate(pick))) pick = m;
    }
    if (!W) return 0;
    if (!pick) { fprintf(stderr, "no HiDPI mode looks like %zux%zu%s\n", W, H, hz ? " at that refresh" : ""); return 1; }
    CGDisplayConfigRef c; CGBeginDisplayConfiguration(&c);
    CGConfigureDisplayWithDisplayMode(c, d, pick, NULL);
    CGError e = CGCompleteDisplayConfiguration(c, session ? kCGConfigureForSession : kCGConfigurePermanently);
    printf("switch to looks like %zux%zu (%zux%zu px) %.2f Hz: %s\n", W, H, CGDisplayModeGetPixelWidth(pick), CGDisplayModeGetPixelHeight(pick),
           CGDisplayModeGetRefreshRate(pick), e ? "FAILED" : "ok");
    return e != 0;
}
