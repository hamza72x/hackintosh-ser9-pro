#!/bin/bash
# Build HX370BootFBGuard.kext ON THE MAC (Command Line Tools SDK). Output: ./out/HX370BootFBGuard.kext
set -euo pipefail
cd "$(dirname "$0")"
export PATH=/Library/Developer/CommandLineTools/usr/bin:$PATH
SDK=$(xcrun --sdk macosx --show-sdk-path); KF=$SDK/System/Library/Frameworks/Kernel.framework/Headers
K=out/HX370BootFBGuard.kext/Contents; rm -rf out; mkdir -p "$K/MacOS"
cat > out/kmod_info.c <<'C'
#include <mach/mach_types.h>
extern kern_return_t _start(kmod_info_t *, void *); extern kern_return_t _stop(kmod_info_t *, void *);
KMOD_EXPLICIT_DECL(local.hx370.BootFBGuard, "1.0", _start, _stop)
__private_extern__ kmod_start_func_t *_realmain = 0; __private_extern__ kmod_stop_func_t *_antimain = 0;
__private_extern__ int _kext_apple_cc = __APPLE_CC__;
C
F="-arch x86_64 -mmacosx-version-min=12.0 -mkernel -nostdinc -isysroot $SDK -I$KF -DKERNEL -DKERNEL_PRIVATE -DDRIVER_PRIVATE -DAPPLE -DNeXT -O2"
xcrun clang++ $F -fapple-kext -std=c++17 -fno-rtti -fno-exceptions -c HX370BootFBGuard.cpp -o out/guard.o
xcrun clang $F -c out/kmod_info.c -o out/kmod_info.o
xcrun clang++ -arch x86_64 -mmacosx-version-min=12.0 -fapple-kext -nostdlib -Xlinker -kext out/guard.o out/kmod_info.o -lkmodc++ -lkmod -lcc_kext -o "$K/MacOS/HX370BootFBGuard"
cp Info.plist "$K/Info.plist"
shasum -a 256 "$K/MacOS/HX370BootFBGuard"
