// smalldepth: is the depth test right in very small pictures? Sizes 1x1 to 33x17, three depth formats, less and greater, one pass and two (the second loads the depth of the
// first). Each pass draws 12 full rectangles at mixed depths, each with its own colour, and a triangle; the picture is compared with what the depths say.
//   clang -fobjc-arc -framework Foundation -framework Metal smalldepth.m -o smalldepth     (tablet: -arch arm64e -mmacosx-version-min=26.0)
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>

static NSString *const kSource = @"#include <metal_stdlib>\nusing namespace metal;\n"
"struct O { float4 at [[position]]; float4 c [[flat]]; };\n"
"vertex O v(uint i [[vertex_id]], uint n [[instance_id]], constant float *z [[buffer(0)]], constant uint &kind [[buffer(1)]]) {\n"
"  float2 p = kind ? float2(i == 1 ? 1 : -1, i == 2 ? 1 : -1) : float2(i & 1 ? 1 : -1, i & 2 ? 1 : -1);\n"
"  return { float4(p, z[n], 1), float4(float(n + 1) / 255.0, kind ? 1 : 0, 0, 1) }; }\n"
"fragment float4 f(O in [[stage_in]]) { return in.c; }\n";

int main(void) {
    @autoreleasepool {
        id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil;
        id<MTLLibrary> lib = [d newLibraryWithSource:kSource options:nil error:&e];
        if (!lib) { printf("no library: %s\n", e.localizedDescription.UTF8String); return 2; }
        printf("%s\n", d.name.UTF8String);
        const unsigned sizes[][2] = {{1, 1}, {2, 2}, {4, 4}, {7, 5}, {8, 8}, {15, 15}, {16, 8}, {8, 32}, {16, 16}, {17, 16}, {33, 17}, {64, 4}, {128, 128}};
        const MTLPixelFormat formats[] = {MTLPixelFormatDepth32Float, MTLPixelFormatDepth16Unorm, MTLPixelFormatDepth32Float_Stencil8};
        const char *names[] = {"32", "16", "32+s"};
        unsigned cases = 0, wrong = 0;
        for (unsigned f = 0; f < 3; ++f) for (unsigned greater = 0; greater < 2; ++greater) {
            MTLRenderPipelineDescriptor *p = [MTLRenderPipelineDescriptor new];
            p.vertexFunction = [lib newFunctionWithName:@"v"]; p.fragmentFunction = [lib newFunctionWithName:@"f"];
            p.colorAttachments[0].pixelFormat = MTLPixelFormatRGBA8Unorm; p.depthAttachmentPixelFormat = formats[f];
            if (f == 2) p.stencilAttachmentPixelFormat = formats[f];
            id<MTLRenderPipelineState> state = [d newRenderPipelineStateWithDescriptor:p error:&e];
            MTLDepthStencilDescriptor *ds = [MTLDepthStencilDescriptor new];
            ds.depthCompareFunction = greater ? MTLCompareFunctionGreater : MTLCompareFunctionLess; ds.depthWriteEnabled = YES;
            id<MTLDepthStencilState> depth = [d newDepthStencilStateWithDescriptor:ds];
            for (unsigned s = 0; s < sizeof sizes / sizeof *sizes; ++s) for (unsigned passes = 1; passes < 3; ++passes) {
                const unsigned w = sizes[s][0], h = sizes[s][1];
                MTLTextureDescriptor *t = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:w height:h mipmapped:NO];
                t.usage = MTLTextureUsageRenderTarget; t.storageMode = MTLStorageModeShared;
                id<MTLTexture> color = [d newTextureWithDescriptor:t];
                t.pixelFormat = formats[f]; t.storageMode = MTLStorageModePrivate;
                id<MTLTexture> z = [d newTextureWithDescriptor:t];
                float at[24]; for (unsigned i = 0; i < 24; ++i) at[i] = (float)((i * 7 + 3 + s) % 25 + 1) / 32.0f;
                const float corner = greater ? 0.9f : 0.02f;                                // the triangle: in front of everything
                float best = greater ? 0.0f : 1.0f; unsigned winner = 0;
                id<MTLCommandBuffer> cb = [q commandBuffer];
                for (unsigned pass = 0; pass < passes; ++pass) {
                    MTLRenderPassDescriptor *r = [MTLRenderPassDescriptor renderPassDescriptor];
                    r.colorAttachments[0].texture = color; r.colorAttachments[0].loadAction = pass ? MTLLoadActionLoad : MTLLoadActionClear; r.colorAttachments[0].storeAction = MTLStoreActionStore;
                    r.depthAttachment.texture = z; r.depthAttachment.loadAction = pass ? MTLLoadActionLoad : MTLLoadActionClear; r.depthAttachment.storeAction = MTLStoreActionStore;
                    r.depthAttachment.clearDepth = greater ? 0 : 1;
                    if (f == 2) r.stencilAttachment.texture = z;
                    id<MTLRenderCommandEncoder> enc = [cb renderCommandEncoderWithDescriptor:r];
                    [enc setRenderPipelineState:state]; [enc setDepthStencilState:depth];
                    [enc setVertexBytes:at length:sizeof at atIndex:0]; uint32_t kind = 0; [enc setVertexBytes:&kind length:4 atIndex:1];
                    for (unsigned i = pass * 12; i < pass * 12 + 12; ++i) {
                        [enc drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4 instanceCount:1 baseInstance:i];
                        if (greater ? at[i] > best : at[i] < best) best = at[i], winner = i + 1;
                    }
                    if (pass + 1 == passes) {
                        kind = 1; [enc setVertexBytes:&corner length:4 atIndex:0]; [enc setVertexBytes:&kind length:4 atIndex:1];
                        [enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
                    }
                    [enc endEncoding];
                }
                [cb commit]; [cb waitUntilCompleted];
                NSMutableData *got = [NSMutableData dataWithLength:w * h * 4];
                [color getBytes:got.mutableBytes bytesPerRow:w * 4 fromRegion:MTLRegionMake2D(0, 0, w, h) mipmapLevel:0];
                const uint8_t *g = got.bytes; unsigned bad = 0;
                for (unsigned y = 0; y < h; ++y) for (unsigned x = 0; x < w; ++x, g += 4) {
                    const double side = (x + 0.5) / w + (h - y - 0.5) / h;                  // below 1: inside the triangle (its left and lower half)
                    if (side > 0.999 && side < 1.001) continue;                             // on the edge: either is right
                    const bool inside = side < 1;
                    if (inside ? g[1] != 255 : g[0] != winner || g[1]) ++bad;
                }
                ++cases;
                if (bad || cb.error) { ++wrong; printf("depth %s, %s, %ux%u, %u pass: %u of %u wrong%s\n", names[f], greater ? "greater" : "less", w, h, passes, bad, w * h, cb.error ? ", the job failed" : ""); }
            }
        }
        printf("smalldepth: %u of %u cases wrong\n", wrong, cases);
        return wrong != 0;
    }
}
