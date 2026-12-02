# Installing macOS on the SER9

Done on a Beelink SER9 Pro (HX 370) with macOS 26.7.3 Tahoe on the internal NVMe, 2026-12-01. Tahoe is the target
because the Radeon 890M driver needs it ([gpu/README.md](../gpu/README.md)).

> [!NOTE]
> Until the GPU setup is done, macOS runs on the firmware framebuffer: no Metal, one display at the resolution chosen at
> boot, a slow UI. A monitor must be connected when OpenCore starts, or there is no framebuffer at all.

## 0. Where macOS goes (decide first)

| Option | Notes |
|---|---|
| A. The whole internal disk | What this machine runs. Simplest; erases any other OS. |
| B. A second NVMe (if the second M.2 slot is free) | Keeps the other OS; pick in OpenCore's menu. |
| C. A partition next to another OS | Only if that OS's filesystem can shrink (XFS can't). |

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
tools/fetch-recovery.sh tahoe   # -> build/com.apple.recovery.boot (macOS 26 Tahoe)
sudo tools/make-usb.sh /dev/sdX   # erases the stick; checks it's USB and asks you to type the path
```

The first `build.py` creates `local/smbios.json` (serial, MLB, UUID; ROM = the RTL8125's MAC). Keep it: it is the machine's Apple identity. It is git-ignored.

## 3. Boot the installer

1. **Use a USB Ethernet adapter** (USB-C or USB-A; macOS has drivers for the common ones). Recovery downloads macOS from Apple; the onboard RTL8125 and the AX200 Wi-Fi don't work under Tahoe yet (their PCI config space reads back empty), and Wi-Fi's kext breaks the all-CPU boot anyway.
2. Leave the stick in the port it was written in (XHC0, USB 3). Connect the monitor to whichever output shows the BIOS logo: macOS reuses exactly that framebuffer.
3. `F7` → the stick's **partition 1**. Its OpenCore auto-boots the installer after 5 s; the picker entry is named after the partition (`<label> (external) (dmg)`).
4. Verbose text scrolls. Expect the language picker after **~2.5 minutes**; the UI is slow (no GPU acceleration).
5. Disk Utility → View → Show All Devices → erase the target disk as **APFS, GUID Partition Map**.
6. Reinstall macOS. It reboots several times: always pick **macOS Installer** in OpenCore until it says the disk name.

## 4. After the install

1. Copy `EFI/` from the stick to the macOS disk's EFI partition (`sudo diskutil mount disk0s1` on the target, then copy), or keep booting from the stick. **Keep the stick**: it is the way back if a change to the internal EFI ever stops the boot.
2. **Display:** until the GPU setup is done, macOS stays at 1920x1080 (`UEFI → Output → Resolution`): the firmware framebuffer is drawn in software, and 3840x2160 makes the UI crawl.
3. Optional: map USB ports with USBToolBox (needs Windows or macOS) for correct port types.

## 5. The daily setup (GPU, 4K 120 Hz, HiDPI, CPU boost)

Follow [gpu/README.md](../gpu/README.md) from step 1. In short, on the Mac with Xcode Command Line Tools:

| Step | What | Where |
|---|---|---|
| 1 | Build the small kexts, put your VFCT in `hardware/acpi/`, build variant **A2**, install it on the EFI partition, set the boot-args | gpu/README "1. OpenCore: variant A2" |
| 2 | Build NMXGPU, NMXAccel/NMXAGDC, firmware, RADV, the Metal plugin (~30 min) | "2. Build" |
| 3 | Install them; **Allow** in System Settings → Privacy & Security; install the boot daemons (one automatic reboot) | "3. Install" |
| 4 | First GPU boot, checks | "4. First GPU boot" |
| 5 | 4K 120 Hz (`nmxmode=maxhz`), HiDPI "looks like 2560x1440", CPU boost (`cpu-perf`) | "5. 4K at 120 Hz, HiDPI, CPU boost" |

Then, for a machine without a keyboard at the login window:

- **Auto-login:** System Settings → Users & Groups → Automatically log in as. FileVault must be off; it can't be turned off once the GPU setup has broken the system seal, so do it first (or boot the sealed snapshot to change it).
- **Power:** the machine can't sleep (Modern Standby only); `sudo pmset -a powernap 0 sleep 0`. Display sleep works.

## 6. If it goes wrong later

| Situation | Fix |
|---|---|
| Back on the 1080p screen, or a frozen low-res one, after stuck boots, a power cut or an NVRAM reset | `sudo /Library/HX370/fix-gpu.sh`: restores the boot-args, asks for the driver approval (**Allow**), says when to restart |
| A GPU boot froze or showed no desktop | nothing: the safety net restarts it (watchdog within 5 min, or after 330 s with no desktop) and the next boot is the normal desktop; it tries the GPU again |
| The internal EFI won't boot after a change | boot the USB stick (`F7`), copy a working `EFI` back (a backup sits next to it on the EFI partition when the scripts install one) |
| Shut down, and it powers back on | known (firmware): switch off with the power button |

## Troubleshooting

Every DEBUG boot writes `opencore-*.txt` (OpenCore + Apple boot.efi log) to the root of the partition it started from; a kernel panic is saved as `panic-*.txt` at the next boot. After a failed boot, start any Linux (F7) with the stick still in and run:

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
