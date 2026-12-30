// tools/cornertest: corners stored as whole numbers, read by the shader as float, half, int or uint. Metal and OpenGL turn them into the
// shader's kind (GL_SHORT texture places are how old programs draw their letters). Each case draws one point-sized target whose colour is
// what the shader read; the expected value is worked out here. Prints the wrong ones and "N of M wrong".
#import <Metal/Metal.h>
#include <OpenGL/OpenGL.h>
#include <OpenGL/gl.h>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <vector>

static int gWrong, gCases;
static void tell(const char *what, const char *kind, const float want[4], const float got[4], int parts) {
    ++gCases;
    bool same = true;
    for (int i = 0; i < parts; ++i) same = same && std::fabs(want[i] - got[i]) < 0.01f;
    if (same) return;
    ++gWrong;
    printf("WRONG %-22s as %-5s wanted", what, kind);
    for (int i = 0; i < parts; ++i) printf(" %g", want[i]);
    printf(", got");
    for (int i = 0; i < parts; ++i) printf(" %g", got[i]);
    printf("\n");
}

static NSString *const kSource = @"#include <metal_stdlib>\nusing namespace metal;\n"
    "struct In { KIND v [[attribute(0)]]; };\nstruct Out { float4 p [[position]]; float4 v [[flat]]; };\n"
    "vertex Out vs(In in [[stage_in]], uint i [[vertex_id]]) { float2 c = float2((i << 1) & 2, i & 2); Out o; o.p = float4(c * 2 - 1, 0, 1);\n"
    "  o.v = float4(float2(in.v), 0, 1); return o; }\n"
    "fragment float4 fs(Out in [[stage_in]]) { return in.v; }\n";

static void metal() {
    id<MTLDevice> device = MTLCreateSystemDefaultDevice();
    id<MTLCommandQueue> queue = [device newCommandQueue];
    MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA32Float width:16 height:16 mipmapped:NO];
    td.usage = MTLTextureUsageRenderTarget;
    td.storageMode = MTLStorageModeShared;
    id<MTLTexture> target = [device newTextureWithDescriptor:td];
    struct Stored { const char *name; MTLVertexFormat format; int bytes; bool sign; } stored[] = {
        {"ushort2", MTLVertexFormatUShort2, 2, false}, {"short2", MTLVertexFormatShort2, 2, true}, {"uchar2", MTLVertexFormatUChar2, 1, false},
        {"char2", MTLVertexFormatChar2, 1, true},      {"uint2", MTLVertexFormatUInt2, 4, false},  {"int2", MTLVertexFormatInt2, 4, true}};
    for (const char *kind : {"float2", "half2", "int2", "uint2"}) {
        NSError *error = nil;
        id<MTLLibrary> library = [device newLibraryWithSource:[kSource stringByReplacingOccurrencesOfString:@"KIND" withString:@(kind)] options:nil error:&error];
        if (!library) { printf("library: %s\n", error.localizedDescription.UTF8String); ++gWrong; ++gCases; continue; }
        const bool whole = kind[0] == 'i' || kind[0] == 'u';
        for (const Stored &s : stored) {
            if (whole && s.sign != (kind[0] == 'i')) continue;            // Metal has no such pair
            const int32_t a = s.sign ? -37 : 201, b = 93;
            uint8_t corners[3 * 8];
            for (int i = 0; i < 3; ++i) { memcpy(corners + i * 8, &a, s.bytes); memcpy(corners + i * 8 + s.bytes, &b, s.bytes); }
            MTLRenderPipelineDescriptor *pd = [MTLRenderPipelineDescriptor new];
            pd.vertexFunction = [library newFunctionWithName:@"vs"];
            pd.fragmentFunction = [library newFunctionWithName:@"fs"];
            pd.colorAttachments[0].pixelFormat = MTLPixelFormatRGBA32Float;
            pd.vertexDescriptor = [MTLVertexDescriptor vertexDescriptor];
            pd.vertexDescriptor.attributes[0].format = s.format;
            pd.vertexDescriptor.attributes[0].bufferIndex = 1;
            pd.vertexDescriptor.layouts[1].stride = 8;
            id<MTLRenderPipelineState> state = [device newRenderPipelineStateWithDescriptor:pd error:&error];
            if (!state) { printf("not possible: %s as %s: %s\n", s.name, kind, error.localizedDescription.UTF8String); continue; }
            MTLRenderPassDescriptor *rp = [MTLRenderPassDescriptor renderPassDescriptor];
            rp.colorAttachments[0].texture = target;
            rp.colorAttachments[0].loadAction = MTLLoadActionClear;
            rp.colorAttachments[0].storeAction = MTLStoreActionStore;
            id<MTLCommandBuffer> cb = [queue commandBuffer];
            id<MTLRenderCommandEncoder> enc = [cb renderCommandEncoderWithDescriptor:rp];
            [enc setRenderPipelineState:state];
            [enc setVertexBytes:corners length:sizeof corners atIndex:1];
            [enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
            [enc endEncoding];
            [cb commit];
            [cb waitUntilCompleted];
            float got[4] = {};
            [target getBytes:got bytesPerRow:16 * 16 fromRegion:MTLRegionMake2D(5, 5, 1, 1) mipmapLevel:0];
            const float want[4] = {float(a), float(b), 0, 1};
            tell(s.name, kind, want, got, 4);
        }
    }
}

// The old way: the fixed pipeline reads the texture place, a texture of 256 colours says which one it was.
static void opengl() {
    CGLPixelFormatAttribute want[] = {kCGLPFAAccelerated, kCGLPFAColorSize, (CGLPixelFormatAttribute)24, (CGLPixelFormatAttribute)0};
    CGLPixelFormatObj format = nullptr;
    GLint n = 0;
    CGLContextObj context = nullptr;
    if (CGLChoosePixelFormat(want, &format, &n) || !format || CGLCreateContext(format, nullptr, &context)) { printf("no OpenGL\n"); return; }
    CGLSetCurrentContext(context);
    GLuint target = 0, buffer = 0, texture = 0;
    glGenTextures(1, &target);
    glBindTexture(GL_TEXTURE_2D, target);
    glTexImage2D(GL_TEXTURE_2D, 0, GL_RGBA8, 64, 64, 0, GL_RGBA, GL_UNSIGNED_BYTE, nullptr);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_NEAREST);
    glGenFramebuffersEXT(1, &buffer);
    glBindFramebufferEXT(GL_FRAMEBUFFER_EXT, buffer);
    glFramebufferTexture2DEXT(GL_FRAMEBUFFER_EXT, GL_COLOR_ATTACHMENT0_EXT, GL_TEXTURE_2D, target, 0);
    glViewport(0, 0, 64, 64);
    std::vector<uint8_t> texels(256 * 256 * 4);
    for (int y = 0; y < 256; ++y) for (int x = 0; x < 256; ++x) {
        uint8_t *t = &texels[size_t(y * 256 + x) * 4];
        t[0] = uint8_t(x); t[1] = uint8_t(y); t[2] = 7; t[3] = 255;
    }
    glGenTextures(1, &texture);
    glBindTexture(GL_TEXTURE_2D, texture);
    glTexImage2D(GL_TEXTURE_2D, 0, GL_RGBA8, 256, 256, 0, GL_RGBA, GL_UNSIGNED_BYTE, texels.data());
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_NEAREST);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_NEAREST);
    glEnable(GL_TEXTURE_2D);
    glMatrixMode(GL_TEXTURE);
    glLoadIdentity();
    glScalef(1 / 256.f, 1 / 256.f, 1);                                   // texture places in texels, as programs with a page of letters do it
    glMatrixMode(GL_PROJECTION);
    glLoadIdentity();
    glOrtho(0, 64, 0, 64, -1, 1);
    glMatrixMode(GL_MODELVIEW);
    glLoadIdentity();
    glEnableClientState(GL_VERTEX_ARRAY);
    glEnableClientState(GL_TEXTURE_COORD_ARRAY);
    const GLshort place[] = {0, 0, 64, 0, 64, 64, 0, 64};
    const GLfloat placeF[] = {0, 0, 64, 0, 64, 64, 0, 64};
    const GLint placeI[] = {0, 0, 64, 0, 64, 64, 0, 64};
    const GLshort letter[] = {80, 32, 144, 32, 144, 96, 80, 96};
    const GLfloat letterF[] = {80, 32, 144, 32, 144, 96, 80, 96};
    const GLint letterI[] = {80, 32, 144, 32, 144, 96, 80, 96};
    struct Way { const char *name; GLenum place; const void *at; GLenum letter; const void *from; } ways[] = {
        {"GL float, float", GL_FLOAT, placeF, GL_FLOAT, letterF}, {"GL short, float", GL_SHORT, place, GL_FLOAT, letterF},
        {"GL float, short", GL_FLOAT, placeF, GL_SHORT, letter},  {"GL short, short", GL_SHORT, place, GL_SHORT, letter},
        {"GL int, int", GL_INT, placeI, GL_INT, letterI}};
    for (const Way &w : ways) {
        glClearColor(1, 0, 1, 1);
        glClear(GL_COLOR_BUFFER_BIT);
        glVertexPointer(2, w.place, 0, w.at);
        glTexCoordPointer(2, w.letter, 0, w.from);
        glDrawArrays(GL_QUADS, 0, 4);
        uint8_t p[4] = {};
        glReadPixels(20, 10, 1, 1, GL_RGBA, GL_UNSIGNED_BYTE, p);
        const float expected[4] = {100, 42, 7, 255}, got[4] = {float(p[0]), float(p[1]), float(p[2]), float(p[3])};
        tell(w.name, "place", expected, got, 4);
    }
    if (const GLenum e = glGetError()) printf("OpenGL error 0x%x\n", e);
}

int main() {
    @autoreleasepool {
        metal();
        opengl();
        printf("%d of %d wrong\n", gWrong, gCases);
    }
    return gWrong != 0;
}
