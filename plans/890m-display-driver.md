# Radeon 890M display driver on macOS Tahoe

Status: in progress, started 2026-12-01 (UTC+6). Owner asked for the display driver before the onboard network fix.

## Goal

The installed macOS 26.7.3 drives the Gigabyte M32UC (HDMI) through the Radeon 890M at its native mode (3840x2160, up to
144 Hz where the link allows; see `hardware/MONITOR.md`), instead of the firmware framebuffer drawn on the CPU. Metal for
apps comes after the display works.

## What we use

The only 890M driver for macOS: **NMXGPU**, NullMoth's port of Linux 6.14 `amdgpu` (display core included) to xnu
through FreeBSD drm-kmod and LinuxKPI ("xkpi"), as extended by the GA403WM project.

| Piece | Source | How we get it |
|---|---|---|
| `NMXGPU.kext` | [thanhnndev/nvidia-macos-driver](https://github.com/thanhnndev/nvidia-macos-driver) tag `ga403wm-890m-out53`, `gpu-port/xkpi` | built on the Mac from source (`AMD_ONLY=1`), Command Line Tools SDK |
| drm-kmod, freebsd-src (LinuxKPI) | github.com/freebsd | cloned on the Mac; revision chosen so the fork's 46 patches apply |
| GPU firmware (12 files) | linux-firmware `afabaf77` | fetched from kernel.org, SHA-256 equal to the fork's manifest; installed in `/Library/NullMoth/firmware/amdgpu/` |
| VBIOS | this SER9's own VFCT table (`hardware/acpi/VFCT`, git-ignored, never published) | code-free kext publishing `"ACPI Tables" = {VFCT}` on IOResources (same shape as GA403WM's StrixVFCT) |
| NMXAccel, Metal plugin, RADV/libdrm | same fork + Mesa/libdrm patches | phase 2 |

Licence: PolyForm Noncommercial (personal use is fine). Built binaries stay out of this repo.

## Approach

- **Inject NMXGPU through OpenCore `Kernel → Add`**, not the AuxKC: no SIP change is needed to load it. AMFI and SIP
  only matter in phase 2 (the user-space Metal plugin).
- Boot-arg `nmxamd=1` opts the 890M in (the kext declines AMD GPUs without it).
- Every test boot from the internal ESP keeps a backup config; the USB stick (`HX370-FINAL`, F7) is the fallback.
- Vetting (owner's rule): build from source, pin and review what we add ourselves; hardware-test each step and keep the
  evidence in `logs/NOTES.md`.

## Steps

1. Sources on the Mac (`~/develop/gpu-src`): fork tag, drm-kmod, freebsd-src. Pick the drm-kmod revision the patches fit.
2. Build `NMXGPU.kext` (`all.sh`, `rt.sh`, `AMD_ONLY=1 kext/build.sh`). Fix build breaks as they come.
3. VFCT kext from our dump; firmware into `/Library/NullMoth/firmware/`.
4. OpenCore variant: NMXGPU + VFCT kext in `Kernel → Add`, `nmxamd=1`. Boot, read the kernel log (`sender == "NMXGPU"`).
5. Milestone 1: the 890M lights the M32UC over HDMI at a native mode, WindowServer on the NMX framebuffer.
6. Phase 2: NMXAccel + Metal plugin + RADV; needs AMFI off and a SIP decision, asked first.

## Risks

- The driver has only been shown on a laptop's internal eDP panel; HDMI/DP output on the 890M is untested anywhere.
- drm-kmod and freebsd-src revisions are not published by the fork; a mismatch shows up as patch or build failures.
- A failed attach can leave the display dark: the fallback is the stick, or the backup config on the internal ESP.

## Related

- Onboard Ethernet/Wi-Fi (paused): both cards' config space reads back empty under Tahoe's IOPCIFamily; evidence in
  `logs/NOTES.md` and `logs/TAHOE-INSTALLED/pcilog-2026-12-01-1435.txt`.
