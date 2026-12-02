# hackintosh-hx370

OpenCore EFI, tooling and a GPU driver setup to run **macOS 26 Tahoe** on a **Beelink SER9 Pro** (AMD Ryzen AI 9 HX 370,
"Strix Point", Zen 5, Radeon 890M). Other Ryzen AI 300 mini PCs and laptops are close enough to start from here, but
every ACPI table, PCI path and quirk below was checked on this one machine.

**Status 2026-12-02 15:50 UTC+6: macOS 26.7.3 on the internal NVMe, all 24 threads and 32 GB, a GPU-drawn desktop on the Radeon
890M at 4K 120 Hz with HiDPI "looks like 2560x1440", CPU boost to 5.1 GHz, audio and Bluetooth. Daily use; 10 of 10
unattended test boots healthy** (the GPU part is experimental: [gpu/README.md](gpu/README.md)).

| | Item | State |
|---|---|---|
| ✅ | Boot and install (OpenCore 1.0.8, AMD_Vanilla, SMBIOS `MacPro7,1`) | Works, from USB and from the internal disk |
| ✅ | 24 threads, 32 GB RAM | Works |
| ✅ | USB (keyboard, mouse, storage) | Works (`ItlXhciKick` fixes the Strix xHCI interrupt) |
| ✅ | Radeon 890M: GPU-drawn desktop (Metal), 4K at 120 Hz, HiDPI "looks like 2560x1440" | **Experimental**: [gpu/README.md](gpu/README.md); Metal for apps not yet |
| ✅ | Network over a USB-C Ethernet adapter | Works |
| ✅ | CPU boost | Zen 5 cores 2.0 -> 5.1 GHz, Zen 5c to 3.3 GHz (AmdCppc CPPC + `cpu/idle` HX370Idle, TRIED #94); macOS can't tell the two core types apart, and still shows "2 GHz" |
| ❌ | Onboard 2.5 GbE (RTL8125) and Wi-Fi (Intel AX200) | Not yet: both cards go dead right after macOS configures them (TRIED #87-88); use a USB Ethernet adapter |
| ✅ | Bluetooth (Intel AX200, USB) | On (IntelBluetoothFirmware + BlueToolFixup; TRIED #89) |
| ✅ | Audio (Conexant on the AMD HDA) | Built-in output and microphone (SimpleHDA, TRIED #69-71) |
| ✅ | Auto-login, FileVault off | Works; FileVault can't be changed while the system seal is broken (GPU setup) |
| ⚠️ | Shutdown | The machine powers back on (the firmware reports a sleep reset, TRIED #84-86): switch off with the power button |
| ⚠️ | Login | ~2 boots in 10, WindowServer restarts once before login and recovers by itself (TRIED #100) |
| ❌ | Sleep (display sleep works), HDMI audio, USB4/Thunderbolt, the NPU, AirDrop/Handoff | Not supported |

## Quick start

```bash
tools/build.py                    # build/EFI  (downloads pinned deps, sha256-checked)
tools/fetch-recovery.sh tahoe     # build/com.apple.recovery.boot  (macOS 26 from Apple)
sudo tools/make-usb.sh /dev/sdX   # erases that USB stick, writes EFI + recovery
```

Then [docs/INSTALL.md](docs/INSTALL.md) (BIOS settings, install, after the install), then
[gpu/README.md](gpu/README.md) for the GPU. Before changing anything, read [docs/TRIED.md](docs/TRIED.md): every attempt
so far, numbered, with its result and what not to repeat.

## What made it boot

| Problem | Fix |
|---|---|
| boot.efi: `EB.MM.AKM ... STOP 0x16` (no room for the kernel) | `DevirtualiseMmio` + `SetupVirtualMap` |
| macOS found no CPUs (no `AppleACPICPU` line), froze | `SSDT-CPUR` with unconditional `Processor` objects (Dortania form) |
| firmware NVRAM runtime code page-faulted on `0xFED802B0` | `MmioWhitelist` 0xFD000000 / 0xFEE00000 / 0xFEE01000 |
| Zen 5 APIC timer | OpenCore 1.0.8 with the Zen 5 timer patch |
| USB input lagged or died | `ItlXhciKick` (Apple's xHCI misses ring-1 interrupts on Strix) |
| with all CPUs, Recovery never reached its UI | itlwm disabled (the Intel Bluetooth kexts are back since TRIED #89, with the Intel-on-macOS-12+ NVRAM entries) |
| Tahoe panic `IPI timeout` | `debug=0x100`, never `debug=0x8` (kprintf to a UART that doesn't exist) |
| AppleMCEReporter panic risk (Kernel→Block can't reach it) | `AppleMCEReporterDisabler.kext` |

## What's in the EFI

| Piece | Why this machine needs it |
|---|---|
| AMD_Vanilla kernel patches, core count `0x0C` | macOS kernel only knows Intel CPUs; 12 physical cores |
| `SSDT-CPUR` | firmware declares CPUs only as `ACPI0007` devices; macOS needs `Processor` objects (24, IDs from the MADT), declared unconditionally |
| `DevirtualiseMmio` + `SetupVirtualMap` + `MmioWhitelist` (3 regions) | boot.efi memory map; firmware runtime services keep their MMIO |
| `SSDT-EC-USBX` | the board has no EC at all; macOS won't boot without one; USB power properties |
| `AppleMCEReporterDisabler.kext` | AppleMCEReporter panics on AMD with `MacPro7,1` (it's in the System KC, so `Kernel → Block` can't remove it) |
| `ProvideCurrentCpuInfo`, `DummyPowerManagement` | standard AMD requirements |
| Lilu, VirtualSMC, RestrictEvents | base, SMC, hides MacPro7,1 warnings |
| `ItlXhciKick` | Strix xHCI interrupt fix |
| AppleALC, `layout-id` 21 on `Pci(0x8,0x1)/Pci(0x0,0x6)` | Conexant CX20632 on the AMD HDA controller |
| NVMeFix | NVMe power management |
| IntelBluetoothFirmware, IntelBTPatcher, BlueToolFixup + NVRAM `bluetoothExternalDongleFailed`/`bluetoothInternalControllerInfo` | Bluetooth on the AX200's USB half |
| SimpleHDA | audio (macOS 26 has no AppleHDA) |
| itlwm, LucyRTL8125 | shipped **disabled** (see the status table) |
| Variant `A2` adds: `HX370VFCT`, `HX370WdtStop`, `HX370BootFBGuard`, `HX370Idle`, `AmdCppc`, `WdtArm.efi`, SIP `0x0A43`, boot-args from NVRAM, quiet boot | the GPU setup, its safety net and CPU boost ([gpu/README.md](gpu/README.md)) |

## Layout

| Path | What |
|---|---|
| `tools/build.py` | the whole EFI build; hardware constants at the top, config in `make_config()` |
| `variants.json` | config variants (`build.py --variants`); `A2` is the daily GPU config |
| `deps.json` | pinned URLs + sha256 of OpenCore, kexts, AMD patches |
| `acpi/*.dsl` | SSDT sources (compiled at build time with `iasl`) |
| `gpu/` | the Radeon 890M stack: build and install scripts, our patches (`gpu/patches/fork/0001-0007`), small kexts, boot daemons, test tools, `fix-gpu.sh` ([gpu/README.md](gpu/README.md)) |
| `cpu/` | CPU boost: `amdcppc.sh` (AmdCppc build), `idle/` (HX370Idle: CC6 idle + Zen 5 core preference), `bench.sh` |
| `efi/theme/` | an OpenCanopy picker theme drawn from code; **off** (`tools/build.py --theme`, USB tests only: TRIED #101) |
| `efi/wdtarm/` (`WdtArm.efi`), `tools/wdt.py` | AMD FCH hardware watchdog: resets a hung boot |
| `docs/INSTALL.md`, `docs/TRIED.md` | install guide; every attempt and its result |
| `plans/` | the GPU plan and its layer-by-layer status |
| `hardware/` | inventory, BIOS settings, monitor EDID notes (personal tables like MSDM and VFCT are git-ignored) |
| `tools/collect-logs.sh`, `tools/summarize-oclog.py`, `tools/test-variant.sh`, `tools/run-queue.sh`, `tools/ramscan.py` | boot logs off the stick, unattended test boots, macOS's log recovered from RAM after a reset |
| `tools/decode-panic.py`, `tools/ips-threads.py`, `tools/collect-nvram.sh` | panic reports, crash/hang stacks, Apple NVRAM variables |
| `tools/fetch-recovery.sh`, `tools/make-usb.sh`, `tools/get-iasl.sh` | installer media, `iasl` |
| `tools/reboot-stress.sh` | N unattended restarts of the installed Mac over SSH, one health line per boot (`logs/STRESS/`) |
| `tools/check-privacy.py`, `.githooks/pre-push` | blocks pushes that contain serials, MACs, addresses or personal paths |
| `local/` (git-ignored) | `smbios.json` (serial, MLB, UUID, ROM): keep it, never commit it |

## Privacy

Your SMBIOS identity (`local/smbios.json`), the MSDM (Windows key) and VFCT (VBIOS) tables, MAC addresses and photos'
EXIF never belong in a commit. `git config core.hooksPath .githooks` turns on the pre-push check.

## Licence

This repo's own code and docs: [MIT](LICENSE). Not covered by it: the third-party projects it downloads and builds (OpenCore, kexts, Mesa, Linux amdgpu, AMD firmware: each under its own licence), and the NullMoth/GA403WM driver fork, which is PolyForm Noncommercial 1.0.0; this repo carries only patches to it (`gpu/patches/`), see [gpu/README.md](gpu/README.md#credits-and-licences).

## Credits

OpenCore (Acidanthera), AMD_Vanilla (AMD-OSX), Dortania's guide; the GPU stack's credits are in
[gpu/README.md](gpu/README.md#credits-and-licences).
