/*
 * WdtArm.efi: arm the AMD FCH hardware watchdog from OpenCore (UEFI, before ExitBootServices).
 *
 * For unattended boot tests on the SER9 only: a macOS that hangs after OpenCore is reset by the
 * chipset after WDT_SECONDS, BootNext is used up, and Fedora comes back (its sp5100_tco driver
 * stops the timer on probe). A macOS that boots fine is also reset after WDT_SECONDS, so this is
 * only ever added to test variants, never to the final EFI.
 *
 * Same registers and order as Linux drivers/watchdog/sp5100_tco.c (efch_mmio layout):
 *   PM 0xFED80300: DECODEEN bit7 = WDT decode/timer enable; DECODEEN3 bits 3:2 = disable,
 *                  bits 1:0 = 1-second resolution
 *   WDT 0xFEB00000 (alt 0xFED80B00): CONTROL +0 (bit0 start, bit1 fired, bit2 1=poweroff/0=reset,
 *                  bit3 disabled, bit7 trigger), COUNT +4
 * In UEFI boot services physical memory is identity-mapped, so the addresses are used directly.
 */
typedef unsigned long long UINT64;
typedef unsigned int UINT32;
typedef unsigned char UINT8;
typedef UINT64 EFI_STATUS;
typedef void *EFI_HANDLE;

#ifndef WDT_SECONDS
#define WDT_SECONDS 600
#endif

#define MMIO8(a)  (*(volatile UINT8 *)(UINT64)(a))
#define MMIO32(a) (*(volatile UINT32 *)(UINT64)(a))

EFI_STATUS __attribute__((ms_abi)) efi_main(EFI_HANDLE image, void *system_table)
{
	UINT32 base = 0xFEB00000u, c;

	(void)image; (void)system_table;
	MMIO8(0xFED80300u) = MMIO8(0xFED80300u) | 0x80u;                     /* DECODEEN: WDT_TMREN */
	MMIO8(0xFED80303u) = (UINT8)((MMIO8(0xFED80303u) & ~0x0Cu) | 0x03u); /* enable, 1 s resolution */
	if (MMIO32(base) == 0xFFFFFFFFu)
		base = 0xFED80B00u;
	c = MMIO32(base);
	if (c & 0x08u)                      /* hardware reports the watchdog disabled */
		return 0;
	MMIO32(base + 4u) = WDT_SECONDS;     /* tco_timer_set_timeout */
	c &= ~(0x04u | 0x02u);               /* action = reset (bit2 clear), don't touch fired */
	MMIO32(base) = c | 0x01u;            /* tco_timer_start: start ... */
	MMIO32(base) = c | 0x01u | 0x80u;    /* ... then a distinct write with trigger */
	return 0;
}
