/*
 * SSDT-CPUR for Beelink SER9 (Ryzen AI 9 HX 370).
 *
 * The firmware declares the 24 logical CPUs only as ACPI0007 Device objects
 * (\_SB.PLTF.C000-C017, SSDT "CPUSSDT"). macOS only enumerates legacy
 * Processor() objects, so without this table it finds no CPUs and stalls.
 * Processor IDs 0x00-0x17 match the MADT Local APIC "Processor ID" fields;
 * PBlk 0x810/6 is the FADT PM1a base (0x800) + 0x10. Loaded on macOS only.
 */
DefinitionBlock ("", "SSDT", 2, "HX370", "CPUR", 0x00001000)
{
    Scope (\_SB)
    {
        If (_OSI ("Darwin"))
        {
            Processor (CP00, 0x00, 0x00000810, 0x06) {}
            Processor (CP01, 0x01, 0x00000810, 0x06) {}
            Processor (CP02, 0x02, 0x00000810, 0x06) {}
            Processor (CP03, 0x03, 0x00000810, 0x06) {}
            Processor (CP04, 0x04, 0x00000810, 0x06) {}
            Processor (CP05, 0x05, 0x00000810, 0x06) {}
            Processor (CP06, 0x06, 0x00000810, 0x06) {}
            Processor (CP07, 0x07, 0x00000810, 0x06) {}
            Processor (CP08, 0x08, 0x00000810, 0x06) {}
            Processor (CP09, 0x09, 0x00000810, 0x06) {}
            Processor (CP0A, 0x0A, 0x00000810, 0x06) {}
            Processor (CP0B, 0x0B, 0x00000810, 0x06) {}
            Processor (CP0C, 0x0C, 0x00000810, 0x06) {}
            Processor (CP0D, 0x0D, 0x00000810, 0x06) {}
            Processor (CP0E, 0x0E, 0x00000810, 0x06) {}
            Processor (CP0F, 0x0F, 0x00000810, 0x06) {}
            Processor (CP10, 0x10, 0x00000810, 0x06) {}
            Processor (CP11, 0x11, 0x00000810, 0x06) {}
            Processor (CP12, 0x12, 0x00000810, 0x06) {}
            Processor (CP13, 0x13, 0x00000810, 0x06) {}
            Processor (CP14, 0x14, 0x00000810, 0x06) {}
            Processor (CP15, 0x15, 0x00000810, 0x06) {}
            Processor (CP16, 0x16, 0x00000810, 0x06) {}
            Processor (CP17, 0x17, 0x00000810, 0x06) {}
        }
    }
}
