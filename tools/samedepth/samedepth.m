// tools/samedepth: games draw the depths first and then the colors, only where the depth is EQUAL, often with another shader. Both have to come to exactly the same corner:
// that is what [[position, invariant]] promises. Draws random triangles that way through random matrices; every pixel the second pass misses is a hole in the picture.
// Prints one line per kind of shader pair: holes of all pixels. The lines with the compile option
// (preserveInvariance) must say 0 holes; without it Apple's driver leaves holes, too. samedepth [ROUNDS]
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
static NSString *const kSource = @"#include <metal_stdlib>\nusing namespace metal;\n"
"#ifdef KEEP\n#define POS position, invariant\n#else\n#define POS position\n#endif\n"
"struct S { float4x4 model, view, proj; float4 tint; };\n"
"struct D { float4 at [[POS]]; };\n struct C { float4 at [[POS]]; float3 n; float3 eye; float4 c; };\n"
"static float4 place(float3 p, constant S &s, thread float4 &v) { v = s.view * (s.model * float4(p, 1)); return s.proj * v; }\n"
"vertex D d0(uint i [[vertex_id]], device const packed_float3 *p [[buffer(0)]], constant S &s [[buffer(1)]]) { float4 v; return { place(p[i], s, v) }; }\n"
"vertex C c0(uint i [[vertex_id]], device const packed_float3 *p [[buffer(0)]], constant S &s [[buffer(1)]]) { float4 v; C o; o.at = place(p[i], s, v); o.n = normalize((s.model * float4(p[i], 0)).xyz);\n"
"  o.eye = v.xyz / v.w; o.c = s.tint * v.z + v; return o; }\n"
// the corner bent by a wave and four bones, and the picture's small shift of the frame added at the end
"static float4 bent(float3 p, uint i, constant S &s, thread float4 &v) { float4 w = 0; for (uint b = 0; b < 4; b++) { float a = float((i >> b) & 3) * 0.25f; w += a * (s.model * float4(p + 0.01f * float(b) * p.yzx, 1)); }\n"
"  w.y += sin(w.x * 3.1f + s.tint.x) * 0.1f; w.w = 1; v = s.view * w; float4 r = s.proj * v; r.xy += s.tint.yz * r.w; return r; }\n"
"vertex D d1(uint i [[vertex_id]], device const packed_float3 *p [[buffer(0)]], constant S &s [[buffer(1)]]) { float4 v; return { bent(p[i], i, s, v) }; }\n"
"vertex C c1(uint i [[vertex_id]], device const packed_float3 *p [[buffer(0)]], constant S &s [[buffer(1)]]) { float4 v; C o; o.at = bent(p[i], i, s, v); o.n = normalize(cross(v.xyz, p[i]));\n"
"  o.eye = v.xyz * s.tint.w + o.at.xyz; o.c = s.tint * v.z + v * o.at.w; return o; }\n"
// a corner pushed outwards: the color shader needs the push once more, so the compiler cannot merge that product into the sum as it can in the other one
"static float4 pushed(float3 p, constant S &s, thread float3 &push, thread float4 &v) { push = p.zxy * (s.tint.x * 9.7f); float3 q = p + push; float4 w = s.model * float4(q, 1); float3 side = w.zxy * s.tint.y; w.xyz += side; push += side;\n"
"  v = s.view * w; return s.proj * v; }\n"
"vertex D d2(uint i [[vertex_id]], device const packed_float3 *p [[buffer(0)]], constant S &s [[buffer(1)]]) { float4 v; float3 u; return { pushed(p[i], s, u, v) }; }\n"
"vertex C c2(uint i [[vertex_id]], device const packed_float3 *p [[buffer(0)]], constant S &s [[buffer(1)]]) { float4 v; float3 u; C o; o.at = pushed(p[i], s, u, v); o.n = u; o.eye = v.xyz; o.c = s.tint * v.z + v; return o; }\n"
// as a game engine does it (Godot 4): the object's matrix from a list, matrices as rows, their product first, and the color shader takes that product also for normals and, for some corners, a push along the edge
"static float4x4 rows(float4x4 m) { float4x4 t = transpose(m); return transpose(float4x4(t[0], t[1], t[2], float4(0, 0, 0, 1))); }\n"
"vertex D d3(uint i [[vertex_id]], device const packed_float3 *p [[buffer(0)]], constant S &s [[buffer(1)]], device const S *all [[buffer(2)]], uint each [[instance_id]]) { float3 q = p[i] * (s.tint.xyz + 1) + s.tint.yzw;\n"
"  float4x4 mv = rows(s.view) * rows(all[each].model); q = (mv * float4(q, 1)).xyz; return { s.proj * float4(q, 1) }; }\n"
"vertex C c3(uint i [[vertex_id]], device const packed_float3 *p [[buffer(0)]], constant S &s [[buffer(1)]], device const S *all [[buffer(2)]], uint each [[instance_id]]) { C o; float3 q = p[i] * (s.tint.xyz + 1) + s.tint.yzw, n = p[i].zxy, t = p[i].yzx, b = cross(n, t);\n"
"  float4x4 view = rows(s.view), model = rows(all[each].model); float3x3 mn = float3x3(model[0].xyz, model[1].xyz, model[2].xyz); if (s.tint.w > 0.5f) mn = transpose(mn) * mn; float4x4 mv = view * model;\n"
"  float3x3 vn = float3x3(view[0].xyz, view[1].xyz, view[2].xyz) * mn; float4 side = float4(p[i], s.tint.w - 1);\n"
"  if (dot(side.xyz, side.xyz) * (s.tint.w - 0.5f) > 0) { float3 e = q - (transpose(mv) * float4(0, 0, 0, 1)).xyz; b = normalize(cross(e, side.xyz)); n = normalize(cross(side.xyz, b)); t = cross(b, n); q += b * side.w; }\n"
"  q = (mv * float4(q, 1)).xyz; n = vn * n; t = float3x3(mv[0].xyz, mv[1].xyz, mv[2].xyz) * t; b = float3x3(mv[0].xyz, mv[1].xyz, mv[2].xyz) * b;\n"
"  o.eye = q; o.n = normalize(n) + normalize(t); o.c = float4(normalize(b), 1); o.at = s.proj * float4(q, 1); return o; }\n"
// two products with one common factor: x*a + x*b may become x*(a+b), which rounds otherwise. The color shader wants x*a for itself, too
"static float4 shared(float3 p, constant S &s, thread float3 &part, thread float4 &v) { part = p * (s.tint.x * 31 + 1); float3 q = part + p * s.tint.yzw; float3 r = 1.0f - abs(q) - abs(q.yzx) * 0.3f; q += r * 0.1f; v = s.view * (s.model * float4(q, 1)); return s.proj * v; }\n"
"vertex D d4(uint i [[vertex_id]], device const packed_float3 *p [[buffer(0)]], constant S &s [[buffer(1)]]) { float4 v; float3 u; return { shared(p[i], s, u, v) }; }\n"
"vertex C c4(uint i [[vertex_id]], device const packed_float3 *p [[buffer(0)]], constant S &s [[buffer(1)]]) { float4 v; float3 u; C o; o.at = shared(p[i], s, u, v); o.n = max(u, p[i]); o.eye = abs(v.xyz) - abs(u); o.c = 1.0f - abs(v); return o; }\n"
// a sum in steps: (x*3.1 + 0.7) + x*1.3 may become x*4.4 + 0.7 where the first step is used only once. The color shader uses it twice
"static float4 steps(float3 p, constant S &s, thread float3 &part, thread float4 &v) { part = p * 0.31f + 0.07f; float3 q = part + p * 0.73f; v = s.view * (s.model * float4(q, 1)); return s.proj * v; }\n"
"vertex D d5(uint i [[vertex_id]], device const packed_float3 *p [[buffer(0)]], constant S &s [[buffer(1)]]) { float4 v; float3 u; return { steps(p[i], s, u, v) }; }\n"
"vertex C c5(uint i [[vertex_id]], device const packed_float3 *p [[buffer(0)]], constant S &s [[buffer(1)]]) { float4 v; float3 u; C o; o.at = steps(p[i], s, u, v); o.n = u; o.eye = v.xyz; o.c = s.tint * v.z + v; return o; }\n"
"fragment float4 paint(C in [[stage_in]]) { return float4(1, 0.5 + 0.0001 * in.n.x * in.eye.y * in.c.z, 0, 1); }\n";
typedef struct { float model[16], view[16], proj[16], tint[4]; } S;
static uint32_t seed = 12345; static float rnd(float a, float b) { seed = seed * 1664525u + 1013904223u; return a + (b - a) * (float)(seed >> 8) / 16777216.0f; }
static void turned(float *m, float back) { float a = rnd(0, 6.28f), b = rnd(0, 6.28f), ca = cosf(a), sa = sinf(a), cb = cosf(b), sb = sinf(b), k = rnd(0.7f, 1.4f);
    const float r[16] = {ca * k, sa * sb * k, -sa * cb * k, 0, 0, cb * k, sb * k, 0, sa * k, -ca * sb * k, ca * cb * k, 0, rnd(-1, 1), rnd(-1, 1), back + rnd(-1, 1), 1}; memcpy(m, r, sizeof r); }
int main(int argc, char **argv) { @autoreleasepool {
    const int rounds = argc > 1 ? atoi(argv[1]) : 40; const uint32_t W = 1024, H = 1024, N = 3 * 120; id<MTLDevice> dev = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [dev newCommandQueue]; int bad = 0;
    printf("%s\n", dev.name.UTF8String);
    for (int kind = 0; kind < 18; kind++) {
        const BOOL keep = kind < 12, option = kind < 6; const int way = kind % 6;   // the promise in the shader, and the program's compile option for it
        MTLCompileOptions *o = [MTLCompileOptions new]; if (keep) o.preprocessorMacros = @{@"KEEP": @1}; o.preserveInvariance = option; NSError *e = nil;
        id<MTLLibrary> lib = [dev newLibraryWithSource:kSource options:o error:&e]; if (!lib) { printf("%s\n", e.localizedDescription.UTF8String); return 1; }
        MTLRenderPipelineDescriptor *pd = [MTLRenderPipelineDescriptor new]; pd.depthAttachmentPixelFormat = MTLPixelFormatDepth32Float; pd.vertexFunction = [lib newFunctionWithName:[@"d" stringByAppendingFormat:@"%d", way]];
        id<MTLRenderPipelineState> depth = [dev newRenderPipelineStateWithDescriptor:pd error:&e]; pd.vertexFunction = [lib newFunctionWithName:[@"c" stringByAppendingFormat:@"%d", way]]; pd.fragmentFunction = [lib newFunctionWithName:@"paint"];
        pd.colorAttachments[0].pixelFormat = MTLPixelFormatRGBA8Unorm; id<MTLRenderPipelineState> color = [dev newRenderPipelineStateWithDescriptor:pd error:&e]; if (!depth || !color) { printf("%s\n", e.localizedDescription.UTF8String); return 1; }
        MTLDepthStencilDescriptor *dd = [MTLDepthStencilDescriptor new]; dd.depthWriteEnabled = YES; dd.depthCompareFunction = MTLCompareFunctionGreater; id<MTLDepthStencilState> first = [dev newDepthStencilStateWithDescriptor:dd];
        dd.depthWriteEnabled = NO; dd.depthCompareFunction = MTLCompareFunctionEqual; id<MTLDepthStencilState> equal = [dev newDepthStencilStateWithDescriptor:dd];
        MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatDepth32Float width:W height:H mipmapped:NO]; td.usage = MTLTextureUsageRenderTarget; td.storageMode = MTLStorageModePrivate;
        id<MTLTexture> z = [dev newTextureWithDescriptor:td]; td.pixelFormat = MTLPixelFormatRGBA8Unorm; td.storageMode = MTLStorageModeShared; id<MTLTexture> pic = [dev newTextureWithDescriptor:td];
        td.pixelFormat = MTLPixelFormatDepth32Float; NSMutableData *px = [NSMutableData dataWithLength:W * H * 4], *zs = [NSMutableData dataWithLength:W * H * 4]; id<MTLBuffer> zb = [dev newBufferWithLength:W * H * 4 options:MTLResourceStorageModeShared];
        size_t covered = 0, holes = 0; seed = 777 + (uint32_t)way;
        for (int r = 0; r < rounds; r++) { @autoreleasepool {
            id<MTLBuffer> p = [dev newBufferWithLength:N * 12 options:MTLResourceStorageModeShared]; for (uint32_t i = 0; i < N * 3; i++) ((float *)p.contents)[i] = rnd(-1.5f, 1.5f);
            S s; turned(s.model, 0); turned(s.view, -4); const float n = 0.05f, f = 200; const float pr[16] = {1.3f, 0, 0, 0, 0, 1.7f, 0, 0, 0, 0, n / (f - n), -1, 0, 0, n * f / (f - n), 0}; memcpy(s.proj, pr, sizeof pr);   // near is 1, far is 0
            for (int k = 0; k < 4; k++) s.tint[k] = rnd(0, 0.01f);
            id<MTLCommandBuffer> cb = [q commandBuffer]; MTLRenderPassDescriptor *rp = [MTLRenderPassDescriptor renderPassDescriptor]; rp.depthAttachment.texture = z; rp.depthAttachment.loadAction = MTLLoadActionClear;
            rp.depthAttachment.clearDepth = 0; rp.depthAttachment.storeAction = MTLStoreActionStore; id<MTLRenderCommandEncoder> en = [cb renderCommandEncoderWithDescriptor:rp];
            [en setRenderPipelineState:depth]; [en setDepthStencilState:first]; [en setVertexBuffer:p offset:0 atIndex:0]; [en setVertexBytes:&s length:sizeof s atIndex:1]; [en setVertexBytes:&s length:sizeof s atIndex:2]; [en drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:N]; [en endEncoding];
            rp.depthAttachment.loadAction = MTLLoadActionLoad; rp.colorAttachments[0].texture = pic; rp.colorAttachments[0].loadAction = MTLLoadActionClear; rp.colorAttachments[0].storeAction = MTLStoreActionStore; en = [cb renderCommandEncoderWithDescriptor:rp];
            [en setRenderPipelineState:color]; [en setDepthStencilState:equal]; [en setVertexBuffer:p offset:0 atIndex:0]; [en setVertexBytes:&s length:sizeof s atIndex:1]; [en setVertexBytes:&s length:sizeof s atIndex:2]; [en drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:N]; [en endEncoding];
            id<MTLBlitCommandEncoder> bl = [cb blitCommandEncoder]; [bl copyFromTexture:z sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0) sourceSize:MTLSizeMake(W, H, 1) toBuffer:zb destinationOffset:0 destinationBytesPerRow:W * 4 destinationBytesPerImage:W * H * 4]; [bl endEncoding];
            [cb commit]; [cb waitUntilCompleted]; if (cb.status != MTLCommandBufferStatusCompleted) { printf("%s\n", cb.error.localizedDescription.UTF8String); return 1; }
            [pic getBytes:px.mutableBytes bytesPerRow:W * 4 fromRegion:MTLRegionMake2D(0, 0, W, H) mipmapLevel:0]; const float *zv = zb.contents; const uint8_t *c = px.bytes; (void)zs;
            for (uint32_t i = 0; i < W * H; i++) if (zv[i] > 0) { covered++; if (c[i * 4] != 255) holes++; } } }
        printf("%-10s %-28s %s: %zu holes in %zu pixels\n", keep ? "promised," : "no promise,", option ? "with the compile option," : "without the option,", way == 0 ? "three matrices  " : way == 1 ? "bones and a wave" : way == 2 ? "pushed outwards " : way == 3 ? "a game engine's  " : way == 4 ? "a common factor " : "a sum in steps  ", holes, covered); if (option && holes) bad = 1; }
    return bad; } }
