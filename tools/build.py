#!/usr/bin/env python3
"""Build the OpenCore EFI folder for the Beelink SER9 (Ryzen AI 9 HX 370).

Steps: download the pinned inputs in deps.json (sha256-checked), compile the
SSDTs in acpi/, copy OpenCore + drivers + kexts into build/EFI, write
build/EFI/OC/config.plist from OpenCore's own Sample.plist, and run ocvalidate.

    tools/build.py            # DEBUG OpenCore, verbose boot, logs to the EFI partition
    tools/build.py --release  # RELEASE OpenCore, quiet boot, once everything works
    tools/build.py --lock     # record sha256 of any dep whose hash is empty

SMBIOS serials live in local/smbios.json (git-ignored). The first build
generates them with macserial; keep that file, or macOS sees a new Mac.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import plistlib
import shutil
import stat
import subprocess
import sys
import urllib.request
import uuid
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
CACHE = ROOT / ".cache"
DL = CACHE / "dl"
X = CACHE / "x"
BUILD = ROOT / "build"
EFI = BUILD / "EFI"
LOCAL = ROOT / "local"

# ---------------------------------------------------------------------------
# Hardware-specific settings (see hardware/INVENTORY.md for where they come from)
# ---------------------------------------------------------------------------
CORE_COUNT = 12              # physical cores (4x Zen 5 + 8x Zen 5c); NOT threads
SMBIOS_MODEL = "MacPro7,1"   # no supported iGPU -> MacPro7,1 (supported through macOS 26)
AUDIO_PATH = "PciRoot(0x0)/Pci(0x8,0x1)/Pci(0x0,0x6)"  # c4:00.6 AMD HDA 1022:15e3 (\_SB.PCI0.GPPA.AZAL)
AUDIO_LAYOUT = 21            # CX20632 layouts in AppleALC: 20, 21, 23, 28 -- try in that order if no sound

SSDTS = ["SSDT-EC-USBX", "SSDT-CPUR"]

# (bundle name, dep key, MinKernel, MaxKernel, comment) -- order matters: Lilu first, plugins after.
KEXTS = [
    ("Lilu", "Lilu", "", "", "Patch engine for the other kexts"),
    ("VirtualSMC", "VirtualSMC", "", "", "SMC emulation"),
    ("AppleALC", "AppleALC", "", "", "Audio: Conexant CX20632 on AMD HDA 0x15E3"),
    # macOS 26 removed AppleHDA, so AppleALC's layout has no driver to feed. SimpleHDA (laobamac) links Apple's own
    # AppleHDA 600.2 (macOS 15.8 KDK, every file hash in its Resources/AppleHDA.json) at boot; nothing on the system
    # volume changes. Reviewed 2026-12-01: ~1,600 lines, hooks OSKext resource requests for com.apple.driver.AppleHDA
    # only; no network, file writes or process launches; reads one NVRAM value (language). v1.0.1 = the version
    # GA403WM runs on Tahoe (same zip hash in their docs/AUDIO-TAHOE.md). Needs DisableLinkeditJettison (on).
    ("SimpleHDA", "SimpleHDA", "25.0.0", "", "Audio on macOS 26: brings back AppleHDA for AppleALC"),
    ("RestrictEvents", "RestrictEvents", "", "", "Hides MacPro7,1 memory/PCI warnings"),
    ("NVMeFix", "NVMeFix", "", "", "NVMe power management"),
    # AppleMCEReporter (System KC, so Kernel->Block can't remove it) panics on AMD with
    # MacPro7,1; this plist-only kext out-matches it for the MacPro7,1/iMacPro1,1 board IDs.
    ("AppleMCEReporterDisabler", "AppleMCEReporterDisabler", "19.0.0", "", "Stops AppleMCEReporter panics on AMD"),
    ("LucyRTL8125Ethernet", "LucyRTL8125Ethernet", "", "", "Realtek RTL8125 2.5GbE"),
    # Strix Point xHCI has one MSI vector; Apple's driver puts keyboard/mouse/storage transfer
    # events on interrupter 1, which never raises it, so they wait for the 2.048 s MFINDEX wrap
    # (key releases ~2 s late = auto-repeat bursts, jumpy pointer, slow installer). This kext
    # signals Apple's own interrupt event source every 1 ms (public IOKit API, nothing patched).
    # thanhnndev/ga403wm-hackintosh v2.1 (their Tahoe build; v1 confirmed the fix here on Sequoia),
    # docs/USB-XHCI-LAG.md; same controllers 1022:151e/f/a/b. Reviewed: source at tag v2.1 (0aa4844),
    # binary strings/imports match it; no register writes; NVRAM itlz0 statistics only.
    ("ItlXhciKick", "ItlXhciKick", "21.0.0", "", "Strix Point xHCI ring-1 events: USB input 2 s late without it"),
    ("itlwm", "itlwm", "", "", "Intel AX200 Wi-Fi (use with the HeliPort app)"),
    ("BlueToolFixup", "BrcmPatchRAM", "21.0.0", "", "Bluetooth stack fix, macOS 12+"),
    ("IntelBluetoothFirmware", "IntelBluetooth", "", "", "Intel AX200 Bluetooth firmware"),
    ("IntelBTPatcher", "IntelBluetooth", "", "", "Intel Bluetooth fixes"),
]

# Shipped in Kexts/ but disabled by default: with all CPUs, macOS Recovery never reached its UI
# while itlwm and the Bluetooth kexts were loaded together (rounds 6-7: N6, N7, R7), and did in
# ~2.5 min without them (Q7). Round 8 bisected it: itlwm alone (T8-ITLWM) reached the UI and
# scanned; Bluetooth alone too, but bluetoothd crash-loops (UART transport never appears).
# Owner, 2026-12-01: Wi-Fi on, Bluetooth off until both are fixed. Variants re-enable with
# "enable_kexts" and drop with "drop_kexts".
# itlwm stays off: the AX200's Wi-Fi function is dead under macOS 26 (TRIED #87-88) and loading its firmware together with
# Bluetooth's hung the all-CPU boot (logs/NOTES.md round 7). Bluetooth alone (USB 8087:0029) is on since TRIED #89.
KEXTS_DISABLED = {"itlwm"}

OC_DRIVERS = ["OpenRuntime.efi", "ResetNvramEntry.efi"]  # plus HfsPlus.efi from OcBinaryData
# Picker theme (efi/theme/make_theme.py, drawn from code); its font comes from OcBinaryData (deps.json Font_*)
# OFF: with OpenCanopy and this theme the SER9 hung right after "Ready for takeoff" (no picker drawn, no timeout,
# 8 boots, TRIED #101). Test only from a USB stick (internal EFI untouched): tools/build.py --theme
PICKER_THEME = "--theme" in sys.argv
PICKER_VARIANT = "HX370\\Dark"
PICKER_BG = b"\x11\x0c\x0c\x00"   # NVRAM DefaultBackgroundColor: blue, green, red, 0 = #0c0c11, the theme's background
OC_TOOLS = ["OpenShell.efi"]


def log(msg: str) -> None:
    print(f"==> {msg}", flush=True)


def die(msg: str) -> None:
    print(f"error: {msg}", file=sys.stderr)
    sys.exit(1)


def sha256(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


# ---------------------------------------------------------------------------
# Downloads
# ---------------------------------------------------------------------------
def fetch(deps: dict, lock: bool) -> dict[str, Path]:
    DL.mkdir(parents=True, exist_ok=True)
    paths: dict[str, Path] = {}
    changed = False
    for key, d in deps["files"].items():
        dest = DL / Path(d["url"]).name
        if not dest.exists():
            log(f"download {key}")
            tmp = dest.with_suffix(dest.suffix + ".part")
            req = urllib.request.Request(d["url"], headers={"User-Agent": "hx370-efi-build"})
            with urllib.request.urlopen(req, timeout=120) as r, tmp.open("wb") as f:
                shutil.copyfileobj(r, f)
            tmp.rename(dest)
        got = sha256(dest)
        if not d["sha256"]:
            if not lock:
                die(f"{key}: no sha256 in deps.json (got {got}); run with --lock to record it")
            d["sha256"] = got
            changed = True
        elif got != d["sha256"]:
            dest.unlink()
            die(f"{key}: sha256 mismatch (expected {d['sha256']}, got {got}); file deleted")
        paths[key] = dest
    if changed:
        (ROOT / "deps.json").write_text(json.dumps(deps, indent=2) + "\n")
        log("deps.json: recorded new sha256 values")
    return paths


def extract(key: str, zpath: Path) -> Path:
    out = X / key
    stamp = out / ".sha256"
    want = sha256(zpath)
    if stamp.exists() and stamp.read_text() == want:
        return out
    shutil.rmtree(out, ignore_errors=True)
    out.mkdir(parents=True)
    with zipfile.ZipFile(zpath) as z:
        for info in z.infolist():
            target = (out / info.filename).resolve()
            if not str(target).startswith(str(out.resolve()) + os.sep) and target != out.resolve():
                die(f"{zpath.name}: unsafe path {info.filename}")
        z.extractall(out)
        # Keep exec bits (macserial, ocvalidate) -- zipfile drops them.
        for info in z.infolist():
            mode = (info.external_attr >> 16) & 0o777
            if mode & 0o111:
                p = out / info.filename
                p.chmod(p.stat().st_mode | stat.S_IXUSR)
    stamp.write_text(want)
    return out


def find_kext(tree: Path, name: str) -> Path:
    hits = [p for p in tree.rglob(f"{name}.kext") if p.is_dir()
            and ".kext/" not in str(p.relative_to(tree)) and "__MACOSX" not in p.parts]
    if not hits:
        die(f"{name}.kext not found in {tree}")
    return min(hits, key=lambda p: len(p.parts))


# ---------------------------------------------------------------------------
# ACPI
# ---------------------------------------------------------------------------
def find_iasl() -> str:
    for cand in (os.environ.get("IASL"), shutil.which("iasl"), str(CACHE / "iasl" / "iasl")):
        if cand and Path(cand).is_file():
            return cand
    die("iasl not found: install acpica-tools, set IASL=/path/to/iasl, or run tools/get-iasl.sh")
    return ""


def compile_ssdts(out_dir: Path) -> None:
    iasl = find_iasl()
    for name in SSDTS:
        src = ROOT / "acpi" / f"{name}.dsl"
        # -vw 3168: the legacy Processor() keyword is intentional (macOS needs it).
        r = subprocess.run([iasl, "-vw", "3168", "-p", str(out_dir / name), str(src)],
                           capture_output=True, text=True)
        if r.returncode != 0 or not (out_dir / f"{name}.aml").exists():
            die(f"iasl failed on {src.name}:\n{r.stdout}\n{r.stderr}")
    log(f"compiled {', '.join(SSDTS)}")


# ---------------------------------------------------------------------------
# SMBIOS
# ---------------------------------------------------------------------------
def load_smbios(oc_tree: Path) -> dict:
    path = LOCAL / "smbios.json"
    if path.exists():
        return json.loads(path.read_text())
    macserial = oc_tree / "Utilities" / "macserial" / "macserial.linux"
    r = subprocess.run([str(macserial), "-m", SMBIOS_MODEL, "-g", "-n", "1"],
                       capture_output=True, text=True, check=True)
    serial, mlb = [s.strip() for s in r.stdout.strip().splitlines()[-1].split("|")]
    mac_file = LOCAL / "en0-mac.txt"  # MAC of the RTL8125, written by tools/dump-hw.sh
    rom = mac_file.read_text().strip().replace(":", "").upper() if mac_file.exists() else os.urandom(6).hex().upper()
    data = {
        "SystemProductName": SMBIOS_MODEL,
        "SystemSerialNumber": serial,
        "MLB": mlb,
        "SystemUUID": str(uuid.uuid4()).upper(),
        "ROM": rom,
    }
    LOCAL.mkdir(exist_ok=True)
    path.write_text(json.dumps(data, indent=2) + "\n")
    path.chmod(0o600)
    log(f"generated new SMBIOS in {path.relative_to(ROOT)} (keep this file; it is your Mac's identity)")
    return data


# ---------------------------------------------------------------------------
# config.plist
# ---------------------------------------------------------------------------
def amd_patches(patches_plist: Path) -> list[dict]:
    patches = plistlib.loads(patches_plist.read_bytes())["Kernel"]["Patch"]
    core = bytes([CORE_COUNT])
    n = 0
    for p in patches:
        if "Force cpuid_cores_per_package" in p["Comment"]:
            r = bytearray(p["Replace"])
            if r[1] != 0:
                die("unexpected core-count Replace layout in AMD_Vanilla patches")
            r[1] = core[0]
            p["Replace"] = bytes(r)
            n += 1
    if n != 4:
        die(f"expected 4 core-count patches in AMD_Vanilla, found {n}")
    return patches


def kext_entry(efi_kexts: Path, name: str, mink: str, maxk: str, comment: str) -> dict:
    bundle = efi_kexts / f"{name}.kext"
    info = plistlib.loads((bundle / "Contents" / "Info.plist").read_bytes())
    exe = info.get("CFBundleExecutable")
    return {
        "Arch": "x86_64",
        "BundlePath": f"{name}.kext",
        "Comment": comment,
        "Enabled": True,
        "ExecutablePath": f"Contents/MacOS/{exe}" if exe else "",
        "MaxKernel": maxk,
        "MinKernel": mink,
        "PlistPath": "Contents/Info.plist",
    }


def make_config(sample: Path, patches_plist: Path, smbios: dict, release: bool) -> dict:
    c = plistlib.loads(sample.read_bytes())

    # --- ACPI -------------------------------------------------------------
    c["ACPI"]["Add"] = [
        {"Comment": f"{n}.aml", "Enabled": True, "Path": f"{n}.aml"} for n in SSDTS
    ]
    c["ACPI"]["Delete"] = []
    # The onboard NICs' root ports carry AMD's runtime-D3 power resources: GPP5 (Realtek RTL8125,
    # ACPI-named "WLAN") in SSDT "WLAN", GPP7 (Intel AX200, "WWAN") in SSDT "WwanSsdt". Their _OFF
    # cuts slot power through EC GPIOs (GPP7 unconditionally, GPP5 when \WLD3 = 1). Tahoe's
    # IOPCIFamily uses _PR0/_PR3 ("acpi-pci-pm"), and both cards came up with unreadable config
    # space (empty "Capability Offsets", no MSI): LucyRTL8125 failed to start, itlwm didn't probe.
    # Renaming _PR0/_PR3 in just these two tables keeps both slots powered, as Linux does.
    def acpi_rename(table_id: bytes, length: int, old: bytes, new: bytes, comment: str, count: int = 1) -> dict:
        # count 0 = every occurrence in the table
        return {"Comment": comment, "Enabled": True, "Count": count, "Find": old, "Replace": new,
                "Limit": 0, "Mask": b"", "ReplaceMask": b"", "Skip": 0, "OemTableId": table_id.ljust(8, b"\0"),
                "TableLength": length, "TableSignature": b"SSDT", "Base": "", "BaseSkip": 0}
    c["ACPI"]["Patch"] = [
        acpi_rename(b"WLAN", 3013, b"_PR0", b"XPR0", "GPP5 (RTL8125): no runtime D3 power resource, _PR0 to XPR0"),
        acpi_rename(b"WLAN", 3013, b"_PR3", b"XPR3", "GPP5 (RTL8125): no runtime D3 power resource, _PR3 to XPR3"),
        acpi_rename(b"WwanSsdt", 3321, b"_PR0", b"XPR0", "GPP7 (AX200): no runtime D3 power resource, _PR0 to XPR0"),
        acpi_rename(b"WwanSsdt", 3321, b"_PR3", b"XPR3", "GPP7 (AX200): no runtime D3 power resource, _PR3 to XPR3"),
    ]
    for k in c["ACPI"]["Quirks"]:
        if isinstance(c["ACPI"]["Quirks"][k], bool):
            c["ACPI"]["Quirks"][k] = False

    # --- Booter: modern AMI firmware with a Memory Attributes Table ---------
    # Proven on the SER9 (logs/NOTES.md): DevirtualiseMmio frees boot.efi from ~800 MB of firmware
    # MMIO (without it: EB.MM.AKM, STOP 0x16), but these three regions must stay runtime-mapped or
    # the firmware's own NVRAM runtime code page-faults on 0xFED802B0 (round 5, variant O).
    c["Booter"]["MmioWhitelist"] = [
        {"Address": 0xFD000000, "Comment": "FCH: IOAPIC, HPET, ACPI MMIO 0xFED80000 (firmware runtime)", "Enabled": True},
        {"Address": 0xFEE00000, "Comment": "Local APIC", "Enabled": True},
        {"Address": 0xFEE01000, "Comment": "up to 4 GB, incl. SPI flash (AMI NVRAM runtime)", "Enabled": True},
    ]
    c["Booter"]["Patch"] = []
    q = c["Booter"]["Quirks"]
    for k, v in q.items():
        if isinstance(v, bool):
            q[k] = False
    q.update({
        "AvoidRuntimeDefrag": True,
        "EnableSafeModeSlide": True,
        "ProvideCustomSlide": True,
        "RebuildAppleMemoryMap": True,
        "SyncRuntimePermissions": True,
        # Both needed on the SER9 (round 2: without them boot.efi can't allocate the kernel).
        "SetupVirtualMap": True,
        "DevirtualiseMmio": True,
        "ResizeAppleGpuBars": -1,
        "ProvideMaxSlide": 0,
    })

    # --- DeviceProperties ---------------------------------------------------
    c["DeviceProperties"]["Add"] = {
        AUDIO_PATH: {"layout-id": AUDIO_LAYOUT.to_bytes(4, "little")},
    }
    c["DeviceProperties"]["Delete"] = {}

    # --- Kernel -------------------------------------------------------------
    k = c["Kernel"]
    k["Add"] = [kext_entry(EFI / "OC" / "Kexts", *row[:1], *row[2:]) for row in KEXTS]
    for entry in k["Add"]:
        if entry["BundlePath"][:-len(".kext")] in KEXTS_DISABLED:
            entry["Enabled"] = False
            entry["Comment"] += " [disabled: breaks the all-CPU boot, see logs/NOTES.md]"
    k["Block"] = []   # AppleMCEReporter is handled by AppleMCEReporterDisabler.kext
    k["Force"] = []
    k["Patch"] = amd_patches(patches_plist)
    k["Emulate"]["DummyPowerManagement"] = True
    k["Emulate"]["Cpuid1Data"] = b""
    k["Emulate"]["Cpuid1Mask"] = b""
    kq = k["Quirks"]
    for key, v in kq.items():
        if isinstance(v, bool):
            kq[key] = False
    kq.update({
        "ProvideCurrentCpuInfo": True,   # required for AMD (TSC/FSB values for the kernel)
        "PanicNoKextDump": True,
        "PowerTimeoutKernelPanic": True,
        "DisableLinkeditJettison": True,  # Lilu on macOS 11+
    })
    k["Scheme"].update({"FuzzyMatch": True, "KernelArch": "x86_64", "KernelCache": "Auto"})

    # --- Misc ---------------------------------------------------------------
    m = c["Misc"]
    m["BlessOverride"] = []
    m["Entries"] = []
    m["Boot"].update({
        # True since macOS is installed: Recovery and the tools stay hidden until Space is pressed in the picker.
        # (During an install the installer counts as auxiliary: set False to see it.)
        "HideAuxiliary": True,
        # --theme: OpenCanopy with our own theme (attributes 16 = mouse pointer; no volume icons, which would replace
        # the themed one; no prerendered labels). Default: the text picker.
        "PickerMode": "External" if PICKER_THEME else "Builtin",
        "PickerVariant": PICKER_VARIANT if PICKER_THEME else "Auto",
        "PickerAttributes": 16 if PICKER_THEME else 17,
        "PollAppleHotKeys": True,
        "ShowPicker": True,
        "Timeout": 5,     # auto-boots the default (first) entry: unattended tests via BootNext
    })
    m["Debug"].update({
        "AppleDebug": not release,      # boot.efi's own log goes into the OpenCore log file
        "ApplePanic": True,             # a kernel panic is saved as panic-*.txt on the EFI partition at next boot
        "DisableWatchDog": True,
        "Target": 3 if release else 67,   # 67 = console + file log (opencore-*.txt) on the EFI partition
        # 0x80000042 = ERROR | WARN | INFO: INFO carries the memory map, MMIO devirtualisation
        # and slide details needed to debug boot.efi failures. Release keeps errors/warnings only.
        "DisplayLevel": 0x80000002 if release else 0x80000042,
        # DEBUG builds only: dump ACPI, SMBIOS, audio and CPU info into SysReport/ on the EFI partition.
        "SysReport": not release,
    })
    m["Security"].update({
        "AllowSetDefault": True,
        "BlacklistAppleUpdate": True,
        "ExposeSensitiveData": 6,
        "ScanPolicy": 0,
        # Apple Secure Boot off while bringing up an unsupported CPU; revisit later.
        "SecureBootModel": "Disabled",
        "Vault": "Optional",
    })
    m["Tools"] = [{
        "Arguments": "", "Auxiliary": True, "Comment": "UEFI shell", "Enabled": True,
        "Flavour": "OpenShell:UEFIShell:Shell", "FullNvramAccess": False,
        "Name": "UEFI Shell", "Path": "OpenShell.efi", "RealPath": False,
        "TextMode": False,
    }]

    # --- NVRAM --------------------------------------------------------------
    apple = "7C436110-AB2A-4BBB-A880-FE41995C9F82"
    boot_args = "keepsyms=1 debug=0x100" + ("" if release else " -v")
    c["NVRAM"]["Add"] = {
        "4D1EDE05-38C7-4A6A-9CC6-4BCCA8B38C14": {"DefaultBackgroundColor": PICKER_BG},
        apple: {
            "boot-args": boot_args,
            "csr-active-config": b"\x00\x00\x00\x00",
            "prev-lang:kbd": "en-US:0",
            "run-efi-updater": "No",
            # Intel Bluetooth on macOS 12+ (OpenIntelWireless/Dortania): without these bluetoothd treats the AX200 as a
            # failed external dongle and aborts every 20 s (TRIED #89)
            "bluetoothExternalDongleFailed": b"\x00",
            "bluetoothInternalControllerInfo": b"\x00" * 14,
        },
    }
    c["NVRAM"]["Delete"] = {
        "4D1EDE05-38C7-4A6A-9CC6-4BCCA8B38C14": ["DefaultBackgroundColor"],
        apple: ["boot-args", "csr-active-config", "prev-lang:kbd", "run-efi-updater",
                "bluetoothExternalDongleFailed", "bluetoothInternalControllerInfo"],
    }
    c["NVRAM"]["WriteFlash"] = True
    c["NVRAM"]["LegacySchema"] = c["NVRAM"].get("LegacySchema", {})

    # --- PlatformInfo -------------------------------------------------------
    p = c["PlatformInfo"]
    p["Automatic"] = True
    p["CustomMemory"] = False
    p["UpdateDataHub"] = True
    p["UpdateNVRAM"] = True
    p["UpdateSMBIOS"] = True
    p["UpdateSMBIOSMode"] = "Create"
    p["UseRawUuidEncoding"] = False
    p["Generic"].update({
        "SystemProductName": smbios["SystemProductName"],
        "SystemSerialNumber": smbios["SystemSerialNumber"],
        "MLB": smbios["MLB"],
        "SystemUUID": smbios["SystemUUID"],
        "ROM": bytes.fromhex(smbios["ROM"]),
        "SpoofVendor": True,
        "AdviseFeatures": False,
        "MaxBIOSVersion": False,
        "ProcessorType": 0,
        "SystemMemoryStatus": "Auto",
    })

    # --- UEFI ---------------------------------------------------------------
    u = c["UEFI"]
    u["ConnectDrivers"] = True
    u["Drivers"] = [
        {"Arguments": "", "Comment": d, "Enabled": True, "HideVerbose": False, "LoadEarly": False, "Path": d}
        for d in ["HfsPlus.efi", "OpenRuntime.efi", "ResetNvramEntry.efi"] + (["OpenCanopy.efi"] if PICKER_THEME else [])
    ]
    u["Output"].update({
        "ProvideConsoleGop": True,
        # macOS keeps this framebuffer mode (no GPU driver) and the CPU draws every pixel in software:
        # 1920x1080 is 4x less work than the monitor's 3840x2160 (GOP mode 9 on the SER9).
        "Resolution": "1920x1080",
        "TextRenderer": "BuiltinGraphics",
    })
    uq = u["Quirks"]
    uq.update({
        "ReleaseUsbOwnership": True,
        "RequestBootVarRouting": True,
        "EnableVectorAcceleration": True,
        "ResizeGpuBars": -1,
        "UnblockFsConnect": False,
    })
    u["ReservedMemory"] = []
    return c


# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------
def apply_overrides(cfg: dict, sets: dict) -> None:
    """Set dotted config paths, e.g. {"Booter.Quirks.DevirtualiseMmio": true}.

    In a list, "@text" picks the one entry whose Comment contains text, e.g.
    "Kernel.Patch.@IOPCIIsHotplugPort.Enabled" (robust against index shifts).
    Only existing keys with the same value type can be set, so a typo in
    variants.json fails the build instead of silently changing nothing.
    """
    for path, value in sets.items():
        node = cfg
        parts = path.split(".")
        for p in parts[:-1]:
            if isinstance(node, list) and p.startswith("@"):
                hits = [e for e in node if p[1:] in e.get("Comment", "")]
                if len(hits) != 1:
                    die(f"override {path}: {p!r} matches {len(hits)} entries, need exactly 1")
                node = hits[0]
                continue
            node = node[int(p)] if isinstance(node, list) else node.get(p)
            if node is None:
                die(f"override {path}: no such key {p!r}")
        last = parts[-1]
        if last not in node:
            die(f"override {path}: no such key {last!r}")
        if type(node[last]) is not type(value):
            die(f"override {path}: expected {type(node[last]).__name__}, got {type(value).__name__}")
        node[last] = value


def build_efi(efi: Path, oc: Path, files: dict, trees: dict, release: bool,
              variant: dict | None = None) -> None:
    log(f"assemble {efi.relative_to(ROOT)} ({'RELEASE' if release else 'DEBUG'}"
        f"{', variant ' + variant['label'] if variant else ''})")
    # Only replace the EFI: build/ also holds the recovery image from tools/fetch-recovery.sh.
    shutil.rmtree(efi, ignore_errors=True)
    shutil.copytree(oc / "X64" / "EFI" / "BOOT", efi / "BOOT")
    ocdir = efi / "OC"
    ocdir.mkdir(parents=True)
    # Patched OpenCore (opencore/build.sh): fixes the Zen 5 APIC timer / bus frequency that made
    # every macOS timer fire ~10x early. Falls back to upstream with a loud warning.
    custom = CACHE / "opencore-custom" / ("RELEASE" if release else "DEBUG") / "OpenCore.efi"
    if custom.exists():
        shutil.copy2(custom, ocdir / "OpenCore.efi")
        log(f"using patched OpenCore.efi ({custom.relative_to(ROOT)})")
    else:
        shutil.copy2(oc / "X64" / "EFI" / "OC" / "OpenCore.efi", ocdir)
        print("WARNING: upstream OpenCore.efi (run opencore/build.sh): macOS timers fire ~10x early on Zen 5",
              file=sys.stderr)
    for sub in ("ACPI", "Drivers", "Kexts", "Tools", "Resources"):
        (ocdir / sub).mkdir()
    for d in OC_DRIVERS:
        shutil.copy2(oc / "X64" / "EFI" / "OC" / "Drivers" / d, ocdir / "Drivers")
    shutil.copy2(files["HfsPlus.efi"], ocdir / "Drivers" / "HfsPlus.efi")
    for t in OC_TOOLS:
        shutil.copy2(oc / "X64" / "EFI" / "OC" / "Tools" / t, ocdir / "Tools")
    # picker theme: the font from OcBinaryData, the images drawn by efi/theme/make_theme.py (with the owner's logo on
    # the macOS tile when local/theme-logo.png exists; git-ignored)
    if PICKER_THEME:
        shutil.copy2(oc / "X64" / "EFI" / "OC" / "Drivers" / "OpenCanopy.efi", ocdir / "Drivers")
    (ocdir / "Resources" / "Font").mkdir(parents=True)
    for f in ("Font_1x.bin", "Font_1x.png", "Font_2x.bin", "Font_2x.png"):
        shutil.copy2(files[f], ocdir / "Resources" / "Font" / f)
    theme = ocdir / "Resources" / "Image" / Path(*PICKER_VARIANT.split("\\"))
    logo = ROOT / "local" / "theme-logo.png"
    subprocess.run([sys.executable, str(ROOT / "efi" / "theme" / "make_theme.py"), str(theme)]
                   + (["--logo", str(logo)] if logo.exists() else []), check=True)

    for name, key, *_ in KEXTS:
        shutil.copytree(find_kext(trees[key], name), ocdir / "Kexts" / f"{name}.kext", symlinks=True)

    compile_ssdts(ocdir / "ACPI")

    smbios = load_smbios(oc)
    cfg = make_config(oc / "Docs" / "Sample.plist", files["AMD_Vanilla-patches.plist"], smbios, release)
    if variant:
        apply_overrides(cfg, variant.get("set", {}))
        for name in variant.get("enable_kexts", []):
            hits = [k for k in cfg["Kernel"]["Add"] if k["BundlePath"] == f"{name}.kext"]
            if not hits:
                die(f"variant {variant['label']}: enable_kexts: no kext {name}")
            for k in hits:
                k["Enabled"] = True
        for name in variant.get("drop_kexts", []):
            # disable a kext for this variant (bisecting which kext hangs the boot)
            hits = [k for k in cfg["Kernel"]["Add"] if k["BundlePath"] == f"{name}.kext"]
            if not hits:
                die(f"variant {variant['label']}: drop_kexts: no kext {name}")
            for k in hits:
                k["Enabled"] = False
        nv = cfg["NVRAM"]["Add"]["7C436110-AB2A-4BBB-A880-FE41995C9F82"]
        if variant.get("boot_args"):            # replaces the whole string (a repeated key is ambiguous)
            nv["boot-args"] = variant["boot_args"]
        if variant.get("boot_args_append"):
            nv["boot-args"] = f"{nv['boot-args']} {variant['boot_args_append']}"
        if variant.get("boot_args_from_nvram"):
            # OpenCore neither writes nor deletes boot-args: macOS owns them (`nvram boot-args=...`), so a one-shot test
            # flag can be set from macOS and cleared again by a boot-time daemon (gpu/boot-helpers.sh gpu-oneshot)
            nv.pop("boot-args", None)
            dl = cfg["NVRAM"]["Delete"].get("7C436110-AB2A-4BBB-A880-FE41995C9F82", [])
            cfg["NVRAM"]["Delete"]["7C436110-AB2A-4BBB-A880-FE41995C9F82"] = [k for k in dl if k != "boot-args"]
        if variant.get("csr_active_config"):
            # SIP bits as a hex string ("0x201" = untrusted + unapproved kexts), stored little-endian
            nv["csr-active-config"] = int(variant["csr_active_config"], 16).to_bytes(4, "little")
        for path, props in variant.get("device_properties", {}).items():
            # {"PciRoot(...)": {"key": "string" | {"hex": "0011..."}}}: strings stay strings, {"hex"} becomes data
            dev = cfg["DeviceProperties"]["Add"].setdefault(path, {})
            for k, v in props.items():
                dev[k] = bytes.fromhex(v["hex"]) if isinstance(v, dict) else v
        for addr in variant.get("mmio_whitelist", []):
            # keep this firmware MMIO region runtime-mapped when DevirtualiseMmio is on
            # (address = the region start printed as "OCABC: MMIO devirt 0x..." in the log)
            if int(addr, 16) not in {w["Address"] for w in cfg["Booter"]["MmioWhitelist"]}:
                cfg["Booter"]["MmioWhitelist"].append(
                    {"Address": int(addr, 16), "Comment": f"keep {addr} mapped", "Enabled": True})
        if variant.get("wdt_efi"):
            # Unattended tests only: arm the AMD FCH hardware watchdog from OpenCore (efi/wdtarm),
            # so a macOS that hangs is reset after N seconds and BootNext hands back to Fedora.
            secs = int(variant["wdt_efi"])
            subprocess.run([str(ROOT / "efi" / "wdtarm" / "build.sh"), str(secs)], check=True,
                           stdout=subprocess.DEVNULL)
            shutil.copy2(ROOT / "efi" / "wdtarm" / "WdtArm.efi", ocdir / "Drivers" / "WdtArm.efi")
            cfg["UEFI"]["Drivers"].insert(0, {
                "Arguments": "", "Comment": f"TEST ONLY: chipset watchdog resets after {secs} s",
                "Enabled": True, "HideVerbose": False, "LoadEarly": False, "Path": "WdtArm.efi"})
        if variant.get("vfct_kext"):
            # The 890M's VBIOS for NMXGPU: Tahoe no longer publishes the ACPI tables in the registry, and amdgpu
            # finds its VBIOS in the VFCT table. A code-free kext publishes "ACPI Tables" = {VFCT} on IOResources,
            # where NMXGPU's nmx_xnu_acpi_table() looks (same shape as GA403WM's StrixVFCT). The table is this
            # machine's own dump (hardware/acpi/VFCT, AMD firmware: git-ignored, never published).
            raw = (ROOT / "hardware" / "acpi" / "VFCT").read_bytes()
            if raw[:4] != b"VFCT" or int.from_bytes(raw[4:8], "little") != len(raw) or sum(raw) & 0xFF:
                die("hardware/acpi/VFCT is not a whole VFCT table with a valid checksum")
            kb = ocdir / "Kexts" / "HX370VFCT.kext" / "Contents"
            kb.mkdir(parents=True)
            with (kb / "Info.plist").open("wb") as f:
                plistlib.dump({
                    "CFBundleDevelopmentRegion": "English", "CFBundleIdentifier": "local.hx370.VFCT",
                    "CFBundleInfoDictionaryVersion": "6.0", "CFBundleName": "HX370VFCT", "CFBundlePackageType": "KEXT",
                    "CFBundleShortVersionString": "1.0", "CFBundleVersion": "1.0", "OSBundleRequired": "Root",
                    "IOKitPersonalities": {"HX370VFCT": {
                        "CFBundleIdentifier": "local.hx370.VFCT", "IOClass": "IOService",
                        "IOProviderClass": "IOResources", "IOMatchCategory": "HX370VFCT",
                        "ACPI Tables": {"VFCT": raw}}},
                }, f)
            cfg["Kernel"]["Add"].append(kext_entry(ocdir / "Kexts", "HX370VFCT", "25.0.0", "",
                                                   "890M VBIOS (this machine's VFCT) for NMXGPU"))
        for lk in variant.get("local_kexts", []):
            # A kext built outside deps.json (NMXGPU from the fork's source on the Mac), copied into .cache/.
            src = ROOT / lk["path"]
            if not (src / "Contents" / "Info.plist").exists():
                die(f"variant {variant['label']}: local kext {src} is missing (build it first)")
            shutil.copytree(src, ocdir / "Kexts" / src.name, symlinks=True)
            cfg["Kernel"]["Add"].append(kext_entry(ocdir / "Kexts", src.name[:-len(".kext")],
                                                   lk.get("min", ""), lk.get("max", ""), lk["comment"]))
        # Make the running variant visible in the OpenCore picker.
        cfg["Misc"]["Tools"][0]["Name"] = f"UEFI Shell [config {variant['label']}]"
    with (ocdir / "config.plist").open("wb") as f:
        plistlib.dump(cfg, f, sort_keys=True)
    if variant:
        (efi.parent / "VARIANT.txt").write_text(
            f"{variant['label']}: {variant['desc']}\n"
            + json.dumps({k: variant[k] for k in ("set", "boot_args", "boot_args_append", "mmio_whitelist", "wdt_efi", "drop_kexts", "enable_kexts", "vfct_kext", "local_kexts", "csr_active_config", "device_properties", "boot_args_from_nvram")
                          if k in variant}, indent=2) + "\n")

    ocvalidate = oc / "Utilities" / "ocvalidate" / "ocvalidate.linux"
    r = subprocess.run([str(ocvalidate), str(ocdir / "config.plist")], capture_output=True, text=True)
    print(r.stdout.strip().splitlines()[-1] if r.stdout.strip() else "")
    if r.returncode != 0:
        print(r.stdout)
        die("ocvalidate reported problems (see above)")


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--release", action="store_true", help="RELEASE OpenCore, no verbose boot or file log")
    ap.add_argument("--lock", action="store_true", help="record sha256 for deps that have none")
    ap.add_argument("--theme", action="store_true", help="OpenCanopy picker with efi/theme (USB tests only, TRIED #101)")
    ap.add_argument("--variants", action="store_true",
                    help="also build every variant in variants.json into build/variants/<KEY>/EFI")
    args = ap.parse_args()

    deps = json.loads((ROOT / "deps.json").read_text())
    files = fetch(deps, args.lock)

    oc_key = "OpenCore-RELEASE" if args.release else "OpenCore-DEBUG"
    oc = extract(oc_key, files[oc_key])
    trees = {key: extract(key, files[key]) for key in {row[1] for row in KEXTS}}

    build_efi(EFI, oc, files, trees, args.release)
    if args.variants:
        variants = json.loads((ROOT / "variants.json").read_text())["variants"]
        shutil.rmtree(BUILD / "variants", ignore_errors=True)
        for key, v in variants.items():
            if len(v["label"]) > 11 or not v["label"].isascii():
                die(f"variant {key}: label {v['label']!r} must be <= 11 ASCII chars (FAT volume label)")
            build_efi(BUILD / "variants" / key / "EFI", oc, files, trees, args.release, v)

    shutil.copy2(files["HeliPort.dmg"], BUILD / "HeliPort.dmg")
    log(f"done: {EFI}{' + build/variants/*' if args.variants else ''}  (+ build/HeliPort.dmg for Wi-Fi in macOS)")


if __name__ == "__main__":
    main()
