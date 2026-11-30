# Hardware inventory: Beelink SER9 (`local-hx370`)

Read from the running Fedora 45 Server on 2026-11-30 (`lspci -nn`, `lsusb`, `/sys`, `dmidecode`, ACPI dump).
Raw ACPI tables are in [`acpi/`](acpi/) (the MSDM table, which holds the Windows key, is left out on purpose).
Re-dump after a BIOS update with `tools/dump-hw.sh`.

| Part | Detail | PCI ID / ACPI path | macOS |
|---|---|---|---|
| Board / BIOS | AZW SER9, AMI `SER9T204` (2025-02-21), UEFI, Secure Boot off | | ✅ |
| CPU | Ryzen AI 9 HX 370, Zen 5 family 0x1A model 0x24, 12 cores (4 Zen 5 + 8 Zen 5c) / 24 threads | `\_SB.PLTF.C000`–`C017` (ACPI0007 only) | ⚠️ AMD_Vanilla patches + `SSDT-CPUR`; Zen 5 is not a known-good target yet |
| RAM | 32 GB LPDDR5X-8000 (4 × 8 GB Micron, soldered) | | ✅ |
| iGPU | Radeon 890M (RDNA 3.5, "Strix") | `1002:150e` `\_SB.PCI0.GPPA.VGA_` | ⛔ no driver exists; boots on the UEFI framebuffer only |
| HDMI/DP audio | Radeon HDA | `1002:1640` | ⛔ needs the GPU driver |
| Audio | Conexant CX20632 on AMD HDA | `1022:15e3` `\_SB.PCI0.GPPA.AZAL`, `PciRoot(0x0)/Pci(0x8,0x1)/Pci(0x0,0x6)` | ✅ AppleALC, layout 21 (alt. 20, 23, 28) |
| Ethernet | Realtek RTL8125 2.5GbE (rev 05) | `10ec:8125` `\_SB.PCI0.GPP5.WLAN` | ✅ LucyRTL8125Ethernet |
| Wi-Fi | Intel AX200 | `8086:2723` `\_SB.PCI0.GPP7.WWAN` | ✅ itlwm + HeliPort app (no AirportItlwm build for macOS 15+) |
| Bluetooth | Intel AX200 BT (USB `8087:0029`) | XHC0 port 4/5 (hard-wired) | ✅ IntelBluetoothFirmware + IntelBTPatcher + BlueToolFixup |
| NVMe | Crucial P3 1 TB (Micron 2550 controller), Fedora on all of it | `1344:5416` `\_SB.PCI0.GPP3.NVME` | ✅ (but no free space, see INSTALL) |
| USB | 4 × AMD xHCI: XHC1 (1+1 ports), XHC0 (5+2), XHC3 (1+1), XHC4 (1+1) | `1022:151e/151f/151a/151b` | ✅ every controller is under the 15-port limit, so no map is needed to boot |
| USB4 | 2 × AMD USB4 NHI | `1022:151c/151d` | ⛔ not supported |
| NPU | XDNA 2 | `1022:17f0` | ⛔ |
| EC | none (no PNP0C09 device anywhere) | | fake EC in `SSDT-EC-USBX` under `\_SB.PCI0.SBRG` |

## ACPI facts the SSDTs depend on

- LPC bridge: `\_SB.PCI0.SBRG` (00:14.3).
- CPUs: only `Device (Cxxx) { _HID "ACPI0007" }` under `\_SB.PLTF` (SSDT "CPUSSDT"). MADT Processor IDs are `0x00`–`0x17`, all enabled.
- FADT: PM1a event block `0x800`, PM timer `0x808`, Low Power S0 Idle = 1 (Modern Standby, so expect no S3 sleep).
- PCIe BAR of the iGPU sits above 4 GB (`0x7800000000`), so Above 4G Decoding is already on.
