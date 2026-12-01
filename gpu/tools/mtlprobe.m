// mtlprobe: smallest end-to-end Metal check for the 890M stack (NMXGPU + NMXAccel + Metal plugin + RADV).
// The plugin hands the GPU device to a process with this name even when the allow list blocks everything else.
//   xcrun clang -fobjc-arc -framework Foundation -framework Metal gpu/mtlprobe.m -o mtlprobe && ./mtlprobe
// Prints every Metal device, then runs a compute kernel (c = a * 2 + b) over 1M floats on the default device,
// compiled from source at run time, and checks every result. Exit 0 only if all values are right.
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>

static NSString *const kSrc = @"#include <metal_stdlib>\nusing namespace metal;\n"
    "kernel void k(device const float *a [[buffer(0)]], device const float *b [[buffer(1)]],"
    " device float *c [[buffer(2)]], uint i [[thread_position_in_grid]]) { c[i] = a[i] * 2.0f + b[i]; }\n";

int main(void) {
    @autoreleasepool {
        NSArray<id<MTLDevice>> *all = MTLCopyAllDevices();
        printf("Metal devices: %lu\n", (unsigned long)all.count);
        for (id<MTLDevice> d in all)
            printf("  %s  lowPower=%d headless=%d unified=%d registryID=0x%llx\n", d.name.UTF8String, d.lowPower,
                   d.headless, d.hasUnifiedMemory, d.registryID);
        id<MTLDevice> dev = MTLCreateSystemDefaultDevice();
        if (!dev) { printf("FAIL: no default Metal device\n"); return 1; }
        printf("default: %s\n", dev.name.UTF8String);

        NSError *err = nil;
        id<MTLLibrary> lib = [dev newLibraryWithSource:kSrc options:nil error:&err];
        if (!lib) { printf("FAIL: compile: %s\n", err.description.UTF8String); return 2; }
        id<MTLComputePipelineState> ps = [dev newComputePipelineStateWithFunction:[lib newFunctionWithName:@"k"] error:&err];
        if (!ps) { printf("FAIL: pipeline: %s\n", err.description.UTF8String); return 3; }

        const NSUInteger n = 1u << 20;
        id<MTLBuffer> a = [dev newBufferWithLength:n * sizeof(float) options:MTLResourceStorageModeShared];
        id<MTLBuffer> b = [dev newBufferWithLength:n * sizeof(float) options:MTLResourceStorageModeShared];
        id<MTLBuffer> c = [dev newBufferWithLength:n * sizeof(float) options:MTLResourceStorageModeShared];
        float *pa = a.contents, *pb = b.contents, *pc = c.contents;
        for (NSUInteger i = 0; i < n; i++) { pa[i] = (float)i; pb[i] = 1.0f; pc[i] = -1.0f; }

        id<MTLCommandQueue> q = [dev newCommandQueue];
        id<MTLCommandBuffer> cb = [q commandBuffer];
        id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder];
        [e setComputePipelineState:ps];
        [e setBuffer:a offset:0 atIndex:0]; [e setBuffer:b offset:0 atIndex:1]; [e setBuffer:c offset:0 atIndex:2];
        [e dispatchThreads:MTLSizeMake(n, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
        [e endEncoding];
        NSDate *t0 = [NSDate date];
        [cb commit];
        [cb waitUntilCompleted];
        double ms = -[t0 timeIntervalSinceNow] * 1000.0;
        if (cb.error) { printf("FAIL: command buffer: %s\n", cb.error.description.UTF8String); return 4; }

        NSUInteger bad = 0;
        for (NSUInteger i = 0; i < n; i++) if (pc[i] != (float)i * 2.0f + 1.0f) bad++;
        printf("compute: %lu values, %lu wrong, %.2f ms (GPU %.3f ms)\n", (unsigned long)n, (unsigned long)bad, ms,
               (cb.GPUEndTime - cb.GPUStartTime) * 1000.0);
        printf(bad ? "FAIL\n" : "PASS\n");
        return bad ? 5 : 0;
    }
}
