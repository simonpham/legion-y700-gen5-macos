// mfxtest OUT.raw [W H]: MetalFX's two upscalers (spatial, temporal) on a made-up scene that moves, twice as wide and high as what is drawn. Writes the pictures, so that
// those of the tablet can be compared with a Mac's (mfxtest compare A.raw B.raw). Says how long the graphics chip took for each.
// mfxtest truth OUT.raw [W H]: the same three pictures drawn in full size, nothing enlarged. Two ways through MetalFX never give equal pictures: compare each with this.
// MetalFX picks its shaders by what the device says of itself. ANSWER=own (without it): as the device is. ANSWER=ours: as our driver answers (Mac2, no Apple family).
// ANSWER=7: as an Apple7, which is what games expect of a Mac. On this Mac "ours" makes the temporal picture black: that way through MetalFX was for AMD's chips, and its
// shader reads beyond its own memory (MTL_SHADER_VALIDATION=1 says so). So the question for the tablet is how "7" does there.
//   clang -fobjc-arc -O2 mfxtest.m -framework Foundation -framework Metal -framework MetalFX -o mfxtest
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <MetalFX/MetalFX.h>
#include <math.h>

static id<MTLDevice> real;
static int answer;                                             // 0 as it is, 2 as ours, 7 as an Apple7
@interface LikeOurs : NSProxy @end
@implementation LikeOurs
- (NSMethodSignature *)methodSignatureForSelector:(SEL)s { return [(id)real methodSignatureForSelector:s]; }
- (void)forwardInvocation:(NSInvocation *)i { [i invokeWithTarget:real]; }
- (BOOL)supportsFamily:(MTLGPUFamily)f { return f == 2002 || (f >= 3001 && f <= 3003) || (answer == 7 && f >= 1001 && f <= 1007); }
- (BOOL)respondsToSelector:(SEL)s { return [(id)real respondsToSelector:s]; }
- (BOOL)conformsToProtocol:(Protocol *)p { return [(id)real conformsToProtocol:p]; }
- (BOOL)isKindOfClass:(Class)c { return [(id)real isKindOfClass:c]; }
- (Class)class { return [(id)real class]; }
@end

static NSString *const source = @R"(
#include <metal_stdlib>
using namespace metal;
struct S { float2 size, jitter; float time, before; };
// rings that run outwards, thin lines, a disc that moves sideways in front of them, letters of blocks
static float4 scene(float2 p, float t, thread float &depth, thread bool &moves) {
  float2 q = p - 0.5f; float r = length(q * float2(1.6f, 1)); float3 c = 0.5f + 0.5f * cos(float3(0, 2, 4) + r * 90 );
  c = mix(c, float3(0.05f), step(0.97f, fract(p.x * 40 + p.y * 13)));
  depth = 0.3f; moves = false;
  float2 m = p - float2(0.2f + t, 0.55f); if (length(m * float2(1.6f, 1)) < 0.16f) { c = float3(1, 0.6f, 0.1f) * (0.4f + 0.6f * step(0.5f, fract(m.x * 30)) * step(0.5f, fract(m.y * 30))); depth = 0.8f; moves = true; }
  if (p.y > 0.86f) { uint2 k = uint2(p * float2(96, 60)); c = ((k.x * 2654435761u ^ k.y * 40503u) >> 13 & 1) ? float3(1) : float3(0); depth = 0.9f; }
  return float4(c * (1 + 2 * step(0.995f, c.r)), 1);
}
kernel void draw(texture2d<float, access::write> color [[texture(0)]], texture2d<float, access::write> motion [[texture(1)]], texture2d<float, access::write> depthOut [[texture(2)]],
                 constant S &s [[buffer(0)]], uint2 at [[thread_position_in_grid]]) {
  float d; bool moves; float2 p = (float2(at) + 0.5f + s.jitter) / s.size; float4 c = scene(p, s.time, d, moves);
  color.write(c, at); motion.write(float4(moves ? float2((s.before - s.time), 0) * s.size : float2(0), 0, 0), at); depthOut.write(d, at);
}
)";
struct S { float size[2], jitter[2], time, before; };

static id<MTLTexture> texture(MTLPixelFormat f, NSUInteger w, NSUInteger h, MTLTextureUsage u) {
  MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:f width:w height:h mipmapped:NO]; d.usage = u; d.storageMode = MTLStorageModePrivate; return [real newTextureWithDescriptor:d];
}
static float half(uint16_t h) { const int e = h >> 10 & 31, m = h & 1023; const float v = e ? ldexpf(1024 + m, e - 25) : ldexpf(m, -24); return h >> 15 ? -v : v; }

static int compare(const char *a, const char *b) {
  NSData *x = [NSData dataWithContentsOfFile:@(a)], *y = [NSData dataWithContentsOfFile:@(b)];
  if (!x || x.length != y.length) { printf("FAILED: two files of one size are needed\n"); return 2; }
  const uint32_t *head = x.bytes; if (memcmp(head, y.bytes, 16)) { printf("FAILED: other sizes\n"); return 2; }
  const NSUInteger w = head[1], h = head[2], n = head[3]; const uint16_t *p = (const uint16_t *)(head + 4), *q = (const uint16_t *)((const uint32_t *)y.bytes + 4); int bad = 0;
  for (NSUInteger k = 0; k < n; ++k) {
    double sum = 0, worst = 0; NSUInteger far = 0, strange = 0;
    for (NSUInteger i = 0; i < w * h; ++i, p += 4, q += 4) for (int c = 0; c < 3; ++c) { const double s = half(p[c]), t = half(q[c]); if (isnan(s) != isnan(t) || isinf(s) != isinf(t) || isnan(t)) { ++strange; continue; } const double d = fabs(s - t); sum += d * d; if (d > worst) worst = d; far += d > 0.1; }
    const double db = sum > 0 ? -10 * log10(sum / (w * h * 3)) : 99; const int ok = db > 38 && !strange; bad |= !ok;
    printf("%s picture %lu: %.1f dB, largest difference %.3f, %lu values of %lu off by more than a tenth, %lu no numbers\n", ok ? "ok    " : "FAILED", (unsigned long)k, db, worst, (unsigned long)far, (unsigned long)(w * h * 3), (unsigned long)strange);
  }
  return bad;
}

int main(int n, char **word) { @autoreleasepool {
  if (n == 4 && !strcmp(word[1], "compare")) return compare(word[2], word[3]);
  const int truth = n > 2 && !strcmp(word[1], "truth"); if (truth) { --n; ++word; }
  if (n < 2) return 2;
  real = MTLCreateSystemDefaultDevice();
  const char *as = getenv("ANSWER") ?: "own"; answer = !strcmp(as, "ours") ? 2 : atoi(as); id<MTLDevice> d = answer ? (id)[LikeOurs alloc] : real;
  const NSUInteger w = n > 3 ? atoi(word[2]) : 760, h = n > 3 ? atoi(word[3]) : 476, W = 2 * w, H = 2 * h;
  printf("%s, answers: %s: %lu x %lu to %lu x %lu; spatial %d, temporal %d, frame interpolation %d\n", real.name.UTF8String, as, (unsigned long)w, (unsigned long)h, (unsigned long)W, (unsigned long)H,
         [MTLFXSpatialScalerDescriptor supportsDevice:d], [MTLFXTemporalScalerDescriptor supportsDevice:d], [MTLFXFrameInterpolatorDescriptor supportsDevice:d]);
  NSError *e = nil; id<MTLLibrary> l = [real newLibraryWithSource:source options:nil error:&e]; if (!l) { printf("FAILED: %s\n", e.description.UTF8String); return 1; }
  id<MTLComputePipelineState> draw = [real newComputePipelineStateWithFunction:[l newFunctionWithName:@"draw"] error:&e]; if (!draw) { printf("FAILED: %s\n", e.description.UTF8String); return 1; }
  if (truth) {
    id<MTLTexture> t[3]; for (int i = 0; i < 3; ++i) t[i] = texture(MTLPixelFormatRGBA16Float, W, H, MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite);
    id<MTLBuffer> back = [real newBufferWithLength:W * H * 8 options:MTLResourceStorageModeShared]; id<MTLCommandQueue> q = [real newCommandQueue];
    NSMutableData *file = [NSMutableData data]; const uint32_t head[4] = {0x5846464d, (uint32_t)W, (uint32_t)H, 3}; [file appendBytes:head length:16];
    for (int i = 0; i < 3; ++i) { const int f = i ? 23 : 0; const struct S s = {{W, H}, {0, 0}, 0.02f * f, 0.02f * (f - (f > 0))};
      id<MTLCommandBuffer> c = [q commandBuffer]; id<MTLComputeCommandEncoder> k = [c computeCommandEncoder]; [k setComputePipelineState:draw]; for (int j = 0; j < 3; ++j) [k setTexture:t[j] atIndex:j]; [k setBytes:&s length:sizeof s atIndex:0];
      [k dispatchThreads:MTLSizeMake(W, H, 1) threadsPerThreadgroup:MTLSizeMake(8, 8, 1)]; [k endEncoding]; id<MTLBlitCommandEncoder> b = [c blitCommandEncoder];
      [b copyFromTexture:t[0] sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0) sourceSize:MTLSizeMake(W, H, 1) toBuffer:back destinationOffset:0 destinationBytesPerRow:W * 8 destinationBytesPerImage:W * 8 * H]; [b endEncoding];
      [c commit]; [c waitUntilCompleted]; if (c.error) return 1; [file appendBytes:back.contents length:W * H * 8]; }
    [file writeToFile:@(word[1]) atomically:YES]; printf("the scene in full size: %lu x %lu\n", (unsigned long)W, (unsigned long)H); return 0;
  }
  const MTLTextureUsage all = MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite | MTLTextureUsageRenderTarget;
  id<MTLTexture> color = texture(MTLPixelFormatRGBA16Float, w, h, all), motion = texture(MTLPixelFormatRG16Float, w, h, all), depthColor = texture(MTLPixelFormatR32Float, w, h, all),
                 depth = texture(MTLPixelFormatDepth32Float, w, h, MTLTextureUsageShaderRead | MTLTextureUsageRenderTarget), out = texture(MTLPixelFormatRGBA16Float, W, H, all);
  id<MTLBuffer> between = [real newBufferWithLength:((w * 4 + 255) & ~255ul) * h options:MTLResourceStorageModePrivate], back = [real newBufferWithLength:W * H * 8 options:MTLResourceStorageModeShared];
  id<MTLCommandQueue> queue = [real newCommandQueue];
  MTLFXSpatialScalerDescriptor *sd = [MTLFXSpatialScalerDescriptor new]; sd.colorTextureFormat = sd.outputTextureFormat = MTLPixelFormatRGBA16Float; sd.inputWidth = w; sd.inputHeight = h; sd.outputWidth = W; sd.outputHeight = H; sd.colorProcessingMode = MTLFXSpatialScalerColorProcessingModePerceptual;
  id<MTLFXSpatialScaler> spatial = [sd newSpatialScalerWithDevice:d];
  MTLFXTemporalScalerDescriptor *td = [MTLFXTemporalScalerDescriptor new]; td.colorTextureFormat = td.outputTextureFormat = MTLPixelFormatRGBA16Float; td.depthTextureFormat = MTLPixelFormatDepth32Float; td.motionTextureFormat = MTLPixelFormatRG16Float; td.inputWidth = w; td.inputHeight = h; td.outputWidth = W; td.outputHeight = H;
  id<MTLFXTemporalScaler> temporal = [td newTemporalScalerWithDevice:d];
  if (!spatial || !temporal) { printf("FAILED: %s\n", !spatial ? "no spatial scaler" : "no temporal scaler"); return 1; }
  NSMutableData *file = [NSMutableData data]; const uint32_t head[4] = {0x5846464d, (uint32_t)W, (uint32_t)H, 3}; [file appendBytes:head length:16];
  double took[2] = {1e9, 1e9}; int bad = 0;
  for (int f = 0; f < 24; ++f) {
    // Halton 2, 3: where in its own pixel each frame looks
    float j[2]; for (int a = 0; a < 2; ++a) { const int base = 2 + a; float v = 0, s = 1; for (int i = f % 8 + 1; i; i /= base) { s /= base; v += s * (i % base); } j[a] = v - 0.5f; }
    const struct S s = {{w, h}, {j[0], j[1]}, 0.02f * f, 0.02f * (f - (f > 0))};
    id<MTLCommandBuffer> c = [queue commandBuffer]; id<MTLComputeCommandEncoder> k = [c computeCommandEncoder];
    [k setComputePipelineState:draw]; [k setTexture:color atIndex:0]; [k setTexture:motion atIndex:1]; [k setTexture:depthColor atIndex:2]; [k setBytes:&s length:sizeof s atIndex:0];
    [k dispatchThreads:MTLSizeMake(w, h, 1) threadsPerThreadgroup:MTLSizeMake(8, 8, 1)]; [k endEncoding];
    const NSUInteger row = (w * 4 + 255) & ~255ul; id<MTLBlitCommandEncoder> b = [c blitCommandEncoder];
    [b copyFromTexture:depthColor sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0) sourceSize:MTLSizeMake(w, h, 1) toBuffer:between destinationOffset:0 destinationBytesPerRow:row destinationBytesPerImage:row * h];
    [b copyFromBuffer:between sourceOffset:0 sourceBytesPerRow:row sourceBytesPerImage:row * h sourceSize:MTLSizeMake(w, h, 1) toTexture:depth destinationSlice:0 destinationLevel:0 destinationOrigin:MTLOriginMake(0, 0, 0)]; [b endEncoding];
    [c commit]; [c waitUntilCompleted]; if (c.error) { printf("FAILED drawing frame %d: %s\n", f, c.error.description.UTF8String); return 1; }
    for (int what = 0; what < 2; ++what) {
      if (!what && f != 23) continue;                         // the spatial one sees one frame only: the last
      c = [queue commandBuffer];
      if (!what) { spatial.colorTexture = color; spatial.outputTexture = out; spatial.inputContentWidth = w; spatial.inputContentHeight = h; [spatial encodeToCommandBuffer:c]; }
      else { temporal.colorTexture = color; temporal.depthTexture = depth; temporal.motionTexture = motion; temporal.outputTexture = out; temporal.jitterOffsetX = -j[0]; temporal.jitterOffsetY = -j[1]; temporal.motionVectorScaleX = temporal.motionVectorScaleY = 1;
             temporal.inputContentWidth = w; temporal.inputContentHeight = h; temporal.reset = f == 0; temporal.depthReversed = YES; [temporal encodeToCommandBuffer:c]; }
      [c commit]; [c waitUntilCompleted]; if (c.error) { printf("FAILED %s, frame %d: %s\n", what ? "temporal" : "spatial", f, c.error.description.UTF8String); return 1; }
      const double ms = (c.GPUEndTime - c.GPUStartTime) * 1e3; if (ms < took[what]) took[what] = ms;
      if (f != 23 && !(what && f == 0)) continue;
      c = [queue commandBuffer]; b = [c blitCommandEncoder];
      [b copyFromTexture:out sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0) sourceSize:MTLSizeMake(W, H, 1) toBuffer:back destinationOffset:0 destinationBytesPerRow:W * 8 destinationBytesPerImage:W * 8 * H]; [b endEncoding]; [c commit]; [c waitUntilCompleted];
      const uint16_t *p = back.contents; double mean = 0; for (NSUInteger i = 0; i < W * H; i += 7) mean += half(p[4 * i]); mean /= (double)(W * H / 7);
      printf("%s, frame %d: mean red %.4f\n", what ? "temporal" : "spatial", f, mean); if (!(mean > 0.2 && mean < 1.2)) { printf("FAILED: nothing like the scene\n"); bad = 1; }
      [file appendBytes:p length:W * H * 8];
    }
  }
  printf("graphics chip: spatial %.2f ms, temporal %.2f ms\n", took[0], took[1]);
  [file writeToFile:@(word[1]) atomically:YES]; return bad;
} }
