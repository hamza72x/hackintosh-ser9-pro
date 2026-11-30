#!/usr/bin/env python3
"""Decode AMI/AMD setup variables using IFRExtractor text output.

usage: decode_setup.py IFR_TXT VARSTORE_ID CURRENT_EFIVAR DEFAULT_BODY [--all]
Prints each question in the var store with current and default values;
by default only questions whose current value differs from the default,
plus a fixed list of interesting prompts.
"""
import re
import sys

if len(sys.argv) < 5:
    sys.exit(__doc__)
ifr, vsid, cur_path, def_path = sys.argv[1:5]
show_all = "--all" in sys.argv
vsid = int(vsid, 16)
cur = open(cur_path, "rb").read()[4:]  # strip efivarfs attribute header
dflt = open(def_path, "rb").read()

INTEREST = re.compile(r"IOMMU|SCPC|SVM Enable|iGPU Configuration|UMA Frame|Global C-state|Core Performance Boost|TSME|Pre-boot DMA|Above 4GB MMIO|Power Mode|NVME D3Cold|USB4 ACPI _DEP|Platform First|PSS Support", re.I)

q_re = re.compile(r'(OneOf|CheckBox|Numeric) Prompt: "([^"]*)".*?VarStoreId: 0x([0-9A-F]+), VarOffset: 0x([0-9A-F]+)(?:.*?Size: (\d+))?')
opt_re = re.compile(r'OneOfOption Option: "([^"]*)" Value: (\d+)')

lines = open(ifr, encoding="utf-8", errors="replace").read().splitlines()
questions = []
i = 0
while i < len(lines):
    m = q_re.search(lines[i])
    if m and int(m.group(3), 16) == vsid:
        kind, prompt, _, off, size = m.groups()
        size = int(size) // 8 if size else 1
        opts = {}
        j = i + 1
        while j < len(lines) and "OneOfOption" in lines[j]:
            om = opt_re.search(lines[j])
            if om:
                opts[int(om.group(2))] = om.group(1)
            j += 1
        questions.append((prompt.strip(), int(off, 16), size, kind, opts))
    i += 1

seen = set()
for prompt, off, size, kind, opts in questions:
    key = (prompt, off)
    if key in seen or off + size > len(cur):
        continue
    seen.add(key)
    c = int.from_bytes(cur[off:off + size], "little")
    d = int.from_bytes(dflt[off:off + size], "little") if off + size <= len(dflt) else None
    differs = d is not None and c != d
    if show_all or differs or INTEREST.search(prompt):
        name = lambda v: f"{opts.get(v, v)}" if v is not None else "?"
        flag = "  <-- changed from default" if differs else ""
        print(f"0x{off:03X} {prompt[:45]:45s} current={name(c):18s} default={name(d)}{flag}")
