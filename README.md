# hackintosh-hx370

OpenCore EFI and tooling to boot macOS on a **Beelink SER9** (AMD Ryzen AI 9 HX 370, "Strix Point", Zen 5), the box at `ssh local-hx370`.

**Status (2026-11-30 19:27 UTC+6):** first boot reached Apple's boot.efi (all AMD patches and kexts applied) and failed allocating kernel memory (`STOP 0x16`); a 4-variant stick testing `DevirtualiseMmio` is written. See [logs/NOTES.md](logs/NOTES.md). Target: macOS 15 Sequoia, SMBIOS `MacPro7,1`, OpenCore 1.0.8.

> [!WARNING]
> Two hard limits, read [docs/INSTALL.md](docs/INSTALL.md) before starting:
> - **No graphics acceleration, ever.** The Radeon 890M (RDNA 3.5) has no macOS driver. macOS runs on the UEFI framebuffer: slow UI, no Metal, one screen, monitor must be on at boot.
> - **No free disk.** Fedora fills the 1 TB NVMe on XFS, which can't shrink. macOS needs a second NVMe, a USB SSD, or a reinstall.

## Quick start

```bash
tools/build.py                    # build/EFI  (downloads pinned deps, sha256-checked)
tools/fetch-recovery.sh           # build/com.apple.recovery.boot  (macOS 15 from Apple)
sudo tools/make-usb.sh /dev/sdX   # erases that USB stick, writes EFI + recovery
```

Then follow [docs/INSTALL.md](docs/INSTALL.md): BIOS settings, boot, install, troubleshooting.

## What's in the EFI

| Piece | Why this machine needs it |
|---|---|
| AMD_Vanilla kernel patches, core count `0x0C` | macOS kernel only knows Intel CPUs; 12 physical cores |
| `SSDT-CPUR` | firmware declares CPUs only as `ACPI0007` devices; macOS needs `Processor` objects (24, IDs from the MADT) |
| `SSDT-EC-USBX` | the board has no EC at all; macOS won't boot without one; USB power properties |
| Kernel `Block` AppleMCEReporter | panics on AMD with `MacPro7,1` |
| `ProvideCurrentCpuInfo`, `DummyPowerManagement` | standard AMD requirements |
| Lilu, VirtualSMC, RestrictEvents | base, SMC, hides MacPro7,1 warnings |
| AppleALC, `layout-id` 21 on `Pci(0x8,0x1)/Pci(0x0,0x6)` | Conexant CX20632 on the AMD HDA controller |
| LucyRTL8125Ethernet | 2.5GbE |
| itlwm (+ `build/HeliPort.dmg`) | Intel AX200 Wi-Fi |
| IntelBluetoothFirmware, IntelBTPatcher, BlueToolFixup | AX200 Bluetooth |
| NVMeFix | NVMe power management |

Not supported, and nothing to add: GPU acceleration, HDMI audio, USB4/Thunderbolt, the NPU, AirDrop/Handoff (Intel Wi-Fi). Sleep is unlikely to work (the firmware is Modern Standby only).

## Layout

| Path | What |
|---|---|
| `tools/build.py` | the whole build; hardware constants at the top, config in `make_config()` |
| `deps.json` | pinned URLs + sha256 of OpenCore, kexts, AMD patches |
| `acpi/*.dsl` | SSDT sources (compiled at build time with `iasl`) |
| `hardware/` | inventory and the device's raw ACPI tables (MSDM left out) |
| `tools/dump-hw.sh` | re-dump ACPI + MAC from the device (after a BIOS update) |
| `variants.json` | config variants for testing several Booter setups in one session (`build.py --variants`, `make-usb.sh --variants`) |
| `tools/collect-logs.sh`, `tools/summarize-oclog.py` | pull boot logs off the stick, summarise each boot, keep `logs/INDEX.md` |
| `logs/` | every boot's OpenCore log + summary, `INDEX.md` (generated), `NOTES.md` (findings per round) |
| `tools/fetch-recovery.sh`, `tools/make-usb.sh` | installer media |
| `tools/get-iasl.sh` | builds `iasl` locally if `acpica-tools` isn't installed |
| `local/` (git-ignored) | `smbios.json` (serial, MLB, UUID, ROM): keep it, never commit it |
