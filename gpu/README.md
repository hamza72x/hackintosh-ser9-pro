# Radeon 890M acceleration on macOS 26 Tahoe

How to get a GPU-drawn desktop on a Ryzen AI 300 ("Strix Point") machine with the Radeon 890M, as done on a Beelink SER9
Pro (HX 370). Status 2026-12-02 15:50 UTC+6, macOS 26.7.3, one 4K monitor (Gigabyte M32UC) on HDMI: 4K at 120 Hz, HiDPI
"looks like 2560x1440", 10 of 10 unattended test boots healthy (TRIED #100).

> [!WARNING]
> This is experimental software stacked several layers deep, most of it written for one other laptop. Every boot that
> goes wrong is caught by the safety net below (watchdog, 330 s restart, fallback to the normal desktop), but keep a USB
> stick with a working OpenCore, read [docs/TRIED.md](../docs/TRIED.md) (100+ numbered attempts) before changing
> anything, and never test a change to OpenCore itself (picker, drivers, theme) on the internal EFI (TRIED #101).

## What works and what doesn't

| | Item | State |
|---|---|---|
| ✅ | 4K desktop drawn by the GPU (WindowServer on Metal, zero-copy page flips to the screen) | Works; smooth compared with the firmware framebuffer |
| ✅ | Metal compute for a test tool (`mtlprobe`: 1M-value kernel, 0 wrong) | Works |
| ✅ | 3840x2160 at 60 Hz over HDMI, from the monitor's EDID | Works (default without `nmxmode`) |
| ✅ | GPU boot by default, falls back to a normal boot after a freeze, gives up after 3 failures in a row | Works |
| ⚠️ | Boot freeze during NMXGPU's first 4K modeset | Not seen since the start-order fixes; the watchdog resets it. A boot without a desktop after 330 s restarts itself (`gpu-default`) |
| ⚠️ | First-time shaders in WindowServer | Translating a new shader can take seconds; once over 40 s WindowServer is killed (you get logged out). Translations are cached on disk, so it gets rarer |
| ❌ | Metal for apps | Only WindowServer and `mtlprobe` get the GPU; apps use Apple's software renderer (allow list, see below) |
| ✅ | 4K at 120 Hz over HDMI | boot-arg `nmxmode=maxhz`: 4K120 sent as YCbCr 4:2:0 (fits HDMI 2.0), when the monitor's EDID lists it as 4:2:0. HDMI 2.1 FRL (full-colour 4K120) isn't in Linux's AMD driver |
| ✅ | HiDPI "looks like 2560x1440" | `patches/fork/0007`: a 5120x2880 mode the display engine scales into the panel's timing; pick it in System Settings -> Displays (or `gpu/tools/dispmode 2560 1440 120`). `nmxscale=WxH` picks another size, `nmxscale=0` hides it |
| ❌ | Two monitors | Untested; the setup assumes one display |
| ❌ | "Graphics" in About This Mac | Shows "Display 31 MB" (a label; the 890M shares system RAM) |

## How it fits together

Apple never wrote a driver for RDNA 3.5. This stack runs Linux's own AMD driver inside macOS and translates Metal to
Vulkan:

| # | Layer | What it is | Source |
|---|---|---|---|
| 1 | `NMXGPU.kext` | Linux `amdgpu` (display core included) ported to the macOS kernel through FreeBSD's drm-kmod and LinuxKPI | [thanhnndev/nvidia-macos-driver](https://github.com/thanhnndev/nvidia-macos-driver) (NullMoth, extended by the GA403WM project) |
| 2 | `NMXAccel.kext`, `NMXAGDC.kext` | Makes macOS accept it as a graphics accelerator with a display pipe | same fork |
| 3 | libdrm | How programs talk to the driver's `/dev/dri` nodes | freedesktop.org libdrm + macOS patches |
| 4 | RADV | Mesa's Vulkan driver for AMD: does the actual drawing | Mesa + macOS patches |
| 5 | Metal plugin + translator | Turns Metal calls and shaders (AIR) into Vulkan (SPIR-V) | same fork |
| 6 | WindowServer | macOS's desktop, drawing through all of the above | Apple |

Each layer has one test that proves it (table in [plans/890m-display-driver.md](../plans/890m-display-driver.md));
fix them bottom-up.

What this repo adds on top of the fork, for a desktop with an external monitor (each one is in `docs/TRIED.md`):

| Change | Why |
|---|---|
| `patches/fork/0003` NMXGPU owns any display it drives | It only owned the GA403WM laptop's internal 2880x1800 panel; an external monitor got no controller and no timing record, so WindowServer never presented (blank or frozen screen). TRIED #59 |
| `patches/fork/0002` NMXAccel starts after NMXGPU's framebuffer is up | Starting during the first 4K modeset froze the machine. TRIED #43-44 |
| `patches/fork/0005` NMXAccel takes the framebuffer's gate before registering its pipe | NMXAccel and Apple's GPUWrangler took the display machine's lock and the framebuffer gate in opposite orders while WindowServer started: a deadlock, no desktop (about 1 boot in 10). TRIED #93 |
| `patches/fork/0006` boot-arg `nmxmode` | Picks another of the monitor's modes than the EDID's preferred one: `nmxmode=3840x2160@120` (4K120 over HDMI 2.0 as YCbCr 4:2:0 when the EDID allows it), `nmxmode=2560x1440@120`, `nmxmode=maxhz`. Modes the link can't carry aren't offered. TRIED #95 |
| `bootfbguard/` (OpenCore kext) | Apple's generic framebuffer driver attached to the 890M next to NMXGPU's: phantom second display, desktop bound to the wrong one. Only active with `nmxamd=1`. TRIED #54-55 |
| `patches/libdrm/0001` | NMXGPU's device nodes carry a sequence in their device number; libdrm misread it and RADV saw zero GPUs. TRIED #47-48 |
| `patches/plugin/0001` | The plugin decodes Apple's shader bitcode with Apple's own LLVM (in macOS) when it ships none. TRIED #49 |
| Zero-copy flips (`boot-helpers.sh`: `nmx-flip`) | The default copies every 4K frame on the CPU: 3.6 s a frame here. TRIED #64 |
| Allow list `desktop` | `*` (every process) crash-loops the login window (GA403WM Step 34). TRIED #62 |
| Safety net (`wdtstop/`, `boot-helpers.sh`) | GPU boots run under the chipset watchdog until healthy. TRIED #35-40, #65 |

## Requirements

- macOS 26 Tahoe installed with this repo's EFI ([docs/INSTALL.md](../docs/INSTALL.md)), SMBIOS `MacPro7,1`.
- Xcode Command Line Tools (`xcode-select --install`), about 25 GB free, a network connection.
- Your machine's own **VFCT** ACPI table (the GPU's VBIOS). From Linux: `sudo cat /sys/firmware/acpi/tables/VFCT >
  hardware/acpi/VFCT`, or OpenCore's SysReport. It's git-ignored; never publish it.
- One monitor on HDMI.

## Setup

All `gpu/*.sh` commands run **on the Mac**, from a clone of this repo. They build into `~/develop` (override with
`NMX_DEVELOP`).

### 1. OpenCore: variant A2

On the Mac, build the small kexts the config injects:

```sh
gpu/wdtstop/build.sh         # HX370WdtStop: stops the chipset watchdog OpenCore arms, except on GPU test boots
gpu/bootfbguard/build.sh     # HX370BootFBGuard: keeps Apple's generic framebuffer off the 890M on GPU boots
cpu/idle/build.sh            # HX370Idle: idle cores in CC6, Zen 5 cores first (CPU boost; inert until enabled)
cpu/amdcppc.sh               # AmdCppc: CPPC on, so the Zen 5 cores boost to 5.1 GHz (read-only until enabled)
```

Copy the four `.kext` bundles (`gpu/wdtstop/out/`, `gpu/bootfbguard/out/`, `cpu/idle/out/`, and AmdCppc from
`~/develop`) into `.cache/local-kexts/` of the clone you build the EFI with, put your VFCT at `hardware/acpi/VFCT`,
then:

```sh
tools/build.py --variants          # -> build/variants/A2/EFI
```

and copy `build/variants/A2/EFI` to the Mac's EFI partition (`sudo diskutil mount disk0s1`; keep a backup of the old
one). What A2 changes from the base config:

| Setting | Value | Why |
|---|---|---|
| `csr-active-config` | `0x0A43` | loads self-built kexts, writes NVRAM, and lets the WindowServer sandbox rule be added (it needs `authenticated-root` off) |
| boot-args | read from NVRAM, not the config | the safety net changes them between boots |
| `HX370VFCT.kext` | generated from your VFCT | the fork reads the VBIOS from an `ACPI Tables` property Tahoe no longer publishes |
| `WdtArm.efi` | 300 s | arms the AMD FCH watchdog at every boot (`efi/wdtarm/`) |
| `HX370Idle`, `AmdCppc` | injected, inert | CPU boost, turned on at boot by the `cpu-perf` daemon (step 5) |
| quiet boot | no `-v`, no OpenCore log file | daily use; the logs come back with `Misc.Debug.Target` 67 |

Reboot into it, then set the boot-args once (AMFI off is required by the Metal plugin):

```sh
sudo nvram boot-args="keepsyms=1 debug=0x100 amfi_get_out_of_my_way=0x1 amfi=0x80 ipc_control_port_options=0 nmxmode=maxhz"
```

### 2. Build (about 30 minutes)

```sh
gpu/nmxgpu.sh sources && gpu/nmxgpu.sh build    # NMXGPU.kext
gpu/nmxgpu.sh accel                             # NMXAccel.kext, NMXAGDC.kext
gpu/firmware.sh                                 # the 13 AMD firmware files, SHA-256 checked
gpu/radv.sh sources && gpu/radv.sh tools && gpu/radv.sh build    # libdrm + RADV
gpu/userland.sh build                           # Vulkan loader, shader translator, Metal plugin
xcrun clang -fobjc-arc -framework Foundation -framework Metal gpu/tools/mtlprobe.m -o ~/develop/mtlprobe
```

Every source is pinned (commit, tag or SHA-256) in the scripts.

### 3. Install

```sh
gpu/nmxgpu.sh install ~/develop/firmware   # then System Settings -> Privacy & Security -> Allow, choose "Not Now"
gpu/userland.sh install                    # /Library/GPUBundles, allow list "desktop"
gpu/boot-helpers.sh install                # LaunchDaemons; adds the WindowServer sandbox rule and REBOOTS once
```

### 4. First GPU boot

The daemons arm the GPU for every boot from now on. To start right away:

```sh
sudo nvram nmxaccel-arm=1
sudo nvram boot-args="$(nvram boot-args | cut -f2-) nmxamd=1 hxtest=1"
sudo reboot
```

Check after login:

```sh
~/develop/mtlprobe                              # "Metal devices: 1 ... PASS"
sysctl debug.nmxaccel_flip debug.nmxaccel_flip_latched debug.nmxaccel_flip_fallback   # 1, growing, 0
cat /Library/HX370/gpu-default.log              # "GPU boot healthy at ... s"
```

### 5. 4K at 120 Hz, HiDPI, CPU boost

- **Refresh rate:** `nmxmode=maxhz` (in the boot-args above) picks the monitor's preferred size at its highest
  refresh the link can carry: 4K120 as YCbCr 4:2:0 over HDMI 2.0 when the EDID lists it (TRIED #95). Without it you
  get the EDID's preferred mode (4K60). `nmxmode=2560x1440@120` picks a size and refresh.
- **HiDPI:** System Settings -> Displays shows "looks like 2560x1440" (a 5120x2880 mode scaled by the display engine,
  TRIED #99). From a shell: `xcrun clang -framework CoreGraphics -framework CoreFoundation gpu/tools/dispmode.c -o
  ~/develop/dispmode`, then `~/develop/dispmode 2560 1440 120 session` to try it until logout, without `session` to
  keep it.
- **CPU boost:** `gpu/boot-helpers.sh install` also installs `cpu-perf`, which turns on CPPC (Zen 5 cores 2.0 -> 5.1
  GHz), CC6 idle and the Zen 5 core preference at every boot (TRIED #94). Check: `sysctl debug.hx370_idle_stats`.

## Safety net

| Boot | What happens |
|---|---|
| GPU boot (`nmxamd=1 hxtest=1` in NVRAM boot-args) | `gpu-oneshot` removes the flags from NVRAM at once, so if this boot freezes, the next one is normal. The watchdog (armed by OpenCore, 300 s) is restarted every 20 s while the network answers (`wdt-pet`). Once the boot is healthy, `gpu-default` stops the watchdog and arms the GPU again for the next boot |
| Frozen GPU boot | The chipset resets the machine within 5 minutes; the next boot is normal |
| Normal boot | `gpu-default` counts the failure and arms the GPU again; after 3 failures in a row it stops trying (`sudo nvram -d hx-gpu-fails` to retry) |

> [!NOTE]
> With FileVault on, every reboot waits for your password before macOS can read the disk, and none of the daemons above
> run until then. The watchdog kext stops itself at 150 s once NMXGPU's framebuffer is up, so a boot waiting at the
> password isn't reset; the "healthy" check and re-arming happen after you log in.

**After an NVRAM reset** (stuck boots, a firmware reset): the boot-args and macOS's approval of the GPU drivers are
gone, and every boot is the 1080p fallback. `sudo /Library/HX370/fix-gpu.sh` (`gpu/fix-gpu.sh`) puts the boot-args
back, asks for the approval and says when to restart (TRIED #102).

Turn the GPU off: `sudo touch /Library/HX370/gpu-default.off`, remove `nmxamd=1 hxtest=1` from `nvram boot-args`,
reboot. Remove everything: `gpu/boot-helpers.sh uninstall`, `gpu/userland.sh uninstall`, `gpu/nmxgpu.sh uninstall`.

## Troubleshooting

| Symptom | Cause, fix |
|---|---|
| Back on the 1080p screen (or a frozen low-res one) after stuck boots or an NVRAM reset | An NVRAM reset clears the boot-args and macOS's approval of the GPU drivers (it rebuilds its driver collection without them). `sudo /Library/HX370/fix-gpu.sh` (`gpu/fix-gpu.sh`): restores the boot-args, asks for the approval (System Settings -> Privacy & Security -> Allow), says when to restart. TRIED #102 |
| Black screen during boot, resets after ~5 min | The intermittent modeset freeze; the next boot is normal. Breadcrumbs: `nvram nmxgpu-stage nmxaccel-stage` |
| Two displays, one of them 1080p and invisible | `HX370BootFBGuard` not loaded: check the OpenCore config and `kmutil showloaded \| grep BootFBGuard` |
| Blank or frozen desktop, cursor moves | `sysctl debug.nmxaccel_pipe_perform` stays 0: NMXGPU doesn't own the display (patch `fork/0003` missing). Stays above 0 but the screen is stale or slow: flips are off, `sudo sysctl -w debug.nmxaccel_flip=1` |
| Login screen restarts every ~10 s | Never restart WindowServer at the login window (TRIED #61); reboot |
| `Metal devices: 0` | `RADV_DEBUG=startup ~/develop/mtlprobe`; "drmGetDevice2 failed" or no device: libdrm patch missing |
| "translation produced nothing" | the plugin found no LLVM: plugin patch missing |
| Logged out once soon after login | WindowServer hung on a first-time shader translation (TRIED #53); it's cached afterwards |

## Credits and licences

- NullMoth's driver and the GA403WM project's 890M work: [thanhnndev/nvidia-macos-driver](https://github.com/thanhnndev/nvidia-macos-driver),
  [thanhnndev/ga403wm-hackintosh](https://github.com/thanhnndev/ga403wm-hackintosh). PolyForm Noncommercial 1.0.0:
  personal, noncommercial use only. This repo carries patches to it, not its code or binaries.
- Linux `amdgpu` (GPL-2.0/MIT), FreeBSD drm-kmod and LinuxKPI (BSD/MIT), Mesa and libdrm (MIT), Khronos Vulkan loader
  (Apache-2.0), AMD firmware (`LICENSE.amdgpu`, fetched alongside).
- The WindowServer sandbox rule and the flip-default daemon are adapted from GA403WM's scripts (BSD-3-Clause-Clear).
