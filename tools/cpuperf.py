#!/usr/bin/env python3
"""Show what clock the SER9's cores really run at, and the AMD CPPC state (run as root ON THE DEVICE).

    cpuperf.py

Prints, for CPU 0: CPPC enable/capability/request MSRs, the effective clock under a busy loop
(APERF/MPERF ratio x the TSC/P0 reference), and a fixed single-thread benchmark time.
Used to compare Linux (amd_pstate in control) with `cpufreq.off=1` (firmware defaults, which is
what macOS gets: it has no AMD CPPC driver).
"""
import os
import struct
import subprocess
import time

MSR = {"CPPC_CAP1": 0xC00102B0, "CPPC_ENABLE": 0xC00102B1, "CPPC_CAP2": 0xC00102B2,
       "CPPC_REQ": 0xC00102B3, "CPPC_STATUS": 0xC00102B4, "PSTATE_STATUS": 0xC0010063,
       "HWCR": 0xC0010015}
MPERF, APERF = 0xE7, 0xE8


def rdmsr(cpu: int, reg: int):
    try:
        fd = os.open(f"/dev/cpu/{cpu}/msr", os.O_RDONLY)
        try:
            return struct.unpack("<Q", os.pread(fd, 8, reg))[0]
        finally:
            os.close(fd)
    except OSError:
        return None


def busy(seconds: float) -> None:
    end = time.perf_counter() + seconds
    x = 0
    while time.perf_counter() < end:
        x += 1


def main() -> None:
    subprocess.run(["modprobe", "msr"], check=False)
    os.sched_setaffinity(0, {0})
    print("cmdline:", open("/proc/cmdline").read().strip())
    try:
        print("cpufreq driver:", open("/sys/devices/system/cpu/cpu0/cpufreq/scaling_driver").read().strip())
    except OSError:
        print("cpufreq driver: none")
    for name, reg in MSR.items():
        v = rdmsr(0, reg)
        print(f"{name:13s} 0x{reg:08X} = {('0x%016X' % v) if v is not None else 'unreadable'}")
    req = rdmsr(0, MSR["CPPC_REQ"])
    cap = rdmsr(0, MSR["CPPC_CAP1"])
    if cap is not None:
        print(f"  CAP1: highest={cap >> 24 & 0xFF} nominal={cap >> 16 & 0xFF} lowest_nonlinear={cap >> 8 & 0xFF} lowest={cap & 0xFF}")
    if req is not None:
        print(f"  REQ:  max={req & 0xFF} min={req >> 8 & 0xFF} desired={req >> 16 & 0xFF} EPP={req >> 24 & 0xFF}")
    # effective clock under load: (dAPERF/dMPERF) x MPERF rate; MPERF counts at the P0/TSC reference
    m0, a0, t0 = rdmsr(0, MPERF), rdmsr(0, APERF), time.perf_counter()
    busy(1.0)
    m1, a1, t1 = rdmsr(0, MPERF), rdmsr(0, APERF), time.perf_counter()
    if None not in (m0, a0, m1, a1):
        mhz_ref = (m1 - m0) / (t1 - t0) / 1e6
        print(f"busy loop: MPERF {mhz_ref:.0f} MHz reference, APERF/MPERF {(a1 - a0) / (m1 - m0):.3f} "
              f"-> effective ~{(a1 - a0) / (t1 - t0) / 1e6:.0f} MHz")
    t = time.perf_counter()
    sum(i * i for i in range(20_000_000))
    print(f"benchmark (sum of squares, 20M): {time.perf_counter() - t:.2f} s")


if __name__ == "__main__":
    main()
