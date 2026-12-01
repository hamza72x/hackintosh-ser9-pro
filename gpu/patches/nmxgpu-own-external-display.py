# NMXGPU (nmx_fb.cpp): own every display NMXGPU drives, not only GA403WM's internal 2880x1800 OLED.
# A framebuffer that is neither foreign nor owned gets no IOFBDependentID (no controller) and no NVRMTiming (NMXAGDC
# can't answer WindowServer's link query 0x921, "why 0x31"), so WindowServer never presents through NMXAccel's
# display pipe: blank screen with an external monitor (hx370: HDMI 3840x2160, docs/TRIED.md #58).
import sys
from pathlib import Path
p = Path(sys.argv[1]); s = p.read_text()
def rep(a, b):
    global s
    assert s.count(a) == 1, ("anchor", a[:80], s.count(a)); s = s.replace(a, b)
if "hx370: own any display" not in s:
    rep("""        const bool owned = internalPanel && !foreign && provider->getProperty("NMXOwnsDisplay") != kOSBooleanFalse;""",
        """        /* hx370: own any display NMXGPU drives (external HDMI/DP too), not only the 2880x1800 internal panel */
        const bool owned = !foreign && provider->getProperty("NMXOwnsDisplay") != kOSBooleanFalse;""")
    rep("""        if (foreign || owned) {
            setProperty("built-in", kOSBooleanTrue);""",
        """        if (foreign || owned) {
            if (fDisplay.internal) setProperty("built-in", kOSBooleanTrue);   /* hx370: an external monitor is not built-in */""")
p.write_text(s); print("nmx_fb owned patch applied")
