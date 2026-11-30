/*
 * SSDT-CPUR for Beelink SER9 (Ryzen AI 9 HX 370), in the form of Dortania's
 * SSDT-CPUR (dortania/Getting-Started-With-ACPI, extra-files/decompiled/SSDT-CPUR.dsl).
 *
 * The firmware declares the 24 logical CPUs only as ACPI0007 Device objects
 * (\_SB.PLTF.C000-C017, SSDT "CPUSSDT"). macOS only enumerates legacy
 * Processor() objects (AppleACPICPU), so without these it finds no CPUs.
 * Processor IDs 0x00-0x17 match the MADT Local APIC "Processor ID" fields;
 * PBlk 0x810/6 is the FADT PM1a base (0x800) + 0x10.
 *
 * Declared unconditionally: the first version wrapped them in
 * If (_OSI ("Darwin")) and macOS never printed a single "AppleACPICPU:" line
 * (rounds 2-4, logs/NOTES.md). This table is only loaded through OpenCore;
 * Fedora boots via shim and never sees it.
 */
DefinitionBlock ("", "SSDT", 2, "HX370", "CPUR", 0x00002000)
{
    External (_SB_.PLTF.C000, DeviceObj)
    External (_SB_.PLTF.C001, DeviceObj)
    External (_SB_.PLTF.C002, DeviceObj)
    External (_SB_.PLTF.C003, DeviceObj)
    External (_SB_.PLTF.C004, DeviceObj)
    External (_SB_.PLTF.C005, DeviceObj)
    External (_SB_.PLTF.C006, DeviceObj)
    External (_SB_.PLTF.C007, DeviceObj)
    External (_SB_.PLTF.C008, DeviceObj)
    External (_SB_.PLTF.C009, DeviceObj)
    External (_SB_.PLTF.C00A, DeviceObj)
    External (_SB_.PLTF.C00B, DeviceObj)
    External (_SB_.PLTF.C00C, DeviceObj)
    External (_SB_.PLTF.C00D, DeviceObj)
    External (_SB_.PLTF.C00E, DeviceObj)
    External (_SB_.PLTF.C00F, DeviceObj)
    External (_SB_.PLTF.C010, DeviceObj)
    External (_SB_.PLTF.C011, DeviceObj)
    External (_SB_.PLTF.C012, DeviceObj)
    External (_SB_.PLTF.C013, DeviceObj)
    External (_SB_.PLTF.C014, DeviceObj)
    External (_SB_.PLTF.C015, DeviceObj)
    External (_SB_.PLTF.C016, DeviceObj)
    External (_SB_.PLTF.C017, DeviceObj)

    Scope (\_SB)
    {
        Processor (PR00, 0x00, 0x00000810, 0x06)
        {
            Return (\_SB.PLTF.C000)
        }

        Processor (PR01, 0x01, 0x00000810, 0x06)
        {
            Return (\_SB.PLTF.C001)
        }

        Processor (PR02, 0x02, 0x00000810, 0x06)
        {
            Return (\_SB.PLTF.C002)
        }

        Processor (PR03, 0x03, 0x00000810, 0x06)
        {
            Return (\_SB.PLTF.C003)
        }

        Processor (PR04, 0x04, 0x00000810, 0x06)
        {
            Return (\_SB.PLTF.C004)
        }

        Processor (PR05, 0x05, 0x00000810, 0x06)
        {
            Return (\_SB.PLTF.C005)
        }

        Processor (PR06, 0x06, 0x00000810, 0x06)
        {
            Return (\_SB.PLTF.C006)
        }

        Processor (PR07, 0x07, 0x00000810, 0x06)
        {
            Return (\_SB.PLTF.C007)
        }

        Processor (PR08, 0x08, 0x00000810, 0x06)
        {
            Return (\_SB.PLTF.C008)
        }

        Processor (PR09, 0x09, 0x00000810, 0x06)
        {
            Return (\_SB.PLTF.C009)
        }

        Processor (PR0A, 0x0A, 0x00000810, 0x06)
        {
            Return (\_SB.PLTF.C00A)
        }

        Processor (PR0B, 0x0B, 0x00000810, 0x06)
        {
            Return (\_SB.PLTF.C00B)
        }

        Processor (PR0C, 0x0C, 0x00000810, 0x06)
        {
            Return (\_SB.PLTF.C00C)
        }

        Processor (PR0D, 0x0D, 0x00000810, 0x06)
        {
            Return (\_SB.PLTF.C00D)
        }

        Processor (PR0E, 0x0E, 0x00000810, 0x06)
        {
            Return (\_SB.PLTF.C00E)
        }

        Processor (PR0F, 0x0F, 0x00000810, 0x06)
        {
            Return (\_SB.PLTF.C00F)
        }

        Processor (PR10, 0x10, 0x00000810, 0x06)
        {
            Return (\_SB.PLTF.C010)
        }

        Processor (PR11, 0x11, 0x00000810, 0x06)
        {
            Return (\_SB.PLTF.C011)
        }

        Processor (PR12, 0x12, 0x00000810, 0x06)
        {
            Return (\_SB.PLTF.C012)
        }

        Processor (PR13, 0x13, 0x00000810, 0x06)
        {
            Return (\_SB.PLTF.C013)
        }

        Processor (PR14, 0x14, 0x00000810, 0x06)
        {
            Return (\_SB.PLTF.C014)
        }

        Processor (PR15, 0x15, 0x00000810, 0x06)
        {
            Return (\_SB.PLTF.C015)
        }

        Processor (PR16, 0x16, 0x00000810, 0x06)
        {
            Return (\_SB.PLTF.C016)
        }

        Processor (PR17, 0x17, 0x00000810, 0x06)
        {
            Return (\_SB.PLTF.C017)
        }

    }
}
