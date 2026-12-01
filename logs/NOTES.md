# Boot attempts: findings and decisions

Every boot leaves an `opencore-*.txt` on the stick partition it started from. `tools/collect-logs.sh` copies them here (one folder per partition label), writes a `*.summary.md` next to each and rebuilds [INDEX.md](INDEX.md). This file records what each round taught and what changed because of it. Newest first.

## Round 5 results so far

### O-CPUR-1CPU (2026-12-01 00:01 UTC+6): 🔶 big step, then a panic in firmware runtime code

With the new SSDT-CPUR and `cpus=1` macOS got past every earlier stop: `IOAPIC: Version 0x21 Vectors 64:87` / `88:111`, `ACPI: Executed 29 blocks of module-level executable AML code`, `ACPI: sleep states S4 S5`, AppleVTD, `RTC: lost battery power`, VirtualSMC (`efend: authenticated restart support is unavailable`), then:

```
panic(cpu 0 caller 0xffffff8016f3d64a): Kernel trap at 0xffffff8024c40b21, type 14=page fault
CR2: 0x00000000fed802b0   RAX: 0x00000000fed80000   (backtrace: frame at 0xffffff8024c40b21 has no kext name)
```

Reading: code dereferenced the *physical* address of the AMD FCH ACPI MMIO block (0xFED80000 + 0x2B0) right after VirtualSMC's EFI-runtime NVRAM call. The faulting RIP is outside the kernel and every kext. That is firmware runtime code whose MMIO pointer was never converted at SetVirtualAddressMap, because DevirtualiseMmio removed the runtime attribute from the 0xFD000000–0xFEDFFFFF region (which contains 0xFED80000). The same broken runtime path explains why no panic ever reached NVRAM, why the panic screen never rebooted on its own, and likely M's silent reset.
Fix under test: MmioWhitelist 0xFD000000 (+ 0xFEE00000, 0xFEE01000) = variants **P** (1 CPU) and **N** (all CPUs).
Photos: [1](photos/2026-12-01-round5-O-1cpu-panic-1.jpg), [2](photos/2026-12-01-round5-O-1cpu-panic-2.jpg).

### M-CPUR (2026-11-30 23:58 UTC+6): ⚠️ Fedora back < 2 min, no panic in NVRAM, no photo

Most likely the same firmware-runtime fault as O (it can't record a panic), unconfirmed.

## 🔍 Input bursts: the real cause is Apple's xHCI driver on Strix Point's single-vector controllers (2026-12-01)

Eliminated first, by measurement:
- **Timer clock:** patched OpenCore (opencore/) now measures the APIC timer: `OCCPU: APIC timer 23999700 Hz`, `BusFCvtn2t = 103077926` (was 9.6 MHz / 9597351). macOS clock exact (775.3 s uptime = 775 s wall). Input unchanged → real bug, not this one.
- **IOMMU:** Fedora with `amd_iommu=off` (firmware IOMMU state, plain MSI like macOS): stick reads 84 MB/s, 906 xHCI interrupts per 300 MB, no errors (vs 80 MB/s / 906 with IR).
- **CPU clock:** with `cpufreq.off=1` (firmware CPPC defaults, CPPC disabled) the core still runs ~3.2 GHz under load, benchmark 0.83 s vs 0.84 s under amd-pstate (tools/cpuperf.py).
- **Devices:** both are plain full-speed 1 kHz HID.

Cause, from [thanhnndev/ga403wm-hackintosh](https://github.com/thanhnndev/ga403wm-hackintosh) `docs/USB-XHCI-LAG.md` (same CPU, same controllers 1022:151e/151f/151a/151b, macOS 15.6.1 Recovery): Apple's AppleUSBXHCI programs three interrupters and puts every non-isochronous transfer event (keyboard, mouse, storage) on interrupter 1; Strix Point's xHCI exposes one MSI vector and interrupter 1 never raises it, so those events are consumed only when interrupter 0 fires on the MFINDEX wrap, every 2.048 s (measured there: 2060 ms → 5 ms). Explains key releases ~2 s late (auto-repeat bursts), the jumpy pointer and the very slow Recovery/installer.
Fix: `ItlXhciKick.kext` (their v1 release, Clear BSD, sha256 23c0a189…): calls Apple's own `IOFilterInterruptEventSource::signalInterrupt()` every 1 ms for AMD xHCI controllers; nothing patched or written except its `itlz0` statistics NVRAM variable. Added to the base config 2026-12-01 11:22 UTC+6.

Also seen in every run: `bluetoothd` crash loop (UART transport never appears) filling Recovery's RAM disk (`ReportCrash: No space left on device`). Open item.

## (superseded) Input bursts (one Tab = 8-9 Tabs, mouse overshoots): OpenCore gives macOS a wrong APIC timer clock (2026-12-01)

- Symptom on HX370-FINAL / Q8 with all CPUs: keys auto-repeat many times per press, the pointer can't be placed. Not CPU speed: duplicated keystrokes mean timers fire early.
- Linux on the same box: TSC constant/nonstop/synced on all 24 threads, clocksource `tsc`, 1996.249 MHz (OpenCore agrees: 1996.249 MHz). So the TSC is fine.
- Linux's `lapic` clockevent: mult 6438155, shift 32 → 1.499 MHz at Linux's divide-by-16 → **APIC timer input clock ≈ 23.98 MHz**.
- OpenCore told macOS `FSBFrequency 9597351 Hz` (`OCAK: BusFreq = 9597351Hz`, `Setting FSB and TSC for Family 0xF and ExtFamily 0xB`).
- XNU (no TSC-deadline timer on this CPU) arms every timer as `lapic_set_timer_fast(tmrCvt(count, busFCvtn2t))` with divide-by-1 (osfmk/i386/rtclock_native.c), so all kernel timers fire ~2.5x early.
- Cause, OpenCore 1.0.8 `Library/OcCpuLib/OcCpuLib.c`, Family 1Ah branch: reads `K10_PSTATE_STATUS` (current P-state *index*), treats bits 0-11 as a frequency ID, x5, truncates to UINT8, `FSBFrequency = CPUFrequency / that`. `ProvideCurrentCpuInfo` writes the result into the kernel's busFCvt constants; `PlatformInfo → DataHub → FSBFrequency` doesn't reach that path.
- Fix: patched OpenCore whose Family 1Ah path measures the local APIC timer against the TSC at boot (opencore/ in this repo).

## Speed: 1920x1080 framebuffer (2026-12-01)

The UI was slow because macOS draws every pixel on the CPU into the firmware framebuffer, which OpenCore had set to the monitor's 3840x2160 (`OCAE: Set screen resolution to 3840x2160`). UMA/"VRAM" size is irrelevant (macOS never uses the iGPU; the 4K framebuffer is ~33 MB). Base config now `UEFI → Output → Resolution = 1920x1080` (GOP mode 9; modes offered include 2560x1440 too). Stick partition 1's config.plist was swapped in place: the only diff was `Max` -> `1920x1080`.

## ✅ HX370-FINAL on screen (2026-12-01 morning): macOS Utilities

The final config (base build, no watchdog), booted unattended at 03:13 UTC+6, showed the Recovery **macOS Utilities** window (Restore from Time Machine / Reinstall macOS Sequoia / Safari / Disk Utility). [Photo](photos/2026-12-01-final-macos-utilities.jpg).

## ✅ Round 8 results (2026-12-01 02:20–03:12 UTC+6): reproducible, and the Wi-Fi/BT culprit is the *pair*

| Wi-Fi/BT kexts loaded | CPUs | Runs | Language Chooser (from first syslog line) |
|---|---|---|---|
| none | 24 | Q7, **Q8-REPEAT** | ✅ ✅ (+28 s on Q8) |
| itlwm only | 24 | **T8-ITLWM** | ✅ (+4.4 min) |
| Intel BT trio only | 24 | **T8-BT** | ✅ (+5.4 min) |
| itlwm + BT trio | 24 / 8 | N6, N7, R7 | ⛔ ⛔ ⛔ no UI, `bluetoothd` never starts |
| itlwm + BT trio | 1 | P6 | ✅ |

The AX200 is one Wi-Fi + Bluetooth combo card; both drivers loading firmware at once only fails with several CPUs (one CPU serialises them). Each alone works. Final config: both off for installing; after the install, enable itlwm alone (+ HeliPort) for Wi-Fi, which is proven to boot. Getting both at once (e.g. delaying Bluetooth) is an open item.

Then HX370-FINAL (the base build, no watchdog) was booted at the end and left on the Recovery screen.

## 🎉 Round 7 (2026-12-01 01:26–02:16 UTC+6): all 24 threads boot to the Recovery UI without the Wi-Fi/BT kexts

| | Variant | CPUs | itlwm + Intel BT kexts | Result (from the RAM-recovered syslog) |
|---|---|---|---|---|
| ✅ | Q7-NOWIFI | all 24 | off | `Language Chooser[388]` at 19:43:56 UTC, **~2.5 min** after the reboot |
| ⛔ | N7-ALLCPU | all 24 | on | no UI within 900 s (78 lines recovered, kernel only) |
| ⛔ | R7-8CPU | 8 | on | user space runs (apsd, lsd, mobileassetd) but `bluetoothd` never starts and no UI; still `itlwm` lines at 706 s |
| ✅ | P6 (round 6) | 1 | on | UI at ~6 min: one CPU hid the problem |

Each reset reason (Fedora kernel log): `hardware watchdog timer expired`.
→ Base config now ships itlwm / BlueToolFixup / IntelBluetoothFirmware / IntelBTPatcher **disabled** (`KEXTS_DISABLED` in tools/build.py). Installing needs internet in Recovery: plug in an Ethernet cable (RTL8125 driver works; `Link down on en0` = no cable).

## Round 8 (stick written 2026-12-01 02:18 UTC+6)

| Partition | What |
|---|---|
| HX370-FINAL | the installer config = `tools/build.py` base (all CPUs, Wi-Fi/BT off, no watchdog, `-v keepsyms=1 debug=0x100`) |
| Q8-REPEAT | Q7 again (reproducibility), watchdog 900 s |
| T8-ITLWM | all CPUs + itlwm only |
| T8-BT | all CPUs + Intel BT kexts only |

Queue: Q8-REPEAT → T8-ITLWM → T8-BT → HX370-FINAL (last, no watchdog: left on the Recovery screen).

## 🎉 P6-1CPU-WDT (2026-12-01 00:45 UTC+6): macOS Recovery UI reached, on one core

- Config: Booter DevirtualiseMmio + SetupVirtualMap, MmioWhitelist 0xFD000000 / 0xFEE00000 / 0xFEE01000, Dortania-form SSDT-CPUR, `cpus=1`.
- No screen needed: after the watchdog reset, `tools/ramscan.py` found macOS's own syslog in RAM (DRAM survives the FCH watchdog reset). `launchd` started services at 18:47:15 UTC (00:47 UTC+6, ~90 s in) and **`Language Chooser[390]`** (the Recovery language picker) was running at 18:53:30 UTC, kernel uptime ~410 s. Timeline: [P6 TIMELINE](P6-1CPU-WDT/ramscan-2026-12-01-005617/TIMELINE.txt).
- Network detection could never work: `Link down on en0`. The SER9 has no Ethernet cable (Fedora is on Wi-Fi, `enp194s0 NO-CARRIER`). Success is now detected from the recovered log (`Language Chooser[` / `Installer Progress[`).
- Also in the log: Bluetooth UART transport fails, `airportd` finds no Wi-Fi interface (expected: itlwm needs HeliPort, no AirportItlwm), everything else in Recovery runs.
- Remaining: N6 (same, all 24 threads) hung within 10 min → SMP bring-up. Rerunning N6 with the RAM scan to see where.

## Round 6 (stick written 2026-12-01 00:35 UTC+6): fix candidates + watchdog from OpenCore

| Partition | Booter | MmioWhitelist | CPUs | Why |
|---|---|---|---|---|
| N6-WL-WDT | DM + VM | FD000000, FEE00000, FEE01000 | all | target config: O's firmware fault fixed + new SSDT-CPUR |
| P6-1CPU-WDT | DM + VM | same | `cpus=1` | if N6 fails: SMP bring-up vs the rest |
| R6-WLECAM | DM + VM | + E0000000 (ECAM) | all | in case firmware runtime also touches PCI config space |
| S6-WL-NOVM | DM only | same | all | the untested Booter combination |

All carry `WdtArm.efi` (600 s).

## Unattended overnight testing (2026-12-01)

- **Watchdog survival test (00:18–00:31):** armed from Linux with `sp5100_tco` blacklisted on the kernel command line, rebooted: no reset in 12 min, and after POST the firmware had cleared DECODEEN bit 7 (`0x77`) and the watchdog reported `disabled=1`. So arming from Linux can never cover the next boot. The `/etc/modprobe.d` blacklist used first was ignored (module loaded from the initramfs); the kernel-argument blacklist was removed again afterwards.
- **`WdtArm.efi`** (efi/wdtarm, gcc + ld + objcopy): the same sp5100_tco register sequence, run by OpenCore as a driver after POST. Variant key `wdt_efi`. Its first real use is round 6, so if a round-6 boot hangs and nothing resets it, WdtArm doesn't work and the box needs a manual power-cycle.

- A hung macOS can't be power-cycled over SSH, so `tools/wdt.py` arms the AMD FCH hardware watchdog through `/dev/mem` right before the test reboot (Linux's `sp5100_tco` stops the timer on reboot, so it's unloaded first; its probe stops the timer again when Fedora comes back). Action bit 2 must be **clear** (= reset; set = power off).
- `tools/test-variant.sh` watches the LAN for the SER9's MAC: answering for >= 60 s while Fedora's SSH is closed = macOS brought up Ethernet = `logs/<LABEL>/SUCCESS`.

## Round 5: SSDT-CPUR rewritten (stick written 2026-11-30 23:58 UTC+6, testing unattended)

| Partition | Change | Why |
|---|---|---|
| M-CPUR | SSDT-CPUR in Dortania's unconditional form | no `AppleACPICPU: ProcessorId=...` line in any boot since round 2: macOS likely never saw the If(_OSI)-guarded Processor objects |
| N-CPUR-WL | M + J's MmioWhitelist | |
| O-CPUR-1CPU | M + `cpus=1` | separates "no CPUs found" from "secondary cores won't start" |
| P-CPUR-WL1 | N + `cpus=1` | |

## Round 4 result: J-WL-FW (2026-11-30 23:52 UTC+6) ⛔ same freeze, and the PCI theory was wrong

- Whitelist applied (`OCABC: MMIO devirt ... skip 1` for 0xFD000000, 0xFEE00000, 0xFEE01000); boot.efi still fine; kernel freezes in the same place; no panic in NVRAM.
- With `debug=0x8` kernel printf goes to the screen unbuffered, and the `pci (build ...)` line is followed by more output (ACMTRM, AppleCredentialManager, AppleKeyStore, LockdownMode, AppleSSE, CoreAnalyticsHub). In rounds 2-3 buffered IOLog had made it look like the last line. Not one `[PCIe:...]` step printed: PCI configuration never started.
- Not one `AppleACPICPU:` line in any photo since round 2 → round 5. K, L, I were not run (they only varied PCI/MMIO).
- Photos: [1](photos/2026-11-30-round4-J-wl-fw-stall-1.jpg), [2](photos/2026-11-30-round4-J-wl-fw-stall-2.jpg).

## Round 3 result: E/F/G/H ⛔ all stop at the same line

The `flags` value in the last line differs per variant (`0xc3080`, `0xc0080`, `0xc1080`), so `npci` and the patch were applied; neither helped. Photos in `photos/2026-11-30-round3-*`.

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

## R10-TAHOE (2026-12-01 11:56 UTC+6): Tahoe panic = our debug=0x8 + a UART that isn't there

macOS 26.x (Darwin 25.6.0, xnu-12377.161.14) got to driver matching, then panicked: `IPI timeout, unresponsive CPU bitmap: 0x10000` (CPU 4 waiting on a TLB shootdown). The NMIPI part of the NVRAM panic log (`AAPL,PanicInfo0000-0006`, decoded in `logs/R10-TAHOE/nvram-*/panic-decoded.txt`) shows CPU 16 inside `itlwm::probe → ItlIwm::iwm_match → kprintf → pal_serial_putc → serial_init+0x709`, spinning with interrupts off on a UART line-status register at physical 0xFE034014. Nothing exists there (no PCI serial device, no /proc/iomem entry, no SPCR/DBG2 table). The test variants used `debug=0x8` (DB_KPRT: kprintf to serial); Sequoia ignored it on this board, Tahoe's kernel polls that address forever. Fix: test variants use `debug=0x100` like HX370-FINAL. The RAM-scan "SUCCESS" of this run was stale text from R9 (05:48 UTC), removed.

## R10-TAHOE second run (2026-12-01 12:16 UTC+6): Tahoe works

Without `debug=0x8`: Recovery UI at 12:18 UTC+6 (Installer Progress, Language Chooser), no panic, no PanicInfo in NVRAM. itlwm 2.3.0 loads and scans on Darwin 25.6.0; ItlXhciKick v2.1 confirmed by the owner (keyboard and mouse normal). Owner chose to erase the whole NVMe for macOS (Fedora's root is XFS on LVM, which can't shrink); HX370-FINAL is the install config.

## Tahoe Recovery networking (2026-12-01 ~12:45 UTC+6): no interfaces at all

Owner's Terminal photos in HX370-FINAL Recovery: `ifconfig` shows only lo0, `ipconfig set en0 DHCP` → "interface doesn't exist". `kmutil showloaded` lists `com.zxystd.itlwm (2.3.0)` and `com.insanelymac.LucyRTL8125Ethernet (1.2.400)` loaded, plus Apple's `com.apple.driver.AppleEthernetRL (1.0.0d1)` (Tahoe's native Realtek driver, device IDs 0x8124-0x8127, linked against Skywalk). Community reports match (Lucy loads, no en0 on Tahoe; worked on Sequoia). itlwm also produces no interface: cause unknown yet. Workaround for the install: a USB Ethernet adapter on the USB-C port (Apple's built-in USB NIC drivers), Recovery got online and the install started (~1 h 38 min estimate). Fix both on the installed system.

## Installed Tahoe 26.7.3 (25G342): why neither onboard NIC works (2026-12-01 ~15:00 UTC+6)

Read over SSH from the installed system (no sudo): the RTL8125 (GPP5, ACPI-named WLAN) has LucyRTL8125 attached but `!registered` (start failed, only an IOPCIFamily handleClose line); the AX200 (GPP7, ACPI-named WWAN) has no driver attached at all. Apple's AppleEthernetRL is not attached to the card (earlier theory wrong). Both devices, and only these two, have `"Capability Offsets" = {}` and no IOInterruptSpecifiers / IOPCIExpressLinkStatus: config space read back empty when IOPCIFamily parsed it (every driverless device elsewhere has a full list). Their root ports carry `"acpi-pci-pm" = Yes`: AMD's runtime-D3 power resources, GPP5.PWSR in SSDT "WLAN" (_OFF → P_OF: EC GPO3 bit 0x20 + ALIB 0x12, when \WLD3 = 1, set by BIOS "WLAN D3Cold", default Enabled) and GPP7.P0WW in SSDT "WwanSsdt" (_OFF → WOFF: EC GPO3 bit 0x10, unconditional). GPP3 (NVMe) has the same in SSDT "NVME" but BIOS "NVME D3Cold" is Disabled. Fix under test: ACPI → Patch renames _PR0/_PR3 to XPR0/XPR3 in those two tables only (one occurrence each).

## GPU-NMX1 (2026-12-01 15:15-15:25 UTC+6): the 890M drives the M32UC through NMXGPU

NMXGPU built on the Mac from the public fork (gpu/nmxgpu.sh: tag ga403wm-890m-out53, drm-kmod 7a1918c2fe, LinuxKPI 59642e07f427, one local patch). It can't be injected by OpenCore (IOGraphicsFamily is in the System KC), so it loads from /Library/Extensions after the owner's one-time approval in Privacy & Security (SIP 0x201 approved by the owner). Boot 1: firmware ok, VBIOS from our VFCT kext ("113-STRIXEMU-001"), VRAM 512M + GTT 16 GB, then `vpe_6_1_0.bin` missing (VPE block, not in GA403WM's list) → ip_init failed cleanly, no hang. Boot 2 (vpe firmware added, manifest hash matches): SMU up, Display Core v3.2.316 on DCN 3.5, DMUB up, rings up, `fb published`: NMXAMDFB drives the M32UC (EDID over HDMI) at 3840x2160 60 Hz (594 MHz). Remaining: the firmware framebuffer `.Display_boot` stays the main display beside it → GA403WM's DeviceProperties (name/IOName `#display`) so IONDRVFramebuffer does not attach. Log: logs/GPU-NMX1/.

## 2026-12-01 15:40-15:55 UTC+6: NMXAGDC froze the machine at login; a full-SIP boot resets kext approval

- After approving NMXAccel + NMXAGDC (NMXAccel stays off without nvaccel=1), the next boot reached the login window, and the machine froze completely right after login (no ping/ARP, nothing persisted in the unified log). The boot before (NMXGPU only, #display) was used logged in for 11 minutes (System Settings, approvals), so NMXAGDC (AppleGraphicsDeviceControl service, starts by itself on IOResources) is the cause. Removed from /Library/Extensions; not used for now.
- Recovery booted the stick's HX370-FINAL (SIP fully on). That boot rebuilt the AuxKC without the unsigned kexts and reset their approval: every NMX kext needs approving again afterwards. Avoid full-SIP configs once kexts are approved; use variant K (GPU-APPROVE: SIP 0x201, no #display, firmware framebuffer kept) whenever approvals are pending, since #display + no NMXGPU = no framebuffer at all (black screen).
