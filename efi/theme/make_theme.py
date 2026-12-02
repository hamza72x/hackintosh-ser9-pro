#!/usr/bin/env python3
"""OpenCanopy picker theme, drawn from code (no third-party artwork).

    efi/theme/make_theme.py OUT_DIR [--logo PNG]

Writes every image OpenCanopy loads (OpenCorePkg Platform/OpenCanopy/GuiApp.c mIconNames) as .icns with a 1x PNG
('ic07') and a 2x PNG ('ic13'), at the sizes OpenCanopy requires (the same as Acidanthera's GoldenGate). Look: a dark
UI in the style of the owner's product (background #0c0c11, tiles #17171f with a #34343f edge, light line glyphs,
violet #6d5ce0 selection, rounded corners, no gradients or glow). --logo puts that PNG on the macOS disk tile; the build
passes local/theme-logo.png when it exists (git-ignored), else the tile shows a plain disk glyph.
Set NVRAM DefaultBackgroundColor to BG (blue, green, red, 0) so the screen matches.
"""
import argparse, io, math, struct, sys
from pathlib import Path
from PIL import Image, ImageDraw

BG = (0x0c, 0x0c, 0x11)
TILE, TILE_EDGE = (0x17, 0x17, 0x1f), (0x34, 0x34, 0x3f)
RAISED = (0x1c, 0x1c, 0x25)
INK, INK2 = (0xed, 0xed, 0xf2), (0xa9, 0xa8, 0xbb)
BRAND, BRAND_TEXT, BRAND_SOFT = (0x6d, 0x5c, 0xe0), (0xb8, 0xad, 0xf5), (0x21, 0x1d, 0x3a)
SS = 4  # supersampling for smooth edges


class Pen:
    """Draws on a supersampled RGBA canvas in 'unit' coordinates (0..w, 0..h at 1x)."""
    def __init__(self, w, h, scale):
        self.w, self.h, self.k = w, h, scale * SS
        self.im = Image.new("RGBA", (round(w * self.k), round(h * self.k)), (0, 0, 0, 0))
        self.d = ImageDraw.Draw(self.im)
    def p(self, *xy): return [v * self.k for v in xy]
    def rrect(self, x0, y0, x1, y1, r, fill=None, outline=None, width=0):
        self.d.rounded_rectangle(self.p(x0, y0, x1, y1), radius=r * self.k, fill=fill, outline=outline,
                                 width=round(width * self.k))
    def circle(self, cx, cy, r, fill=None, outline=None, width=0):
        self.d.ellipse(self.p(cx - r, cy - r, cx + r, cy + r), fill=fill, outline=outline, width=round(width * self.k))
    def line(self, pts, fill, width):
        q = [v * self.k for xy in pts for v in xy]
        self.d.line(q, fill=fill, width=round(width * self.k), joint="curve")
        for i in range(0, len(q), 2):   # round caps
            r = width * self.k / 2
            self.d.ellipse([q[i] - r, q[i + 1] - r, q[i] + r, q[i + 1] + r], fill=fill)
    def arc(self, cx, cy, r, a0, a1, fill, width):
        self.d.arc(self.p(cx - r, cy - r, cx + r, cy + r), a0, a1, fill=fill, width=round(width * self.k))
        for a in (a0, a1):
            x, y = cx + r * math.cos(math.radians(a)), cy + r * math.sin(math.radians(a))
            self.circle(x, y, width / 2, fill=fill)
    def poly(self, pts, fill):
        self.d.polygon([v * self.k for xy in pts for v in xy], fill=fill)
    def done(self, size=None):
        out = self.im.resize((round(self.w * self.k / SS), round(self.h * self.k / SS)), Image.LANCZOS)
        return out if size is None else out.resize(size, Image.LANCZOS)


# ---- glyphs, drawn in a 128-unit box ---------------------------------------------------------------------------
def tile(p, ext=False):
    p.rrect(10, 10, 118, 118, 24, fill=TILE, outline=TILE_EDGE, width=1.5)
    if ext:   # external drive: small violet badge
        p.circle(104, 104, 9, fill=BRAND)
        p.line([(100, 106), (104, 101), (108, 106)], INK, 2)

def g_disk(p):
    p.rrect(36, 44, 92, 84, 9, outline=INK, width=4)
    p.line([(46, 72), (60, 72)], INK2, 4)
    p.circle(80, 72, 3.5, fill=BRAND_TEXT)

def g_logo(p, logo):
    if logo is None:
        return g_disk(p)
    box = 76 * p.k
    lg = logo.copy(); lg.thumbnail((round(box), round(box)), Image.LANCZOS)
    p.im.alpha_composite(lg, (round((128 * p.k - lg.width) / 2), round((128 * p.k - lg.height) / 2)))

def g_recovery(p):   # lifebuoy
    p.circle(64, 64, 26, outline=INK, width=4)
    p.circle(64, 64, 11, outline=INK, width=4)
    for a0 in (45, 135, 225, 315):      # four bands, square ends
        p.d.arc(p.p(64 - 24, 64 - 24, 64 + 24, 64 + 24), a0 - 17, a0 + 17, fill=BRAND_TEXT, width=round(11 * p.k))

def g_timemachine(p):
    p.circle(64, 64, 27, outline=INK, width=4)
    p.line([(64, 48), (64, 64), (76, 72)], BRAND_TEXT, 4)

def g_windows(p):
    for x, y in ((40, 40), (66, 40), (40, 66), (66, 66)):
        p.rrect(x, y, x + 22, y + 22, 4, fill=INK2)

def g_shell(p):
    p.line([(40, 48), (56, 62), (40, 76)], INK, 5)
    p.line([(62, 80), (88, 80)], BRAND_TEXT, 5)

def g_tool(p):       # sliders
    for y, x in ((46, 76), (64, 52), (82, 70)):
        p.line([(38, y), (90, y)], INK2, 4)
        p.circle(x, y, 6.5, fill=TILE, outline=INK, width=4)

def g_firmware(p):   # chip
    p.rrect(44, 44, 84, 84, 7, outline=INK, width=4)
    p.rrect(56, 56, 72, 72, 3, fill=BRAND_TEXT)
    for t in (52, 64, 76):
        for a, b in (((t, 36), (t, 44)), ((t, 84), (t, 92)), ((36, t), (44, t)), ((84, t), (92, t))):
            p.line([a, b], INK2, 3)

def g_network(p):    # globe
    p.circle(64, 64, 27, outline=INK, width=4)
    p.d.ellipse(p.p(52, 37, 76, 91), outline=INK2, width=round(3 * p.k))
    p.line([(38, 64), (90, 64)], INK2, 3)
    p.line([(42, 50), (86, 50)], INK2, 2.5); p.line([(42, 78), (86, 78)], INK2, 2.5)

def g_optical(p):
    p.circle(64, 64, 27, outline=INK, width=4)
    p.circle(64, 64, 8, outline=BRAND_TEXT, width=4)


def entry(glyph, ext=False, **kw):
    def draw(scale):
        p = Pen(128, 128, scale); tile(p, ext); glyph(p, **kw) if kw else glyph(p); return p.done()
    return draw


# ---- controls ---------------------------------------------------------------------------------------------------
def ring_button(sym):
    def draw(scale):
        p = Pen(40, 40, scale)
        p.circle(20, 20, 17, outline=INK2, width=2)
        sym(p); return p.done()
    return draw

def s_up(p):      p.line([(20, 28), (20, 12)], INK, 2.4); p.line([(13, 19), (20, 12), (27, 19)], INK, 2.4)
def s_left(p):    p.line([(28, 20), (12, 20)], INK, 2.4); p.line([(19, 13), (12, 20), (19, 27)], INK, 2.4)
def s_right(p):   p.line([(12, 20), (28, 20)], INK, 2.4); p.line([(21, 13), (28, 20), (21, 27)], INK, 2.4)
def s_default(p): p.arc(20, 20, 8, -60, 230, INK, 2.4); p.poly([(25, 9), (30, 14), (23, 16)], INK)

def action(sym):
    def draw(scale):
        p = Pen(36, 36, scale); sym(p); return p.done()
    return draw

def a_power(p):   p.arc(18, 19, 10, -50, 230, INK2, 2.6); p.line([(18, 6), (18, 18)], INK2, 2.6)
def a_restart(p): p.arc(18, 18, 10, -40, 250, INK2, 2.6); p.poly([(25, 6), (30, 13), (22, 14)], INK2)

def selected(scale):     # backdrop behind the chosen entry
    p = Pen(144, 144, scale)
    p.rrect(3, 3, 141, 141, 28, fill=BRAND_SOFT + (235,), outline=BRAND, width=2.5)
    return p.done()

def btn_focus(scale):
    p = Pen(50, 50, scale); p.circle(25, 25, 22, outline=BRAND, width=2.5); return p.done()

def cursor(scale):
    p = Pen(24, 24, scale)
    pts = [(3, 2), (3, 19), (7.5, 15), (10.5, 21.5), (13.5, 20), (10.5, 13.8), (16.5, 13.5)]
    p.poly([(x + 0.8, y + 0.8) for x, y in pts], (0, 0, 0, 120))
    p.poly(pts, INK)
    p.d.line([v * p.k for xy in pts + [pts[0]] for v in xy], fill=BG, width=round(1.2 * p.k))
    return p.done()

def dot(scale):
    p = Pen(7, 7, scale); p.circle(3.5, 3.5, 3, fill=INK); return p.done()

def enter(scale):
    p = Pen(25, 28, scale)
    p.circle(12.5, 14, 11, outline=INK2, width=1.8)
    p.line([(7, 14), (18, 14)], INK, 2); p.line([(14, 10), (18, 14), (14, 18)], INK, 2)
    return p.done()

def lock(scale):
    p = Pen(80, 111, scale)
    p.arc(40, 40, 22, 180, 360, INK2, 8); p.line([(18, 40), (18, 52)], INK2, 8); p.line([(62, 40), (62, 52)], INK2, 8)
    p.rrect(8, 52, 72, 108, 12, fill=INK2)
    p.circle(40, 76, 6, fill=TILE); p.line([(40, 78), (40, 90)], TILE, 5)
    return p.done()

def password(scale):
    p = Pen(160, 28, scale); p.rrect(1, 1, 159, 27, 13, fill=RAISED, outline=TILE_EDGE, width=1.2); return p.done()


IMAGES = {
    # entries, 128x128
    "HardDrive": None, "ExtHardDrive": None,      # filled in main() (logo)
    "AppleRecv": entry(g_recovery), "ExtAppleRecv": entry(g_recovery, True),
    "AppleTM": entry(g_timemachine), "ExtAppleTM": entry(g_timemachine, True),
    "Windows": entry(g_windows), "Shell": entry(g_shell), "Tool": entry(g_tool),
    "FirmwareSettings": entry(g_firmware), "NetworkBoot": entry(g_network), "OpticalDrive": entry(g_optical),
    # controls
    "Selected": selected, "Selector": ring_button(s_up), "SetDefault": ring_button(s_default),
    "Left": ring_button(s_left), "Right": ring_button(s_right),
    "ShutDown": action(a_power), "Restart": action(a_restart), "BtnFocus": btn_focus,
    "Cursor": cursor, "Dot": dot, "Enter": enter, "Lock": lock, "Password": password,
}


def png(im):
    b = io.BytesIO(); im.save(b, "PNG", optimize=True); return b.getvalue()

def icns(one, two):
    recs = b"".join(t + struct.pack(">I", len(d) + 8) + d for t, d in ((b"ic07", png(one)), (b"ic13", png(two))))
    return b"icns" + struct.pack(">I", len(recs) + 8) + recs


def main():
    ap = argparse.ArgumentParser(); ap.add_argument("out"); ap.add_argument("--logo")
    a = ap.parse_args()
    logo = Image.open(a.logo).convert("RGBA") if a.logo and Path(a.logo).exists() else None
    IMAGES["HardDrive"] = entry(g_logo, logo=logo)
    IMAGES["ExtHardDrive"] = entry(g_logo, True, logo=logo)
    out = Path(a.out); out.mkdir(parents=True, exist_ok=True)
    for name, draw in IMAGES.items():
        (out / f"{name}.icns").write_bytes(icns(draw(1), draw(2)))
    print(f"theme: {len(IMAGES)} images in {out}{' (logo on the macOS tile)' if logo else ''}")

if __name__ == "__main__":
    main()
