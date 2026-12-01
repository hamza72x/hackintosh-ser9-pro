# libdrm on macOS: NMXGPU's DRM nodes are xnu clone nodes whose device number is (sequence << 8) | DRM minor, so
# minor(st_rdev) is e.g. 0xcc80 for renderD128. libdrm derives the node type and path from the minor
# (drmGetMinorType -> "/dev/dri/renderD52352"), so every device was dropped and RADV enumerated zero GPUs.
# DRM minors fit in 8 bits (primary 0-63, render 128-191): keep only those.
import sys
from pathlib import Path
p = Path(sys.argv[1]); s = p.read_text()
mark = "static bool drmNodeIsDRM(int maj, int min);\n#ifdef __APPLE__\n"
assert s.count(mark) == 1, "anchor"
if "hx370: clone-node minors" not in s:
    s = s.replace(mark, mark + "/* hx370: clone-node minors are (sequence << 8) | DRM minor; the DRM minor is the low 8 bits */\n#undef minor\n#define minor(x) ((int)((x) & 0xff))\n", 1)
p.write_text(s); print("libdrm minor patch applied")
