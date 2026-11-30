# Boot attempts: findings and decisions

Every boot leaves an `opencore-*.txt` on the stick partition it started from. `tools/collect-logs.sh` copies them here (one folder per partition label), writes a `*.summary.md` next to each and rebuilds [INDEX.md](INDEX.md). This file records what each round taught and what changed because of it. Newest first.

## Round 3: PCI enumeration variants (stick written 2026-11-30 23:38 UTC+6)

All keep the round-2 Booter fix (DevirtualiseMmio + SetupVirtualMap) and test the PCI stall:

| Partition | AM5 "Fix PCI bus enumeration" patch | boot-arg | Why |
|---|---|---|---|
| E-HOTPLUG | ✅ | | AMD_Vanilla: "macOS may not enumerate devices on the PCI bus properly when on-board WiFi and on-board Thunderbolt are both enabled". The SER9 has 2 × USB4 + AX200 Wi-Fi on board |
| F-NPCI3000 | | `npci=0x3000` | standard fix for a stall at the start of PCI configuration |
| G-HP-NPCI | ✅ | `npci=0x3000` | both |
| H-NPCI2000 | | `npci=0x2000` | milder npci value |

Confirmed from the round-2 log: partition A reached the kernel handoff (valid slides widened from 81–150 to 81–255, no boot.efi errors), so round 3 builds on A.

## Round 2 result (booted ~23:30 UTC+6): ✅ boot.efi fixed, ⛔ kernel stalls at PCI

Photos: [security init](photos/2026-11-30-round2-kernel-1-security-init.jpg), [PCI stall](photos/2026-11-30-round2-kernel-2-pci-stall.jpg) (the kernel log exists only on screen when it hangs; there is no file).

- The kernel started (no more STOP 0x16): AMD patches work on Zen 5, our SSDTs load (`ECUSBX`, `CPUR` listed), AppleKeyStore / CoreAnalytics / LockdownMode start.
- Last line: `pci (build 11:22:54 Jul 14 2025), flags 0xc3080`, then nothing: IOPCIFamily stalls at the very start of PCI configuration.
- ACPI: `[\_SB_.PCI0.SBRG.EC0_] Namespace lookup failure` while loading `SSDT:CPMGPIO0` (1 table load failure, 32 successful). That AMD table adds a `Scope (\_SB.PCI0.SBRG.EC0)` with an EmbeddedControl region and GPIO `_AEI` wake events; the board has no EC0 at all, so the table can't load on Linux either. Not the stall; revisit if GPIO wake events matter later.

## Round 2: four Booter variants on one stick (written 2026-11-30 19:27 UTC+6)

Partitions (pick with F7; the OpenCore you start decides the config, whichever dmg entry you then choose; its picker shows `UEFI Shell [config <label>]`):

| Partition | DevirtualiseMmio | SetupVirtualMap | AllowRelocationBlock | Why |
|---|---|---|---|---|
| A-DMMIO-VM | ✅ | ✅ | | fix reported for this exact error on AM5 / Z690 ([nullmoth/1401#9](https://github.com/nullmoth/1401/issues/9), [#95](https://github.com/nullmoth/1401/issues/95)) |
| B-DMMIO | ✅ | | | isolates DevirtualiseMmio |
| C-DMMIO-RB | ✅ | ✅ | ✅ | if A still can't fit the kernel in low memory |
| D-VMAP | | ✅ | | control |

Also changed for every variant:
- `AppleMCEReporterDisabler.kext` added. Round 1's log showed the `Kernel → Block` for `com.apple.driver.AppleMCEReporter` was `Unsupported` (that kext is in the System KC, which OpenCore can't edit), so it would have panicked the kernel later on MacPro7,1.
- Logging: `DisplayLevel` 0x80000042 (adds INFO: memory map, MMIO devirtualisation, slide details) and `SysReport` (ACPI/SMBIOS/audio dump to `SysReport/` on the partition).

## Round 1: base config, single partition `OPENCORE` (2026-11-30 19:12–19:17 UTC+6)

- 19:12: picked "NO NAME" (Fedora's unlabeled ESP, shim fallback). Not a macOS attempt. The installer entry was hidden by `HideAuxiliary`; now off.
- 19:16: picked `OPENCORE (external) (dmg)`. OpenCore did everything right: Sequoia 15.6 kernel (24.6.0), all AMD patches applied (core count 12), all kexts injected. Then Apple's `boot.efi` failed to allocate kernel memory:

  ```
  #[EB.MM.AKM|!] Err(0xE) <- EB.MM.MKP
  #[EB.BST.FBS|MM!] 0 <- EB.MM.AKMr2 0x1400 0x0
  #[EB|STOP] 0x16          -> 🚫 support.apple.com/mac/startup
  ```

  Only 70/256 KASLR slides usable (81–150). Firmware map: ~800 MB of runtime MMIO (PCIe config space at 0xE0000000, 514 MB at 0x880000000, regions just below 4 GB) and a 128 MB runtime-data block at 0x7027F000. With `DevirtualiseMmio` off, boot.efi has to map all of that MMIO itself; the same error chain on Ryzen 9000 / Z690 went away with `DevirtualiseMmio` on. The one Strix Point report ([nullmoth/1401#164](https://github.com/nullmoth/1401/issues/164), HX 375) is still unsolved, so this is not proven for this chip yet.

## Open items

- **IOMMU:** BIOS shows it greyed out at Auto (AMD CBS → NBIO Common Options); it is active (Linux sees IVHD and 31 groups). The menu's lock comes from the CBS driver at runtime, not from a setting we can reach. macOS has no AMD-Vi driver and ignores IVRS, so it doesn't matter for boot.efi. If a later round shows USB/NVMe DMA failures after the kernel starts, revisit (dropping IVRS via `ACPI → Delete` is the first thing to try; writing `AmdSetup` from Linux is possible but risky).
- `OS.dmg.root_hash` "not found" in boot.efi is normal for a recovery image (summaries filter it).
