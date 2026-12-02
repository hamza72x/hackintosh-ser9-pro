# Radeon 890M display driver on macOS Tahoe

Status: GPU desktop works (layers 1-6), default boot with a safety net (layer 7 in progress). Updated 2026-12-01
20:02 UTC+6. How-to for others: `gpu/README.md`.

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

## Acceleration ladder (plan A)

Metal on the 890M is six layers stacked on each other. Each has one test that proves it, and work moves up only when
the layer below passes, so a failure always points at one layer instead of "the GPU".

| # | Layer | Proof | State (2026-12-01) |
|---|---|---|---|
| 1 | NMXGPU kernel driver (Linux amdgpu port) | breadcrumbs reach `hold released`, 4K on the M32UC | ✅ 4 of 6 boots; the other 2 freeze at the first 4K modeset (separate bug, step 7) |
| 2 | NMXAccel (IOAccelerator) + display pipe | `NMXDisplayPipeArmed = Yes` | ✅ test 4, after the start-after-framebuffer fix |
| 3 | libdrm finds the GPU (`/dev/dri`) | `drmprobe` lists 1002:150e with a render node | ✅ fixed (clone-node minors, TRIED #47) |
| 4 | RADV (Vulkan) creates a device | `vkEnumeratePhysicalDevices` count 1 | ✅ (TRIED #48) |
| 5 | Metal plugin + translator | `mtlprobe` lists a device and its compute kernel returns correct numbers | ✅ PASS (TRIED #49) |
| 6 | WindowServer draws through Metal | CoreDisplay without "Failed to create MetalDevice"; smooth desktop | ✅ zero-copy flips, owner confirmed (TRIED #59-64) |
| 7 | Every boot, no test flags | `nmxamd=1` permanent; the modeset freeze fixed | ✅ 10/10 stress boots healthy (TRIED #100); deadlock (#93), VBIOS lookup (#97), WindowServer-before-framebuffer (#98) fixed, 330 s auto-recovery |
| 8 | Daily-use display | 4K at 120 Hz, HiDPI looks-like 2560x1440 | ✅ `nmxmode=maxhz` (4:2:0, #95), scaled 5120x2880 mode through DC's scaler (#99) |

## Status 2026-12-02 13:45 UTC+6

Stable daily setup, verified by 10 unattended restarts (TRIED #100): GPU desktop at 4K 120 Hz (HDMI, YCbCr 4:2:0), HiDPI
"looks like 2560x1440", CPU boost (Zen 5 cores 2.0 -> 5.1 GHz: CPPC + HX370Idle CC6 + Zen 5 core preference), Bluetooth,
auto-login. Known minor: a pre-login WindowServer restart in ~2 boots of 10 (CoreDisplay copy-forward unsupported).
Open: onboard Ethernet/Wi-Fi (cards die after configuration), shutdown restarts the machine (firmware SleepReset),
Metal for apps (allow list), the rare shader-translation stall.

## Plan B and plan C

- **Plan B: usable without Metal**, if layer 5 or 6 can't carry WindowServer. Keep NMXGPU for real display modes, run
  the desktop at 2560x1440 or 1920x1080 at 1x (a quarter to a half of the 4K pixels the CPU composites today), reduce
  transparency and motion, and raise CPU clocks with a CPPC driver (3.2 GHz today, up to 5.1 GHz). Smoother, but still
  no Metal for apps.
- **Plan C: other hardware**, if real Metal is a must and plan A fails. No other driver exists for this GPU: Apple's
  AMD drivers stop at RDNA2 (gfx10.3) and the 890M is RDNA3.5 (gfx1150, DCN 3.5), so a device-ID spoof cannot work;
  NootedRed covers only Vega iGPUs, NootRX only RDNA2 cards; macOS has no eGPU support on AMD USB4. The options are
  macOS on Apple hardware, or Linux on this machine (full acceleration out of the box).

## How each attempt runs

- **Userland layers (3 to 6) are fixed live, with no reboot.** One test boot (`nmxamd=1 hxtest=1`) stays up while it
  answers on the network: the LaunchDaemon `local.hx370.wdt-pet` restarts the chipset watchdog every 20 s through
  HX370WdtStop's sysctl. On that boot: patch libdrm, RADV, the plugin or the translator on the Mac, build (minutes),
  install into `/Library/GPUBundles`, run the probe for that layer. No clicks, no reboots.
- **Kernel layers (1, 2) need a reboot**, and NMXAccel and NMXAGDC also need an Allow click per rebuild (OpenCore can't
  inject kexts that depend on IOGraphicsFamily). Kernel changes are batched to keep those rare.
- **A freeze costs nothing**: the watchdog resets the Mac within 300 s and the one-shot flags are gone, so it comes back
  as a normal boot.
- **FileVault is the last manual step**: with it on, every boot waits at the unlock screen and the network can't start
  before that. Turning it off and enabling automatic login makes reboots fully unattended (owner's decision).
- Every attempt goes into `docs/TRIED.md` before the next one, with its result and what not to repeat.

## Risks

- The driver has only been shown on a laptop's internal eDP panel; HDMI/DP output on the 890M is untested anywhere.
- drm-kmod and freebsd-src revisions are not published by the fork; a mismatch shows up as patch or build failures.
- A failed attach can leave the display dark: the fallback is the stick, or the backup config on the internal ESP.

## Related

- Onboard Ethernet/Wi-Fi (paused): both cards' config space reads back empty under Tahoe's IOPCIFamily; evidence in
  `logs/NOTES.md` and `logs/TAHOE-INSTALLED/pcilog-2026-12-01-1435.txt`.
