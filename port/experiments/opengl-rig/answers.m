// Which methods of Metal's objects does Apple's OpenGL renderer name that this Mac's own driver answers and ours does not? Each of them is a possible
// crash: the renderer sends several without asking first (the Pad 2 Pro's port lost a program to setStencilCleared that way).
// Run in the rig: rig.sh run .../answers. The last line is the verdict.
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <OpenGL/OpenGL.h>
#import <OpenGL/gl3.h>
#import <objc/runtime.h>
#include <dlfcn.h>
#include <mach-o/dyld.h>
#include <mach-o/getsect.h>
#include <stdio.h>
#include <string.h>

static NSMutableDictionary<NSString *, id> *objectsOf(id<MTLDevice> device)
{
    NSMutableDictionary *all = [NSMutableDictionary dictionary];
    void (^add)(NSString *, id) = ^(NSString *name, id object) { if (object) all[name] = object; else printf("  %s: no %s\n", device.name.UTF8String, name.UTF8String); };
    NSError *error = nil;
    add(@"device", device);
    id<MTLCommandQueue> queue = [device newCommandQueue];
    add(@"queue", queue);
    id<MTLLibrary> library = [device newLibraryWithSource:@"#include <metal_stdlib>\nusing namespace metal;\nvertex float4 v(uint i [[vertex_id]]) { return float4(i&1, i>>1, 0, 1); }\n"
                              "fragment float4 f() { return 1; }\nkernel void k(device uint *p [[buffer(0)]], uint i [[thread_position_in_grid]]) { p[i] = i; }\n" options:nil error:&error];
    add(@"library", library);
    id<MTLFunction> v = [library newFunctionWithName:@"v"], f = [library newFunctionWithName:@"f"], k = [library newFunctionWithName:@"k"];
    add(@"function", v);
    MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:64 height:64 mipmapped:YES];
    td.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead; td.storageMode = MTLStorageModePrivate;
    id<MTLTexture> colour = [device newTextureWithDescriptor:td];
    add(@"texture", colour);
    add(@"buffer", [device newBufferWithLength:4096 options:MTLResourceStorageModeShared]);
    add(@"heap", [device newHeapWithDescriptor:({ MTLHeapDescriptor *h = [MTLHeapDescriptor new]; h.size = 1 << 20; h.storageMode = MTLStorageModePrivate; h; })]);
    add(@"event", [device newEvent]);
    add(@"fence", [device newFence]);
    add(@"sampler", [device newSamplerStateWithDescriptor:[MTLSamplerDescriptor new]]);
    add(@"depth stencil state", [device newDepthStencilStateWithDescriptor:[MTLDepthStencilDescriptor new]]);
    MTLRenderPipelineDescriptor *pd = [MTLRenderPipelineDescriptor new];
    pd.vertexFunction = v; pd.fragmentFunction = f; pd.colorAttachments[0].pixelFormat = MTLPixelFormatBGRA8Unorm;
    add(@"render pipeline", v && f ? [device newRenderPipelineStateWithDescriptor:pd error:&error] : nil);
    add(@"compute pipeline", k ? [device newComputePipelineStateWithFunction:k error:&error] : nil);
    id<MTLCommandBuffer> cb = [queue commandBuffer];
    add(@"command buffer", cb);
    MTLRenderPassDescriptor *rp = [MTLRenderPassDescriptor new];
    rp.colorAttachments[0].texture = colour; rp.colorAttachments[0].loadAction = MTLLoadActionClear; rp.colorAttachments[0].storeAction = MTLStoreActionStore;
    id<MTLRenderCommandEncoder> re = [cb renderCommandEncoderWithDescriptor:rp]; add(@"render encoder", re); [re endEncoding];
    id<MTLBlitCommandEncoder> be = [cb blitCommandEncoder]; add(@"blit encoder", be); [be endEncoding];
    id<MTLComputeCommandEncoder> ce = [cb computeCommandEncoder]; add(@"compute encoder", ce); [ce endEncoding];
    return all;
}

int main(void)
{
    @autoreleasepool {
        CGLPixelFormatAttribute want[] = {kCGLPFAAccelerated, kCGLPFAOpenGLProfile, (CGLPixelFormatAttribute)kCGLOGLPVersion_GL4_Core, (CGLPixelFormatAttribute)0};
        CGLPixelFormatObj format = NULL; GLint n = 0; CGLContextObj context = NULL;
        CGLChoosePixelFormat(want, &format, &n);
        if (format) CGLCreateContext(format, NULL, &context);
        if (!context) { printf("verdict: no OpenGL context on a graphics chip\n"); return 1; }
        CGLSetCurrentContext(context);
        printf("renderer: %s\n", glGetString(GL_RENDERER));
        const struct mach_header_64 *renderer = NULL;
        for (uint32_t i = 0; i < _dyld_image_count(); ++i)
            if (strstr(_dyld_get_image_name(i), "AppleMetalOpenGLRenderer")) renderer = (const void *)_dyld_get_image_header(i);
        if (!renderer) { printf("verdict: Apple's renderer is not in this process\n"); return 1; }
        unsigned long bytes = 0;
        SEL *names = (SEL *)getsectiondata(renderer, "__DATA_CONST", "__objc_selrefs", &bytes);
        if (!names) names = (SEL *)getsectiondata(renderer, "__DATA", "__objc_selrefs", &bytes);
        if (!names) names = (SEL *)getsectiondata(renderer, "__AUTH_CONST", "__objc_selrefs", &bytes);
        if (!names) { printf("verdict: the renderer's list of methods was not found\n"); return 1; }
        const unsigned count = (unsigned)(bytes / sizeof(SEL));
        id<MTLDevice> ours = MTLCopyAllDevices().firstObject;       // the rig puts ours here
        id<MTLDevice> apples = MTLCreateSystemDefaultDevice();
        printf("ours: %s, this Mac's: %s, %u methods named by the renderer\n", ours.name.UTF8String, apples.name.UTF8String, count);
        if (!ours || !apples || [ours class] == [apples class]) { printf("verdict: nothing to compare\n"); return 1; }
        NSDictionary *a = objectsOf(ours), *b = objectsOf(apples);
        unsigned missing = 0, compared = 0;
        for (NSString *what in [b.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
            if (!a[what]) { printf("%s: ours could not be made\n", what.UTF8String); ++missing; continue; }
            for (unsigned i = 0; i < count; ++i) {
                if (![b[what] respondsToSelector:names[i]]) continue;
                ++compared;
                if ([a[what] respondsToSelector:names[i]]) continue;
                ++missing;
                printf("MISSING %s (%s): %s\n", what.UTF8String, object_getClassName(a[what]), sel_getName(names[i]));
            }
        }
        printf("verdict: %u of %u answers missing\n", missing, compared);
        return missing != 0;
    }
}
