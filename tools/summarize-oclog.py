#!/usr/bin/env python3
"""Summarise OpenCore DEBUG logs and keep logs/INDEX.md up to date.

    tools/summarize-oclog.py logs/<LABEL>/opencore-*.txt ...   # writes <log>.summary.md next to each
    tools/summarize-oclog.py --index                           # rebuilds logs/INDEX.md from all summaries

A summary keeps what is needed to debug a boot without reading 1000 lines:
the Booter quirks in effect, the slide window, MMIO devirtualisation, the
kernel version, any patch/kext that did not apply, boot.efi errors (minus
the known-harmless "variable not found" noise) and how the boot ended.
"""
from __future__ import annotations

import datetime as dt
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
LOGS = ROOT / "logs"
DHAKA = dt.timezone(dt.timedelta(hours=6))

# boot.efi errors that show up on every healthy boot (missing optional NVRAM vars / files)
BENIGN = re.compile(
    r"RT\.GV|RT\.SV-|com\.apple\.Boot\.plist|OS\.dmg\.root_hash|EB\.RH\.LRH|EB\.LD\.OFS\|OPEN!|"
    r"EB\.OPT\.LXF|EB\.OPT\.RKS|EB\.WL\.|EB\.CFG\.DEV|EB\.BST\.FBS\|!\] Err\(0xE\) <- EB\.RH"
)


def when(path: Path) -> str:
    m = re.search(r"opencore-(\d{4})-(\d\d)-(\d\d)-(\d\d)(\d\d)(\d\d)", path.name)
    if not m:
        return "?"
    t = dt.datetime(*map(int, m.groups()), tzinfo=dt.timezone.utc).astimezone(DHAKA)
    return t.strftime("%Y-%m-%d %H:%M:%S UTC+6")


def analyse(path: Path) -> dict:
    text = path.read_text(errors="replace").replace("\x00", "")
    lines = text.splitlines()
    msg = [re.sub(r"^\s*\d+:\d+ \d+:\d+ ", "", l) for l in lines]  # drop the timer columns
    r: dict = {"log": path.name, "partition": path.parent.name, "when": when(path)}
    variant = path.parent / "VARIANT.txt"
    r["variant"] = variant.read_text().splitlines()[0] if variant.exists() else ""

    flags = {}
    for l in msg:
        if l.startswith("OCABC: ALRBL") or l.startswith("OCABC: FEXITBS"):
            flags.update(dict(re.findall(r"([A-Z]+) (-?\d+)", l)))
    r["quirks"] = {k: flags.get(k) for k in ("DEVMMIO", "VMAP", "ALRBL", "RBMAP", "RTPERMS", "CSLIDE", "WRUNPROT")}
    r["slides"] = next((l for l in msg if "slide values are usable" in l or "Valid slides" in l), "")
    r["valid_slides"] = next((l.split("- ", 1)[-1] for l in msg if "Valid slides" in l), "")
    r["mmio_devirt"] = [l for l in msg if "MMIO devirt" in l]
    r["kernel"] = next((l.split("version ", 1)[-1] for l in msg if "Read kernel version" in l), "")
    r["bootefi"] = next((re.sub(r".*<\"|\">.*", "", l) for l in msg if "#[EB|VERSION]" in l), "")
    r["boot_args"] = next((re.sub(r".*<\"|\">.*", "", l) for l in msg if "#[EB|MBA:OUT]" in l), "")
    r["patch_problems"] = [l for l in msg if re.search(r"Kernel patcher result .* - (?!Success)|Prelinked (injection|patcher|blocker) .* - (?!Success)", l)]
    r["bootefi_errors"] = [l for l in msg if l.startswith("AAPL: #[") and "|!]" in l or "MM!" in l and l.startswith("AAPL")]
    r["bootefi_errors"] = [l for l in r["bootefi_errors"] if not BENIGN.search(l)]
    stop = next((l.split("STOP] ", 1)[-1] for l in msg if "#[EB|STOP]" in l), "")
    exitbs = any("EXITBS:START" in l for l in msg)
    attempted = any("#[EB|VERSION]" in l for l in msg)
    if stop:
        r["outcome"] = f"boot.efi STOP {stop}"
    elif exitbs:
        r["outcome"] = "reached kernel handoff (EXITBS:START): any later failure is in the kernel; check for panic-*.txt"
    elif attempted:
        r["outcome"] = "boot.efi started, log ends before handoff (hang or reset)"
    else:
        r["outcome"] = "no macOS boot attempted (picker only, or another entry chosen)"
    other = [l for l in msg if re.match(r"OC(B)?: .*(Boot failed|StartImage failed)", l)]
    r["oc_errors"] = other
    r["lines"] = len(lines)
    return r


def write_summary(r: dict, path: Path) -> None:
    q = r["quirks"]
    out = [
        f"# {r['partition']} / {r['log']}",
        "",
        f"- **When:** {r['when']}",
        f"- **Variant:** {r['variant'] or '(base config)'}",
        f"- **Outcome:** {r['outcome']}",
        f"- **Booter quirks:** DevirtualiseMmio={q['DEVMMIO']} SetupVirtualMap={q['VMAP']} "
        f"AllowRelocationBlock={q['ALRBL']} RebuildAppleMemoryMap={q['RBMAP']} "
        f"SyncRuntimePermissions={q['RTPERMS']} ProvideCustomSlide={q['CSLIDE']}",
        f"- **Slides:** {r['slides'] or '-'} {('(valid ' + r['valid_slides'] + ')') if r['valid_slides'] else ''}",
        f"- **MMIO devirtualised regions:** {len(r['mmio_devirt'])}",
        f"- **boot.efi:** {r['bootefi'] or '-'}  **boot-args:** `{r['boot_args'] or '-'}`",
        f"- **Kernel:** {r['kernel'] or '-'}",
        "",
    ]
    def block(title, items):
        if items:
            out.extend([f"## {title}", "", "```", *items, "```", ""])
    block("Patches / kexts that did not apply", r["patch_problems"])
    block("boot.efi errors (harmless not-found noise removed)", r["bootefi_errors"])
    block("MMIO devirtualisation", r["mmio_devirt"])
    block("OpenCore boot errors", r["oc_errors"])
    path.with_suffix(".summary.md").write_text("\n".join(out))
    path.with_suffix(".summary.json").write_text(json.dumps(r, indent=2) + "\n")


def write_index() -> None:
    rows = []
    for j in sorted(LOGS.glob("*/opencore-*.summary.json")):
        r = json.loads(j.read_text())
        q = r["quirks"]
        key = next((e for e in r["bootefi_errors"] if "MM!" in e or "AKM" in e), r["bootefi_errors"][0] if r["bootefi_errors"] else "")
        emoji = "✅" if "EXITBS" in r["outcome"] else ("⛔" if "STOP" in r["outcome"] or "ends before" in r["outcome"] else "⏳")
        rows.append((r["when"], f"| {emoji} | {r['when']} | {r['partition']} | DM={q['DEVMMIO']} VM={q['VMAP']} RB={q['ALRBL']} "
                                f"| {r['valid_slides'] or '-'} | {r['outcome']} | `{key[:90]}` | [log]({r['partition']}/{r['log']}) · "
                                f"[summary]({r['partition']}/{Path(r['log']).with_suffix('.summary.md').name}) |"))
    rows.sort()
    text = [
        "# Boot log index",
        "",
        "Generated by `tools/summarize-oclog.py --index` from the OpenCore logs that `tools/collect-logs.sh` copies off the stick.",
        "Conclusions and what was changed because of them are in [NOTES.md](NOTES.md).",
        "",
        "| | When | Partition | Booter quirks | Valid slides | Outcome | Key boot.efi error | Files |",
        "|---|---|---|---|---|---|---|---|",
        *[r for _, r in rows],
        "",
    ]
    (LOGS / "INDEX.md").write_text("\n".join(text))


def main() -> None:
    args = sys.argv[1:]
    if not args:
        sys.exit(__doc__)
    if args == ["--index"]:
        write_index()
        return
    for a in args:
        p = Path(a)
        write_summary(analyse(p), p)
    write_index()


if __name__ == "__main__":
    main()
