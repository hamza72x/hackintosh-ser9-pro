# Monitor: modes the display supports

Read from Linux (`/sys/class/drm/card1-HDMI-A-1/edid`, connected over HDMI) on 2026-12-01 and decoded with `tools/edid.py` (the serial number is never printed). Target for the installed macOS with the 890M driver: the top line, at the highest refresh rate the driver and cable allow.

```
monitor: GBT product 0x3209 'M32UC', EDID 384 bytes
  range limits: V 48-144 Hz, H 255-255 kHz, max pixel clock 640 MHz
  HDMI 1.4 VSDB: max TMDS 300 MHz
  HDMI Forum: max TMDS 600 MHz
  3840x2160 @ 144.00 Hz  (DisplayID)
  3840x2160 @ 120.00 Hz  (CTA VIC 118)
  3840x2160 @ 100.00 Hz  (CTA VIC 117)
  3840x2160 @ 60.00 Hz  (detailed)
  3840x2160 @ 50.00 Hz  (CTA VIC 96)
  2560x1440 @ 144.00 Hz  (DisplayID)
  2560x1440 @ 120.00 Hz  (detailed)
  2560x1440 @ 59.95 Hz  (detailed)
  1920x1080 @ 143.76 Hz  (DisplayID)
  1920x1080 @ 120.00 Hz  (CTA VIC 63)
  1920x1080 @ 100.00 Hz  (CTA VIC 64)
  1920x1080 @ 60.00 Hz  (CTA VIC 16)
  1920x1080 @ 50.00 Hz  (CTA VIC 31)
  1920x1080 @ 24.00 Hz  (CTA VIC 32)
  1680x1050 @ 60.00 Hz  (standard)
  1600x900 @ 60.00 Hz  (standard)
  1280x1024 @ 60.00 Hz  (standard)
  1440x900 @ 60.00 Hz  (standard)
  1280x960 @ 60.00 Hz  (standard)
  1280x800 @ 60.00 Hz  (standard)
  1152x864 @ 75.00 Hz  (standard)
  1280x720 @ 60.00 Hz  (standard)
  720x480 @ 60.00 Hz  (CTA VIC 3)
```

> [!NOTE]
> Over HDMI, only 3840x2160 at 60 Hz fits in TMDS (600 MHz). 4K at 100/120/144 Hz needs HDMI 2.1 FRL (or DisplayPort/USB-C with DSC). Whether the macOS 890M driver supports FRL or DSC has to be tested; the fallback is 4K 60 Hz, or 2560x1440 at 144 Hz.
