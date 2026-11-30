#!/usr/bin/env python3
"""AMD FCH hardware watchdog on the SER9, driven directly through /dev/mem (run as root ON THE DEVICE).

    wdt.py status          # decode, control, count
    wdt.py arm SECONDS     # start a reset-on-expiry countdown that nothing will refresh
    wdt.py disarm

Why not /dev/watchdog: Linux's sp5100_tco driver stops the timer on reboot
(watchdog_stop_on_reboot), so it can't guard the next boot. Unattended macOS
tests need the opposite: arm, reboot into the test, and if macOS hangs the
chipset resets the machine; BootNext is used up, so Fedora comes back. When
Fedora boots, sp5100_tco's probe stops the timer again (no reboot loop).

Register layout and sequence are the kernel driver's (drivers/watchdog/sp5100_tco.[ch]):
PM registers at 0xFED80300 (EFCH_PM_DECODEEN bit 7 = WDT decode/timer enable,
EFCH_PM_DECODEEN3 bits 3:2 = watchdog disable, bits 1:0 = 1 s resolution),
watchdog at 0xFEB00000 (EFCH_PM_WDT_ADDR) or 0xFED80B00: CONTROL (+0: bit0
start, bit1 fired, bit2 action: 0 = reset, 1 = power off (the driver's 'action'
parameter: "0 to reset, 1 to poweroff"), bit3 disabled, bit7 trigger), COUNT (+4).
"""
import ctypes
import mmap
import os
import sys

PM_BASE = 0xFED80300
WDT_PRIMARY = 0xFEB00000
WDT_ALT = 0xFED80B00
START, FIRED, POWEROFF, DISABLED, TRIGGER = 1 << 0, 1 << 1, 1 << 2, 1 << 3, 1 << 7


class Mem:
    def __init__(self, phys: int):
        self.page = phys & ~0xFFF
        self.off = phys - self.page
        self.fd = os.open("/dev/mem", os.O_RDWR | os.O_SYNC)
        self.m = mmap.mmap(self.fd, 0x1000, mmap.MAP_SHARED, mmap.PROT_READ | mmap.PROT_WRITE, offset=self.page)

    # MMIO needs single, naturally sized loads/stores: ctypes gives one 8- or 32-bit access,
    # while mmap slicing/struct.pack_into go through memcpy (byte stores: COUNT writes were lost).
    def _u8(self, o): return ctypes.c_uint8.from_buffer(self.m, self.off + o)
    def _u32(self, o): return ctypes.c_uint32.from_buffer(self.m, self.off + o)
    def r8(self, o): return self._u8(o).value
    def w8(self, o, v): self._u8(o).value = v & 0xFF
    def r32(self, o): return self._u32(o).value
    def w32(self, o, v): self._u32(o).value = v & 0xFFFFFFFF


def wdt_base(pm: Mem) -> int:
    # The driver uses the primary address if its CONTROL reads back sane, else the ACPI MMIO alias.
    for base in (WDT_PRIMARY, WDT_ALT):
        try:
            c = Mem(base).r32(0)
        except OSError:
            continue
        if c != 0xFFFFFFFF:
            return base
    sys.exit("no readable watchdog MMIO base")


def status(pm: Mem, w: Mem, base: int) -> str:
    d0, d3, c, n = pm.r8(0x00), pm.r8(0x03), w.r32(0), w.r32(4)
    return (f"base=0x{base:08X} DECODEEN=0x{d0:02X} (tmren={d0 >> 7 & 1}) DECODEEN3=0x{d3:02X} "
            f"(disable_bits={d3 >> 2 & 3} res={d3 & 3}) CONTROL=0x{c:08X} (start={c & START and 1} "
            f"fired={c & FIRED and 1} action={'POWEROFF' if c & POWEROFF else 'reset'} disabled={c & DISABLED and 1}) COUNT={n}")


def main() -> None:
    if os.geteuid() != 0:
        sys.exit("run as root")
    pm = Mem(PM_BASE)
    cmd = sys.argv[1:] or ["status"]
    if cmd[0] in ("arm", "disarm"):
        # same as tco_timer_enable_mmio + setupdevice: decode on, watchdog-disable bits off, 1 s resolution
        pm.w8(0x00, pm.r8(0x00) | 0x80)
        pm.w8(0x03, (pm.r8(0x03) & ~0x0C) | 0x03)
    base = wdt_base(pm)
    w = Mem(base)
    if cmd[0] == "arm":
        secs = int(cmd[1])
        c = w.r32(0)
        if c & DISABLED:
            sys.exit("watchdog hardware reports DISABLED: " + status(pm, w, base))
        w.w32(4, secs)                                  # tco_timer_set_timeout
        c = c & ~POWEROFF & ~FIRED                      # action bit clear = system RESET (set = power off)
        w.w32(0, c | START)                             # tco_timer_start: start ...
        w.w32(0, c | START | TRIGGER)                   # ... then a distinct write with trigger
    elif cmd[0] == "disarm":
        w.w32(0, w.r32(0) & ~START)
    print(status(pm, w, base))


if __name__ == "__main__":
    main()
