# Installing macOS on the SER9

> [!WARNING]
> Nobody has published a working macOS install on a Zen 5 Strix Point (Ryzen AI 300) chip yet, as far as I could find (2026-11-30). This EFI is built from the device's own ACPI tables and the standard AMD recipe, and `ocvalidate` passes, but the first boot is the real test. Expect to iterate with the troubleshooting table below.

> [!WARNING]
> The Radeon 890M has **no macOS driver** (RDNA 3.5; NootedRed covers Vega iGPUs only). macOS will run on the plain UEFI framebuffer: no Metal, no video decode, one display at the resolution chosen at boot, a slow UI. A monitor (or HDMI dummy plug) must be connected when OpenCore starts, or there is no framebuffer at all. Fine for Screen Sharing / SSH / build jobs; poor as a desktop.

## 0. Where macOS goes (decide first)

Fedora uses the whole 1 TB NVMe, with XFS on LVM. **XFS cannot be shrunk**, so there is no way to free space for macOS without reinstalling Fedora. Options:

| Option | Notes |
|---|---|
| A. A second NVMe (if your SER9 has the second M.2 slot free) | Cleanest: Fedora untouched, pick the OS in OpenCore's menu. |
| B. A USB SSD | Works; macOS boots from it through OpenCore on the stick or the SSD's own ESP. Slower. |
| C. Wipe and repartition the internal disk | Reinstall Fedora with a smaller root, give the rest to macOS. |

## 1. BIOS settings (`Del` at power-on; boot menu `F7`)

Checked against this board's own BIOS image and its current settings; evidence in [hardware/BIOS.md](../hardware/BIOS.md). Only these need attention:

| Change | Menu path | Now | Set to |
|---|---|---|---|
| **Fast Boot** (check) | Boot | can't be read from Linux; default Disabled | **Disabled** |
| UMA Frame buffer Size (optional) | Advanced → AMD CBS → NBIO Common Options → GFX Configuration | 4G | 512M (frees ~3.5 GB for macOS) |

IOMMU shows greyed out at Auto on this board and can't be changed; that's fine for macOS. Already right, leave alone: Secure Boot (off), Above 4G Decoding (on), Boot mode UEFI, XHCI Hand-off (on), SVM, AMD PBS. There is **no CSM option**: this firmware has no CSM at all. Never set iGPU Configuration to "iGPU Disabled": that removes the only display.

## 2. Build everything (on any Linux box)

```bash
tools/get-iasl.sh            # only if `iasl` isn't installed (dnf install acpica-tools)
tools/build.py               # -> build/EFI (DEBUG OpenCore, verbose boot, log file)
tools/fetch-recovery.sh      # -> build/com.apple.recovery.boot (macOS 15 Sequoia)
sudo tools/make-usb.sh /dev/sdX   # erases the stick; checks it's USB and asks you to type the path
```

The first `build.py` creates `local/smbios.json` (serial, MLB, UUID; ROM = the RTL8125's MAC). Keep it: it is the machine's Apple identity. It is git-ignored.

## 3. Boot the installer

1. **Plug in an Ethernet cable.** Recovery downloads macOS from Apple, and Wi-Fi (itlwm) is disabled because it breaks the all-CPU boot. The RTL8125 driver works; without a cable the log only says `Link down on en0`.
2. Leave the stick in the port it was written in (XHC0, USB 3). Connect the monitor to whichever output shows the BIOS logo: macOS reuses exactly that framebuffer.
3. `F7` → the stick's **partition 1** (`HX370-FINAL` on the round-8 stick). Its OpenCore auto-boots the installer after 5 s; the picker entry is named after the partition (`HX370-FINAL (external) (dmg)`). Don't pick **NO NAME**: that's Fedora's EFI partition.
4. Verbose text scrolls. Expect the language picker after **~2.5 minutes**; the UI is slow (no GPU acceleration).
5. Disk Utility → View → Show All Devices → erase the target disk as **APFS, GUID Partition Map**.
6. Reinstall macOS. It reboots several times: always pick **macOS Installer** in OpenCore until it says the disk name.

## 4. After the install

1. Copy `EFI/` from the stick to the macOS disk's EFI partition (`sudo diskutil mount disk0s1` on the target, then copy), or keep booting from the stick.
2. Install `build/HeliPort.dmg` for Wi-Fi (itlwm is a plain network driver; HeliPort is its Wi-Fi menu).
3. Sound: if there's none, set `AUDIO_LAYOUT` in `tools/build.py` to 20, 23 or 28 and rebuild.
4. When it's stable: `tools/build.py --release` (quiet boot, no log file) and copy the EFI again.
5. Optional: map USB ports with USBToolBox (needs Windows or macOS) for correct port types and sleep power.
6. **Display (owner's requirement, 2026-12-01):** the installer stays at 1920x1080 (`UEFI → Output → Resolution`). The installed macOS must run at the monitor's highest resolution and refresh rate that the 890M driver supports.
   - Without a GPU driver, macOS only gets the firmware framebuffer. That is one fixed mode at about 60 Hz, drawn in software, and 3840x2160 made the UI crawl. So keep 1920x1080 until the driver works.
   - With the 890M driver (Tahoe only, vetted first; see `logs/NOTES.md`), the driver sets the mode itself from the monitor's EDID. Read the monitor's native and maximum modes from Linux (`/sys/class/drm/card*-*/edid`, saved in `hardware/`), check them in macOS (System Settings → Displays, `system_profiler SPDisplaysDataType`), and pick the highest resolution at the highest refresh rate.

## Troubleshooting

Every DEBUG boot writes `opencore-*.txt` (OpenCore + Apple boot.efi log) to the root of the partition it started from; a kernel panic is saved as `panic-*.txt` at the next boot. After a failed boot, start Fedora (F7 → the NVMe entry) with the stick still in and run:

```bash
tools/collect-logs.sh     # copies every log off every stick partition into logs/<label>/,
                          # writes a .summary.md per boot and rebuilds logs/INDEX.md
```

Findings and decisions per round go in `logs/NOTES.md`. To test several configs in one session, add a variant to `variants.json`, then `tools/build.py --variants` and `sudo tools/make-usb.sh --variants /dev/sdX`: each variant gets its own stick partition (pick it with F7; its picker shows `UEFI Shell [config <label>]`).

| Symptom | Try |
|---|---|
| 🚫 + `support.apple.com/mac/startup`, log shows `EB.MM.AKM ... STOP 0x16` | boot.efi couldn't allocate kernel memory: `DevirtualiseMmio` (+ `SetupVirtualMap`), see `variants.json` / `logs/NOTES.md` |
| Stops at `EXITBS:START` or `Couldn't allocate runtime area` | `Booter → Quirks → SetupVirtualMap = true`; then also `DevirtualiseMmio = true` |
| Stops at `[PCI configuration begin]` | add `npci=0x3000` to boot-args; check Above 4G is on |
| Reboots instantly right after OpenCore hands over (no kernel text) | the kernel panicked before the console came up: rebuild with `-v debug=0x100 keepsyms=1` (already the default) and photograph the panic; this is where Zen 5-specific CPU patch problems would show |
| Panic mentioning `AppleACPICPU` or hangs with no CPUs | `SSDT-CPUR.aml` didn't load: check the OpenCore log for ACPI errors |
| Panic in `IOPCIFamily` / PCI hot-plug | enable the patch `CaseySJ \| IOPCIIsHotplugPort \| Fix PCI bus enumeration on AM5` in `config.plist` |
| `Waiting for root device` / `Still waiting for root device` | move the stick to another port (front USB-A, then USB-C) |
| `non-monotonic time` panic | the two "Remove non-monotonic time panic" patches are already on; photograph the panic, it means a further kernel patch is needed |
| Black screen after the verbose text ends | no framebuffer: connect the monitor before power-on, use HDMI, or set `UEFI → Output → Resolution` to `1920x1080` |
| Sound missing | `AUDIO_LAYOUT` 20 / 23 / 28 |

Change a setting by editing `make_config()` in `tools/build.py` and rebuilding, so the change is kept in git, or edit `build/EFI/OC/config.plist` directly for a quick test.
