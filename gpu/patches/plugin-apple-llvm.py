# NVMTL plugin: decode AIR with Apple's own LLVM (GPUCompiler 32023, in the dyld shared cache) when the bundle carries no
# air-runtime/libLLVM.dylib. Apple's build reads Apple's AIR bitcode natively and exports every C API the plugin uses
# (checked on macOS 26.7.3: bitcode reader, pass builder, IR walk).
import sys
from pathlib import Path
p = Path(sys.argv[1]); s = p.read_text()
a = '''        void *library = dlopen(path.fileSystemRepresentation, RTLD_NOW | RTLD_LOCAL);
        if (!library) { nvlog("library: in-memory bitcode reader unavailable: %s", dlerror()); return; }'''
b = '''        void *library = dlopen(path.fileSystemRepresentation, RTLD_NOW | RTLD_LOCAL);
        if (!library) { /* hx370: fall back to Apple's GPUCompiler LLVM (dyld shared cache) */
            static const char *apple = "/System/Library/PrivateFrameworks/GPUCompiler.framework/Versions/32023/Libraries/libLLVM.dylib";
            library = dlopen(apple, RTLD_NOW | RTLD_LOCAL);
            if (library) nvlog("library: bitcode reader from %s", apple);
        }
        if (!library) { nvlog("library: in-memory bitcode reader unavailable: %s", dlerror()); return; }'''
if "hx370: fall back to Apple" not in s:
    assert s.count(a) == 1, "load site"; s = s.replace(a, b); p.write_text(s)
print("plugin libLLVM fallback applied")
