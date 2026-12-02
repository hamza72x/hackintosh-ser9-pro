// HX370Idle: lets idle Zen 5 cores sleep in CC6, so the busy ones can boost (TRIED #93).
//
// macOS has no CPU power-management kext for AMD (AppleIntelCPUPowerManagement is Intel-only and blocked by
// DummyPowerManagement), so xnu's machine_idle() falls back to "sti; hlt": every idle core sits in C1. AMD's boost logic
// counts those as active, and one busy thread stays near 3.3 GHz instead of 5.1 GHz (TRIED #74).
//
// xnu lets a power-management kext install a dispatch table (pmKextRegister, com.apple.kpi.unsupported); machine_idle()
// then calls its MachineIdle() instead of HLT. Every other entry may be NULL: each call site checks (xnu-12377
// osfmk/i386/pmCPU.c). Our MachineIdle does what Linux's acpi_idle does with this firmware's _CST (SSDT "AMD CPU"):
//   C1: HLT;  C2: read I/O port 0x414 (CStateBaseAddr 0x413 + 1, MSR C001_0073) -> core CC6, exit latency 18 us.
// Short idles stay on HLT (the previous idle on this CPU was shorter than debug.hx370_idle_min_us).
// The APIC timer keeps running in CC6 on this CPU (CPUID 6 ARAT: machdep.cpu.thermal.invariant_APIC_timer = 1).
//
// Nothing happens at load. Root turns it on at runtime, so a fault costs one reboot, never a boot loop:
//   sysctl -w debug.hx370_idle_wdt=300   arm the chipset watchdog (reset after 300 s unless petted/stopped) first
//   sysctl -w debug.hx370_idle=1         register (once, can't be undone: xnu exports no unregister) and use CC6
//   sysctl -w debug.hx370_idle=0         back to HLT inside our MachineIdle
//   sysctl -w debug.hx370_idle_prefer=1  hint the scheduler to idle Zen 5 cores first (pmChooseCPU)
//   sysctl debug.hx370_idle_stats        CC6 / HLT entries, hints steered
#include <IOKit/IOService.h>
#include <IOKit/IOLib.h>
#include <IOKit/IOMemoryDescriptor.h>
#include <sys/sysctl.h>
#include <sys/errno.h>
#include <kern/clock.h>

extern "C" {
void pmKextRegister(uint32_t version, void *cpuFuncs, void *callbacks);
int cpu_number(void);
}

#define PM_DISPATCH_VERSION 102          // xnu-12377 (macOS 26); a mismatch panics in pmKextRegister
#define MAXCPU 64

static uint64_t gDispatch[32];           // pmDispatch_t, 29 function pointers (rest NULL)
static uint64_t gCallbacks[48];          // pmCallBacks_t, filled by the kernel (27 entries)
static volatile int gMode = 0;           // 0 HLT, 1 CC6
static bool gRegistered = false;
static uint16_t gPort = 0;
static uint64_t gMinNs = 200000;         // idles shorter than this (last time on this CPU) use HLT
static uint64_t gLast[MAXCPU], gCc6[MAXCPU], gHlt[MAXCPU];
// per CPU, one cache line each (written on every idle entry/exit by its own CPU only)
struct alignas(64) HxCpu { volatile uint8_t idle; uint8_t perf; };   // perf: CPPC highest performance (0 = not read yet)
static HxCpu gCpu[MAXCPU];
static volatile int gPrefer = 0;          // debug.hx370_idle_prefer: steer new work to idle full cores
static uint64_t gSteered;
static uint64_t gBusDelay, gIntDelay;

static uint64_t hxMachineIdle(uint64_t)
{
    int cpu = cpu_number();
    if ((unsigned)cpu >= MAXCPU) cpu = MAXCPU - 1;
    if (__builtin_expect(gCpu[cpu].perf == 0, 0)) {
        uint32_t lo, hi;   // MSR C001_02B0 CPPC_CAP1, bits 31:24 highest performance (202-208 Zen 5, 125 Zen 5c)
        __asm__ volatile("rdmsr" : "=a"(lo), "=d"(hi) : "c"(0xC00102B0u));
        uint8_t hp = (uint8_t)(lo >> 24);
        gCpu[cpu].perf = hp ? hp : 1;
    }
    gCpu[cpu].idle = 1;
    uint64_t t0 = mach_absolute_time();
    if (gMode == 1 && gLast[cpu] >= gMinNs) {
        uint8_t v;
        // sti's one-instruction shadow covers the read, so an interrupt can't slip in before the C-state request;
        // it wakes the core and is taken here, like the kernel's own "sti; hlt"
        __asm__ volatile("sti\n\tinb %w1, %0\n\tcli" : "=a"(v) : "d"(gPort) : "memory");
        (void)v;
        gCc6[cpu]++;
    } else {
        __asm__ volatile("sti\n\thlt\n\tcli" ::: "memory");
        gHlt[cpu]++;
    }
    gCpu[cpu].idle = 0;
    gLast[cpu] = mach_absolute_time() - t0;
    return 0;
}

// pmChooseCPU: the scheduler's hint (machine_choose_processor, used when the hinted CPU is idle). macOS treats all 24
// threads alike, so a single busy thread ran on a 3.3 GHz Zen 5c core about 2 times in 3 instead of a 5.1 GHz Zen 5
// one (TRIED #94). Prefer the idle CPU with the highest CPPC performance; keep the scheduler's own pick when it is
// already an idle full-speed CPU (cache affinity). Runs under scheduler locks: reads only, never blocks.
static int hxChooseCPU(int start, int end, int pref)
{
    if (!gPrefer) return pref;
    if (start < 0 || end < start) { start = 0; end = MAXCPU - 1; }
    if (end >= MAXCPU) end = MAXCPU - 1;
    uint8_t top = 0;
    for (int i = start; i <= end; i++) if (gCpu[i].perf > top) top = gCpu[i].perf;
    if (pref >= 0 && pref < MAXCPU && gCpu[pref].idle && gCpu[pref].perf + 8 >= top) return pref;
    int best = -1; uint8_t bp = 0;
    for (int i = start; i <= end; i++)
        if (gCpu[i].idle && gCpu[i].perf > bp) { bp = gCpu[i].perf; best = i; }
    if (best < 0) return pref;
    if (pref >= 0 && pref < MAXCPU && gCpu[pref].idle && gCpu[pref].perf >= bp) return pref;   // nothing faster
    gSteered++;
    return best;
}
// without these, machine_idle() re-applies an early ml_set_maxbusdelay() value on every idle
static void hxSetBus(uint64_t t) { gBusDelay = t; }
static uint64_t hxGetBus(void) { return gBusDelay; }
static void hxSetInt(uint64_t t) { gIntDelay = t; }
static uint64_t hxGetInt(void) { return gIntDelay; }

static bool hxRegister()
{
    if (gRegistered) return true;
    uint32_t lo, hi;
    __asm__ volatile("rdmsr" : "=a"(lo), "=d"(hi) : "c"(0xC0010073u));
    uint16_t base = (uint16_t)(lo & 0xFFFF);
    if (base != 0x413) {   // must match the firmware's _CST (0x414 = C2); anything else: refuse
        IOLog("HX370Idle: CStateBaseAddr 0x%x, expected 0x413: not registering\n", base);
        return false;
    }
    gPort = (uint16_t)(base + 1);
    bzero(gDispatch, sizeof(gDispatch));
    gDispatch[2] = (uint64_t)&hxMachineIdle;
    gDispatch[11] = (uint64_t)&hxSetBus; gDispatch[12] = (uint64_t)&hxGetBus;
    gDispatch[13] = (uint64_t)&hxSetInt; gDispatch[14] = (uint64_t)&hxGetInt;
    gDispatch[23] = (uint64_t)&hxChooseCPU;   // pmChooseCPU; inert until debug.hx370_idle_prefer=1
    pmKextRegister(PM_DISPATCH_VERSION, gDispatch, gCallbacks);
    void (*initComplete)(void) = (void (*)(void))gCallbacks[2];
    if (initComplete) initComplete();    // sets pmInitDone: machine_idle() starts calling hxMachineIdle
    gRegistered = true;
    IOLog("HX370Idle: registered, C2 port 0x%x\n", gPort);
    return true;
}

static int hxModeHandler SYSCTL_HANDLER_ARGS
{
    int v = gMode;
    int err = sysctl_handle_int(oidp, &v, 0, req);
    if (err || !req->newptr) return err;
    if (v != 0 && v != 1) return EINVAL;
    if (v == 1 && !hxRegister()) return ENODEV;
    gMode = v;
    IOLog("HX370Idle: mode %d\n", v);
    return 0;
}
SYSCTL_PROC(_debug, OID_AUTO, hx370_idle, CTLTYPE_INT | CTLFLAG_RW | CTLFLAG_LOCKED, nullptr, 0, hxModeHandler, "I",
            "HX370: 1 = idle cores enter CC6 (registers a CPU PM dispatch, once), 0 = HLT");

static int hxMinHandler SYSCTL_HANDLER_ARGS
{
    int v = (int)(gMinNs / 1000);
    int err = sysctl_handle_int(oidp, &v, 0, req);
    if (err || !req->newptr) return err;
    if (v < 0 || v > 100000) return EINVAL;
    gMinNs = (uint64_t)v * 1000;
    return 0;
}
SYSCTL_PROC(_debug, OID_AUTO, hx370_idle_min_us, CTLTYPE_INT | CTLFLAG_RW | CTLFLAG_LOCKED, nullptr, 0, hxMinHandler, "I",
            "HX370: an idle shorter than this (previous one on the same CPU) uses HLT");

static int hxPreferHandler SYSCTL_HANDLER_ARGS
{
    int v = gPrefer;
    int err = sysctl_handle_int(oidp, &v, 0, req);
    if (err || !req->newptr) return err;
    if (v != 0 && v != 1) return EINVAL;
    if (v == 1 && !gRegistered) return ENODEV;   // needs debug.hx370_idle=1 first (the idle flags come from MachineIdle)
    gPrefer = v;
    return 0;
}
SYSCTL_PROC(_debug, OID_AUTO, hx370_idle_prefer, CTLTYPE_INT | CTLFLAG_RW | CTLFLAG_LOCKED, nullptr, 0, hxPreferHandler, "I",
            "HX370: 1 = hint the scheduler to idle full-speed (Zen 5) cores first");

static int hxStatsHandler SYSCTL_HANDLER_ARGS
{
    char buf[160]; uint64_t c = 0, h = 0;
    for (int i = 0; i < MAXCPU; i++) { c += gCc6[i]; h += gHlt[i]; }
    snprintf(buf, sizeof(buf), "registered=%d mode=%d port=0x%x cc6=%llu hlt=%llu prefer=%d steered=%llu", gRegistered,
             gMode, gPort, (unsigned long long)c, (unsigned long long)h, gPrefer, (unsigned long long)gSteered);
    return sysctl_handle_string(oidp, buf, 0, req);
}
SYSCTL_PROC(_debug, OID_AUTO, hx370_idle_stats, CTLTYPE_STRING | CTLFLAG_RD | CTLFLAG_LOCKED, nullptr, 0, hxStatsHandler, "A",
            "HX370: idle entries by state");

// arm the AMD FCH watchdog (same sequence as efi/wdtarm/WdtArm.c): a test that hangs the machine resets it
static int hxWdtHandler SYSCTL_HANDLER_ARGS
{
    int v = 0;
    int err = sysctl_handle_int(oidp, &v, 0, req);
    if (err || !req->newptr) return err;
    if (v < 60 || v > 3600) return EINVAL;
    IOMemoryDescriptor *pd = IOMemoryDescriptor::withPhysicalAddress(0xFED80300ULL, 4, kIODirectionInOut);
    IOMemoryMap *pm = pd ? pd->map(kIOMapInhibitCache) : nullptr;
    if (pd) pd->release();
    if (!pm) return ENOMEM;
    volatile uint8_t *p = (volatile uint8_t *)pm->getVirtualAddress();
    p[0] = p[0] | 0x80;
    p[3] = (uint8_t)((p[3] & ~0x0C) | 0x03);
    pm->release();
    static const IOPhysicalAddress bases[] = {0xFEB00000ULL, 0xFED80B00ULL};
    for (IOPhysicalAddress b : bases) {
        IOMemoryDescriptor *md = IOMemoryDescriptor::withPhysicalAddress(b, 8, kIODirectionInOut);
        IOMemoryMap *m = md ? md->map(kIOMapInhibitCache) : nullptr;
        if (md) md->release();
        if (!m) continue;
        volatile uint32_t *w = (volatile uint32_t *)m->getVirtualAddress();
        uint32_t c = w[0];
        if (c == 0xFFFFFFFFu || (c & 0x08u)) { m->release(); continue; }
        w[1] = (uint32_t)v;
        c &= ~(0x04u | 0x02u);
        w[0] = c | 0x01u;
        w[0] = c | 0x01u | 0x80u;
        IOLog("HX370Idle: watchdog armed at 0x%llx for %d s (control 0x%08x)\n", (unsigned long long)b, v, w[0]);
        m->release();
        return 0;
    }
    return ENODEV;
}
SYSCTL_PROC(_debug, OID_AUTO, hx370_idle_wdt, CTLTYPE_INT | CTLFLAG_RW | CTLFLAG_LOCKED, nullptr, 0, hxWdtHandler, "I",
            "HX370: arm the chipset watchdog for N seconds (pet: debug.hx370_wdt_pet, stop: debug.hx370_wdt_stop)");

class HX370Idle : public IOService {
    OSDeclareDefaultStructors(HX370Idle)
public:
    bool start(IOService *provider) override;
    void stop(IOService *provider) override;
};
OSDefineMetaClassAndStructors(HX370Idle, IOService)

static bool gSysctls = false;
bool HX370Idle::start(IOService *provider)
{
    if (!IOService::start(provider)) return false;
    sysctl_register_oid(&sysctl__debug_hx370_idle);
    sysctl_register_oid(&sysctl__debug_hx370_idle_min_us);
    sysctl_register_oid(&sysctl__debug_hx370_idle_stats);
    sysctl_register_oid(&sysctl__debug_hx370_idle_prefer);
    sysctl_register_oid(&sysctl__debug_hx370_idle_wdt);
    gSysctls = true;
    retain();    // once registered, the kernel calls into this kext forever: never let it unload
    registerService();
    return true;
}
void HX370Idle::stop(IOService *provider)
{
    if (gSysctls && !gRegistered) {
        sysctl_unregister_oid(&sysctl__debug_hx370_idle);
        sysctl_unregister_oid(&sysctl__debug_hx370_idle_min_us);
        sysctl_unregister_oid(&sysctl__debug_hx370_idle_stats);
    sysctl_unregister_oid(&sysctl__debug_hx370_idle_prefer);
        sysctl_unregister_oid(&sysctl__debug_hx370_idle_wdt);
        gSysctls = false;
    }
    IOService::stop(provider);
}
