// argloads [ROUNDS=400]: values that are the same for all threads, read through a pointer that lies in an argument buffer, as games through MoltenVK read nearly everything.
// Such a read belongs before the threads, once (BACKLOG 268). Here: that it gives the right value also when the pointer is empty behind a condition, when the job before has just
// written the value or the pointer, when the value is reached over three pointers, and how long a job and a drawing with many such values take.
// xcrun clang++ -arch arm64 -std=c++20 -fobjc-arc -O2 -framework Foundation -framework Metal argloads.mm -o argloads. Ends with exit 0 and "0 of N wrong".
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <algorithm>
#include <functional>
#include <vector>
static const char *kSource = R"(
#include <metal_stdlib>
using namespace metal;
struct Values { float a; float b; uint n; uint pad; float4 c[13]; };
struct Link { constant Values *v; constant Link *next; };
struct Bag { constant Values *v; device Values *w; constant Link *chain; device Values *empty; uint has; };
static float sum(float4 v) { return v.x + v.y + v.z + v.w; }
kernel void plain(constant Bag &p [[buffer(0)]], device float *o [[buffer(1)]], uint id [[thread_position_in_grid]]) { o[id] = id + p.v->a + p.v->b * sum(p.v->c[3]); }
kernel void written(constant Bag &p [[buffer(0)]], device float *o [[buffer(1)]], uint id [[thread_position_in_grid]]) { o[id] = id + p.w->a + p.w->b * sum(p.w->c[3]); }
kernel void chain(constant Bag &p [[buffer(0)]], device float *o [[buffer(1)]], uint id [[thread_position_in_grid]]) { constant Values *v = p.chain->next->next->v; o[id] = id + v->a + v->b * sum(v->c[3]); }
kernel void emptyForAll(constant Bag &p [[buffer(0)]], device float *o [[buffer(1)]], uint id [[thread_position_in_grid]]) { float r = id; if (p.has) r += p.empty->a + p.empty->b; o[id] = r + p.v->a; }
kernel void emptyForSome(constant Bag &p [[buffer(0)]], device float *o [[buffer(1)]], uint id [[thread_position_in_grid]]) { float r = id; if (id > 100000) r += p.empty->a + p.empty->b; o[id] = r + p.v->a; }
kernel void emptyInLoop(constant Bag &p [[buffer(0)]], device float *o [[buffer(1)]], uint id [[thread_position_in_grid]]) { float r = id; for (uint i = 0; i < p.has; ++i) r += p.empty->a * i; o[id] = r + p.v->a; }
kernel void inLoop(constant Bag &p [[buffer(0)]], device float *o [[buffer(1)]], uint id [[thread_position_in_grid]]) { float r = 0; for (uint i = 0; i < p.v->n + (id & 3); ++i) r += p.v->b + p.w->c[i & 7].y; o[id] = r; }
kernel void setValue(device Values *v [[buffer(0)]], constant float &a [[buffer(1)]], uint id [[thread_position_in_grid]]) { if (id == 0) v->a = a; }
struct Raw { ulong v, w, chain, empty; uint has; };
kernel void setPointer(device Raw &p [[buffer(0)]], constant ulong &to [[buffer(1)]], uint id [[thread_position_in_grid]]) { if (id == 0) p.v = to; }
struct V { float4 p [[position]]; };
vertex V corners(uint i [[vertex_id]], constant Bag &p [[buffer(0)]]) { return {float4(i == 1 ? 3 : -1, i == 2 ? 3 : -1, p.v->c[12].w * 0, 1)}; }
// thirteen values of a scene, as a game's light has them
#define LIGHT(v) float4 r = float4(at.xy, 0, 1) * 0.001f; for (int i = 0; i < 12; ++i) r += (v)->c[i] * sin((v)->a * 0.01f + i) * (v)->b; return r
fragment float4 lightPointer(float4 at [[position]], constant Bag &p [[buffer(0)]]) { LIGHT(p.v); }
fragment float4 lightDirect(float4 at [[position]], constant Values &v [[buffer(0)]]) { LIGHT(&v); }
)";
struct Values { float a, b; uint32_t n, pad; float c[13][4]; };
struct Link { uint64_t v, next; };
struct Bag { uint64_t v, w, chain, empty; uint32_t has; };
static id<MTLDevice> dev; static id<MTLCommandQueue> q; static id<MTLLibrary> lib; static int all, wrong; static const uint32_t threads = 4096;
static void result(const char *name, NSString *problem) { ++all; wrong += problem != nil; printf("%s %s%s%s\n", problem ? "WRONG" : "ok   ", name, problem ? ": " : "", problem.UTF8String ?: ""); }
static id<MTLComputePipelineState> job(NSString *name) { NSError *e = nil; id<MTLComputePipelineState> s = [dev newComputePipelineStateWithFunction:[lib newFunctionWithName:name] error:&e]; if (!s) { printf("FAILED %s: %s\n", name.UTF8String, e.localizedDescription.UTF8String); exit(2); } return s; }
int main(int argc, char **argv) { @autoreleasepool {
  const int rounds = argc > 1 ? atoi(argv[1]) : 400; NSError *e = nil; dev = MTLCreateSystemDefaultDevice(); q = [dev newCommandQueue]; lib = [dev newLibraryWithSource:@(kSource) options:nil error:&e];
  if (!lib) { printf("FAILED: %s\n", e.localizedDescription.UTF8String); return 2; }
  printf("%s\n", dev.name.UTF8String); const auto room = [](size_t n) { id<MTLBuffer> b = [dev newBufferWithLength:n options:MTLResourceStorageModeShared]; memset(b.contents, 0, n); return b; };
  id<MTLBuffer> v = room(sizeof(Values)), v2 = room(sizeof(Values)), w = room(sizeof(Values)), links = room(3 * sizeof(Link)), bag = room(256), out = room(4 * threads);
  const auto fill = [](id<MTLBuffer> b, float a) { Values *x = (Values *)b.contents; x->a = a; x->b = 0.5f; x->n = 5; for (int i = 0; i < 13; ++i) for (int k = 0; k < 4; ++k) x->c[i][k] = i + k; }; fill(v, 1000); fill(v2, 2000); fill(w, 3000);
  Link *l = (Link *)links.contents; l[0] = {v2.gpuAddress, links.gpuAddress + sizeof(Link)}; l[1] = {v2.gpuAddress, links.gpuAddress + 2 * sizeof(Link)}; l[2] = {v.gpuAddress, 0};
  Bag *p = (Bag *)bag.contents; *p = {v.gpuAddress, w.gpuAddress, links.gpuAddress, 0, 0}; const id<MTLResource> used[] = {v, v2, w, links}; const auto *const u = used;
  const auto run = [&](id<MTLComputeCommandEncoder> k, id<MTLComputePipelineState> s, id<MTLBuffer> o, size_t at) { [k setComputePipelineState:s]; [k setBuffer:bag offset:0 atIndex:0]; [k setBuffer:o offset:at atIndex:1]; for (int i = 0; i < 4; ++i) [k useResource:u[i] usage:MTLResourceUsageRead]; [k dispatchThreads:MTLSizeMake(threads, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)]; };
  const auto check = [&](const char *name, NSString *function, std::function<float(uint32_t)> want) {
    memset(out.contents, 0, out.length); id<MTLCommandBuffer> c = [q commandBuffer]; id<MTLComputeCommandEncoder> k = [c computeCommandEncoder]; run(k, job(function), out, 0); [k endEncoding]; [c commit]; [c waitUntilCompleted];
    NSString *bad = c.error.localizedDescription; const float *o = (const float *)out.contents; for (uint32_t i = 0; i < threads && !bad; ++i) if (fabsf(o[i] - want(i)) > 0.01f) bad = [NSString stringWithFormat:@"thread %u: %g, not %g", i, o[i], want(i)]; result(name, bad); };
  check("a value through a pointer", @"plain", [](uint32_t i) { return i + 1000 + 0.5f * 18; }); check("through a pointer that may be written", @"written", [](uint32_t i) { return i + 3000 + 0.5f * 18; });
  check("over three pointers", @"chain", [](uint32_t i) { return i + 1000 + 0.5f * 18; }); check("an empty pointer, not read by any thread", @"emptyForAll", [](uint32_t i) { return i + 1000.f; });
  check("an empty pointer, asked for thread by thread", @"emptyForSome", [](uint32_t i) { return i + 1000.f; }); check("an empty pointer in a loop that never runs", @"emptyInLoop", [](uint32_t i) { return i + 1000.f; });
  check("in a loop", @"inLoop", [](uint32_t i) { float r = 0; for (uint32_t k = 0; k < 5 + (i & 3); ++k) r += 0.5f + (k & 7) + 1; return r; });
  // The job before writes what is read: first the value, then the pointer. Once in one encoder, once in encoders and command buffers of their own.
  for (const bool pointer : {false, true}) for (const int apart : {0, 1, 2}) {
    id<MTLComputePipelineState> set = job(pointer ? @"setPointer" : @"setValue"), look = job(pointer ? @"plain" : @"written"); id<MTLBuffer> seen = room(4 * threads * rounds), numbers = room(8 * rounds), two[2] = {v, v2};
    id<MTLCommandBuffer> c = nil; id<MTLComputeCommandEncoder> k = nil; NSMutableArray *sent = [NSMutableArray array]; const auto end = [&](bool send) { [k endEncoding]; k = nil; if (send) { [c commit]; [sent addObject:c]; c = nil; } };
    for (int r = 0; r < rounds; ++r) { if (!c) c = [q commandBuffer]; if (!k) k = [c computeCommandEncoder]; if (pointer) ((uint64_t *)numbers.contents)[r] = two[r & 1].gpuAddress; else *(float *)((char *)numbers.contents + 8 * r) = r + 1;
      [k setComputePipelineState:set]; [k setBuffer:pointer ? bag : w offset:0 atIndex:0]; [k setBuffer:numbers offset:8 * r atIndex:1]; [k dispatchThreads:MTLSizeMake(64, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
      if (apart) { end(apart == 2); if (!c) c = [q commandBuffer]; k = [c computeCommandEncoder]; } run(k, look, seen, 4 * threads * r); if (apart || r % 20 == 19 || r == rounds - 1) end(apart == 2 || r % 20 == 19 || r == rounds - 1); }
    NSString *bad = nil; for (id<MTLCommandBuffer> b in sent) { [b waitUntilCompleted]; if (b.error) bad = b.error.localizedDescription; } int old = 0, first = -1; const float *o = (const float *)seen.contents;
    for (int r = 0; r < rounds; ++r) { const float want = (pointer ? (r & 1 ? 2000 : 1000) : r + 1) + 0.5f * 18; bool is = false; for (uint32_t i = 0; i < threads; ++i) is |= fabsf(o[r * threads + i] - i - want) > 0.01f; old += is; if (is && first < 0) first = r; }
    if (!bad && old) bad = [NSString stringWithFormat:@"%d of %d rounds read what was there before, the first is %d", old, rounds, first]; p->v = v.gpuAddress; ((Values *)w.contents)->a = 3000;
    result([[NSString stringWithFormat:@"the job before writes the %s, %s", pointer ? "pointer" : "value", apart == 0 ? "same encoder" : apart == 1 ? "another encoder" : "another command buffer"] UTF8String], bad);
  }
  // Time and picture of a drawing: 2560 x 1600, thirteen values for each pixel, through the pointer and directly bound.
  MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA16Float width:2560 height:1600 mipmapped:NO]; td.usage = MTLTextureUsageRenderTarget; td.storageMode = MTLStorageModePrivate; id<MTLTexture> t = [dev newTextureWithDescriptor:td];
  id<MTLBuffer> back[2] = {room(2560 * 1600 * 8), room(2560 * 1600 * 8)}; double best[2] = {1e9, 1e9};
  for (int way = 0; way < 2; ++way) { MTLRenderPipelineDescriptor *d = [MTLRenderPipelineDescriptor new]; d.vertexFunction = [lib newFunctionWithName:@"corners"]; d.fragmentFunction = [lib newFunctionWithName:way ? @"lightDirect" : @"lightPointer"]; d.colorAttachments[0].pixelFormat = td.pixelFormat;
    id<MTLRenderPipelineState> s = [dev newRenderPipelineStateWithDescriptor:d error:&e]; if (!s) { printf("FAILED: %s\n", e.localizedDescription.UTF8String); return 2; }
    for (int r = 0; r < 12; ++r) { MTLRenderPassDescriptor *rp = [MTLRenderPassDescriptor new]; rp.colorAttachments[0].texture = t; rp.colorAttachments[0].loadAction = MTLLoadActionDontCare; rp.colorAttachments[0].storeAction = MTLStoreActionStore; id<MTLCommandBuffer> c = [q commandBuffer];
      id<MTLRenderCommandEncoder> k = [c renderCommandEncoderWithDescriptor:rp]; [k setRenderPipelineState:s]; [k setVertexBuffer:bag offset:0 atIndex:0]; [k setFragmentBuffer:way ? v : bag offset:0 atIndex:0]; [k useResource:v usage:MTLResourceUsageRead stages:MTLRenderStageVertex | MTLRenderStageFragment];
      for (int n = 0; n < 8; ++n) [k drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3]; [k endEncoding];
      if (r == 11) { id<MTLBlitCommandEncoder> b = [c blitCommandEncoder]; [b copyFromTexture:t sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0) sourceSize:MTLSizeMake(2560, 1600, 1) toBuffer:back[way] destinationOffset:0 destinationBytesPerRow:2560 * 8 destinationBytesPerImage:2560 * 1600 * 8]; [b endEncoding]; }
      [c commit]; [c waitUntilCompleted]; if (r < 11) best[way] = std::min(best[way], (c.GPUEndTime - c.GPUStartTime) * 1000 / 8); } }
  const __fp16 *a = (const __fp16 *)back[0].contents, *b = (const __fp16 *)back[1].contents; float most = 0; for (size_t i = 0; i < 2560 * 1600 * 4; ++i) most = std::max(most, fabsf((float)a[i] - (float)b[i])); result("both ways draw the same picture", most < 0.1f && a[3] != 0 ? nil : [NSString stringWithFormat:@"off by %g", most]);
  printf("a layer of 2560 x 1600 with thirteen values: %.3f ms through the pointer, %.3f ms directly bound\n", best[0], best[1]); printf("%d of %d wrong\n", wrong, all); return wrong != 0;
}}
