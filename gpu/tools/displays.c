#include <CoreGraphics/CoreGraphics.h>
#include <stdio.h>
int main(void) {
    CGDirectDisplayID d[8]; uint32_t n = 0, a = 0; CGGetOnlineDisplayList(8, d, &n); CGDirectDisplayID x[8]; CGGetActiveDisplayList(8, x, &a);
    printf("online %u active %u\n", n, a);
    for (uint32_t i = 0; i < n; i++) { CGRect b = CGDisplayBounds(d[i]); CGDisplayModeRef m = CGDisplayCopyDisplayMode(d[i]);
        printf(" %u main %d active %d mirrors %u bounds %.0fx%.0f@%.0f,%.0f mode %zux%zu px %zux%zu %.0fHz\n", d[i], CGDisplayIsMain(d[i]), CGDisplayIsActive(d[i]), CGDisplayMirrorsDisplay(d[i]),
               b.size.width, b.size.height, b.origin.x, b.origin.y, m ? CGDisplayModeGetWidth(m) : 0, m ? CGDisplayModeGetHeight(m) : 0, m ? CGDisplayModeGetPixelWidth(m) : 0, m ? CGDisplayModeGetPixelHeight(m) : 0, m ? CGDisplayModeGetRefreshRate(m) : 0.0);
        if (m) CGDisplayModeRelease(m); }
    return 0;
}
