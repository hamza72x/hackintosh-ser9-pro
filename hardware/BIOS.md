# SER9 BIOS (AMI Aptio, `SER9T204`): what's there and how it's set

Checked on 2026-11-30 against the firmware itself, not generic AMD advice:

- **Menus:** extracted from Beelink's own `SER9T204_a1.rom` (from `SER9T204_ACPI.zip`, the download link in Beelink's Aug–Sept 2025 BIOS summary; sha256 `36283518…e65c`) with UEFIExtract NE A76 + IFRExtractor-RS 1.6.1. The relevant forms are in [`bios-ifr/`](bios-ifr/).
- **Current values:** `AmdSetup` (AMD CBS) and `AMD_PBS_SETUP` (AMD PBS) read from `/sys/firmware/efi/efivars` on the running box and decoded with `tools/decode-bios-setup.py`. `Setup`, `PCI_COMMON` and the USB store are not readable from the OS, so for those only the defaults are known.

| Setting | Menu path | Now | Default | For macOS |
|---|---|---|---|---|
| Secure Boot | Security → Secure Boot | **Disabled** (`SecureBoot` var = 0) | | ✅ leave |
| CSM | *does not exist*: no `CsmDxe` module in the image | n/a | n/a | ✅ nothing to do |
| Boot mode select | Boot | unknown | UEFI | keep **UEFI** (`LEGACY` can't work without CSM) |
| Fast Boot | Boot → Fast Boot | unknown | Disabled | check it's **Disabled** |
| Above 4G Decoding | Advanced → PCI Subsystem Settings | **Enabled** (iGPU BAR mapped at `0x7800000000`) | Enabled | ✅ leave |
| Re-Size BAR Support | Advanced → PCI Subsystem Settings | unknown | Disabled | leave as is (`ResizeAppleGpuBars = -1` ignores it) |
| IOMMU | Advanced → AMD CBS → NBIO Common Options → IOMMU | **Auto = active** (IVHD present, 31 IOMMU groups in Linux) | Auto | **greyed out on the real machine** (checked 2026-11-30): the CBS driver locks it at runtime (question flag 0x04 = callback), so the IFR's static grey-out rule doesn't tell the whole story. Leave it; macOS ignores IVRS. See `logs/NOTES.md` → Open items |
| Pre-boot DMA Protection | same page, only shown when IOMMU = Enabled | Auto | Auto | hidden once IOMMU is Disabled |
| iGPU Configuration | Advanced → AMD CBS → NBIO Common Options → GFX Configuration | UMA_SPECIFIED | UMA_SPECIFIED | ✅ leave. **Never "iGPU Disabled"**: that kills the only display |
| UMA Frame buffer Size | same page | **4G** | 4G | optional **512M**: macOS can't use the iGPU, so 4 GB of RAM sits reserved for nothing |
| XHCI Hand-off | Advanced → USB Configuration | unknown | Enabled | ✅ leave Enabled (OpenCore's `ReleaseUsbOwnership` covers it too) |
| Legacy USB Support | Advanced → USB Configuration | unknown | Enabled | ✅ leave |
| SVM Enable | Advanced → AMD CBS → CPU Common Options | Auto | Auto | ✅ leave |
| Above 4GB MMIO Limit | Advanced → AMD PBS | 40bit (1TB) | 40bit (1TB) | ✅ leave |
| NVME D3Cold / USB4 ACPI _DEP | Advanced → AMD PBS | Disabled / Disabled | same | ✅ leave |

All AMD CBS and PBS values match the factory defaults; the only differing bytes are the firmware's own header/checksum fields.

Hidden by Beelink (suppressed in the menus): Super IO, AMI Graphic Output Protocol Policy, AMD PMF, DASH, UEFI Variables Protection, AGESA wrapper.

Keys: `Del` for setup and `F7` for the boot menu are what Beelink owners report on the Beelink forum; the hotkeys aren't stored as readable strings in the image, so they're not confirmed from the firmware.
