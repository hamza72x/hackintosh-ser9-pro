#include <dlfcn.h>
#include <stdio.h>
int main(int c, char **v) {
    const char *p = c > 1 ? v[1] : "/System/Library/PrivateFrameworks/GPUCompiler.framework/Versions/32023/Libraries/libLLVM.dylib";
    void *h = dlopen(p, RTLD_NOW | RTLD_LOCAL);
    printf("%s: %s\n", p, h ? "loaded" : dlerror());
    if (!h) return 1;
    const char *n[] = {"LLVMContextCreate","LLVMParseBitcodeInContext2","LLVMPrintModuleToString","LLVMGetDiagInfoDescription",
        "LLVMRunPasses","LLVMCreatePassBuilderOptions","LLVMGetFirstGlobal","LLVMGetFirstUse","LLVMGlobalGetValueType", 0};
    for (int i = 0; n[i]; i++) printf("  %-30s %s\n", n[i], dlsym(h, n[i]) ? "yes" : "MISSING");
    return 0;
}
