// tools/sharedatomics: many threads, one number in memory. The compiler lets a thread group add up first and go to memory once; every thread still has to get a value back
// as if they had come one after the other. For each kind of atomic, with the same or a number of its own, in every thread or some, in a loop, in threadgroup memory and
// from a fragment program: is the sum right, and are the values handed out those of some order (for a counter: every place exactly once)?
//   sharedatomics [PART]     a line for each wrong case, then how many
// clang++ -std=c++20 -O1 -fobjc-arc -arch arm64e -mmacosx-version-min=26.0 -framework Foundation -framework Metal -o sharedatomics sharedatomics.mm && codesign -s - -f sharedatomics
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <algorithm>
#include <cmath>
#include <string>
#include <vector>
static id<MTLDevice> dev; static id<MTLCommandQueue> queue; static int all, bad; static const char *part = "";
static void say(const std::string &name, const std::string &what) { ++all; if (!what.empty()) { ++bad; printf("%s: %s\n", name.c_str(), what.c_str()); } }
static id<MTLLibrary> build(const std::string &name, const std::string &s)
{
    NSError *e = nil; id<MTLLibrary> l = [dev newLibraryWithSource:@(s.c_str()) options:nil error:&e]; if (!l) say(name, e.localizedDescription.UTF8String); return l;
}
int main(int argc, char **argv)
{
    @autoreleasepool {
        dev = MTLCreateSystemDefaultDevice(); queue = [dev newCommandQueue]; if (argc > 1) part = argv[1]; const uint32_t threads = 65536 + 77;
        const std::string head = "#include <metal_stdlib>\nusing namespace metal;\n";
        id<MTLBuffer> sum = [dev newBufferWithLength:4096 options:0], out = [dev newBufferWithLength:threads * 8 options:0];
        const auto run = [&](id<MTLLibrary> l, uint32_t n, uint32_t first, std::string &wrong) {
            NSError *e = nil; id<MTLComputePipelineState> p = [dev newComputePipelineStateWithFunction:[l newFunctionWithName:@"k"] error:&e]; if (!p) { wrong = e.localizedDescription.UTF8String; return false; }
            for (uint32_t i = 0; i < 1024; ++i) ((uint32_t *)sum.contents)[i] = first; memset(out.contents, 0xff, out.length);
            id<MTLCommandBuffer> cb = [queue commandBuffer]; id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder]; [enc setComputePipelineState:p]; [enc setBuffer:sum offset:0 atIndex:0]; [enc setBuffer:out offset:0 atIndex:1];
            [enc dispatchThreads:MTLSizeMake(n, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)]; [enc endEncoding]; [cb commit]; [cb waitUntilCompleted];
            if (cb.error) { wrong = cb.error.localizedDescription.UTF8String; return false; } return true;
        };
        // Whole numbers: what is added or compared, by the thread's number i.
        const struct { const char *op, *number; uint32_t (*value)(uint32_t); } numbers[] = {{"add", "1", [](uint32_t) { return 1u; }}, {"add", "3", [](uint32_t) { return 3u; }}, {"add", "(i & 7)", [](uint32_t i) { return i & 7; }},
            {"add", "(i * 2654435761u)", [](uint32_t i) { return i * 2654435761u; }}, {"sub", "(i & 7)", [](uint32_t i) { return i & 7; }}, {"max", "(i * 2654435761u)", [](uint32_t i) { return i * 2654435761u; }},
            {"min", "(i * 2654435761u)", [](uint32_t i) { return i * 2654435761u; }}, {"or", "(1u << (i % 31))", [](uint32_t i) { return 1u << (i % 31); }}, {"and", "~(1u << (i % 31))", [](uint32_t i) { return ~(1u << (i % 31)); }},
            {"xor", "(i * 2654435761u)", [](uint32_t i) { return i * 2654435761u; }}, {"exchange", "(i | 0x80000000u)", [](uint32_t i) { return i | 0x80000000u; }}};
        const struct { const char *name, *test; bool (*who)(uint32_t); } groups[] = {{"every thread", "", [](uint32_t) { return true; }}, {"two of three", "if (i % 3) ", [](uint32_t i) { return i % 3 != 0; }},
            {"one of a hundred", "if (i % 100 == 5) ", [](uint32_t i) { return i % 100 == 5; }}, {"the first half", "if (i < 32768) ", [](uint32_t i) { return i < 32768; }}};
        for (auto &op : numbers) for (auto &g : groups) for (int back = 0; back < 2; ++back) for (int places = 1; places <= 7; places += 6) @autoreleasepool {
            const std::string o = op.op, name = o + " " + op.number + ", " + g.name + (back ? ", value wanted" : "") + (places > 1 ? ", seven places" : ""); if (name.find(part) == std::string::npos) continue;
            const bool ex = o == "exchange"; const uint32_t first = o == "and" ? ~0u : o == "min" ? 0xfffffff0u : 0; const std::string call = "atomic_" + std::string(ex ? "" : "fetch_") + o + "_explicit(a" + (places > 1 ? " + i % 7" : "") + ", " + op.number + ", memory_order_relaxed)";
            id<MTLLibrary> l = build(name, head + "kernel void k(device atomic_uint *a [[buffer(0)]], device uint *o [[buffer(1)]], uint i [[thread_position_in_grid]]) { " + g.test + (back ? "o[i] = " : "") + call + "; }\n"); if (!l) continue;
            std::string wrong; if (!run(l, threads, first, wrong)) { say(name, wrong); continue; }
            for (int place = 0; place < places && wrong.empty(); ++place) {
                uint32_t want = first; std::vector<std::pair<uint32_t, uint32_t>> got; const uint32_t end = ((uint32_t *)sum.contents)[place];      // value got back, own number
                for (uint32_t i = 0; i < threads; ++i) if (g.who(i) && (places == 1 || i % 7 == uint32_t(place))) {
                    const uint32_t v = op.value(i); got.push_back({((uint32_t *)out.contents)[i], v});
                    want = o == "add" ? want + v : o == "sub" ? want - v : o == "max" ? std::max(want, v) : o == "min" ? std::min(want, v) : o == "or" ? want | v : o == "and" ? want & v : o == "xor" ? want ^ v : want;
                }
                char text[200]; if (!ex && end != want) { snprintf(text, sizeof text, "%08x in the end, not %08x", end, want); wrong = text; break; }
                if (!back) { if (ex && std::none_of(got.begin(), got.end(), [&](auto &x) { return x.second == end; })) wrong = "nobody's number in the end"; continue; }
                // Is there an order in which they came? Adding small numbers, or/and, min/max: sorted by what they got, each step has to follow. Adding large ones, xor, exchange: a chain from value to value.
                const bool steps = (o == "add" && std::string(op.number).size() < 8) || o == "max" || o == "or"; uint64_t at = first; size_t n = 0;
                if (steps) {
                    std::stable_sort(got.begin(), got.end(), [&](auto &x, auto &y) { return x.first != y.first ? x.first < y.first : o == "add" ? x.second < y.second : false; });
                    if (o == "add") { for (; n < got.size(); ++n) { if (got[n].first != uint32_t(at)) break; at += got[n].second; } }
                    else { n = got.size(); for (size_t k = 0; k < got.size(); ++k) { uint32_t to = o == "max" ? std::max(got[k].first, got[k].second) : got[k].first | got[k].second; if (to != end && !std::binary_search(got.begin(), got.end(), std::make_pair(to, 0u), [](auto &x, auto &y) { return x.first < y.first; })) { n = k; break; } } }
                } else {
                    std::vector<uint32_t> before, after{first}; for (auto &x : got) { before.push_back(x.first); after.push_back(o == "add" ? x.first + x.second : o == "sub" ? x.first - x.second : o == "min" ? std::min(x.first, x.second) : o == "and" ? x.first & x.second : o == "xor" ? x.first ^ x.second : x.second); }
                    before.push_back(end); std::sort(before.begin(), before.end()); std::sort(after.begin(), after.end());       // what one leaves, the next one finds
                    if (o == "min" || o == "and") { before.erase(std::unique(before.begin(), before.end()), before.end()); after.erase(std::unique(after.begin(), after.end()), after.end()); }
                    n = before == after ? got.size() : std::mismatch(before.begin(), before.end(), after.begin(), after.end()).first - before.begin();
                }
                if (n < got.size()) { snprintf(text, sizeof text, "no order gives these values: at %zu of %zu, got %08x with %08x", n, got.size(), got[n].first, got[n].second); wrong = text; }
            }
            say(name, wrong);
        }
        // In a loop, in threadgroup memory, for floats, and for a list whose places a fragment program takes.
        if (!*part) {
            std::string wrong; id<MTLLibrary> l = build("loop", head + "kernel void k(device atomic_uint *a [[buffer(0)]], device uint *o [[buffer(1)]], uint i [[thread_position_in_grid]]) { for (uint n = 0; n < (i & 15); ++n) { if ((i + n) % 5 == 0) continue; atomic_fetch_add_explicit(a + (n & 1), n + 1, memory_order_relaxed); } }\n");
            uint32_t want[2] = {}; for (uint32_t i = 0; i < threads; ++i) for (uint32_t n = 0; n < (i & 15); ++n) if ((i + n) % 5) want[n & 1] += n + 1;
            if (l && run(l, threads, 0, wrong) && memcmp(want, sum.contents, 8)) wrong = "a wrong sum"; say("loop", wrong); wrong.clear();
            l = build("group", head + "kernel void k(device atomic_uint *a [[buffer(0)]], device uint *o [[buffer(1)]], threadgroup atomic_uint *t [[threadgroup(0)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint n [[threads_per_threadgroup]]) { atomic_store_explicit(t + (l & 1), 0, memory_order_relaxed); "
                      "threadgroup_barrier(mem_flags::mem_threadgroup); uint x = atomic_fetch_add_explicit(t, 1, memory_order_relaxed); atomic_fetch_max_explicit(t + 1, i, memory_order_relaxed); threadgroup_barrier(mem_flags::mem_threadgroup); o[i] = x; "
                      "if (atomic_load_explicit(t, memory_order_relaxed) != 256 && i < 65536) atomic_fetch_add_explicit(a, 1, memory_order_relaxed); if (atomic_load_explicit(t + 1, memory_order_relaxed) != (i | 255) && i < 65536) atomic_fetch_add_explicit(a + 1, 1, memory_order_relaxed); }\n");
            if (l) {
                NSError *e = nil; id<MTLComputePipelineState> p = [dev newComputePipelineStateWithFunction:[l newFunctionWithName:@"k"] error:&e]; memset(sum.contents, 0, 64); id<MTLCommandBuffer> cb = [queue commandBuffer]; id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
                [enc setComputePipelineState:p]; [enc setBuffer:sum offset:0 atIndex:0]; [enc setBuffer:out offset:0 atIndex:1]; [enc setThreadgroupMemoryLength:16 atIndex:0]; [enc dispatchThreads:MTLSizeMake(threads, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)]; [enc endEncoding]; [cb commit]; [cb waitUntilCompleted];
                if (((uint32_t *)sum.contents)[0] | ((uint32_t *)sum.contents)[1]) wrong = "a wrong sum in threadgroup memory";
                for (uint32_t g = 0; g < 256 && wrong.empty(); ++g) { std::vector<bool> seen(256); for (uint32_t i = 0; i < 256; ++i) { uint32_t v = ((uint32_t *)out.contents)[g * 256 + i]; if (v > 255 || seen[v]) wrong = "a place given out twice"; else seen[v] = true; } }
            }
            say("group", wrong); wrong.clear();
            l = build("floats", head + "kernel void k(device atomic_float *a [[buffer(0)]], device uint *o [[buffer(1)]], uint i [[thread_position_in_grid]]) { atomic_fetch_add_explicit(a, 0.5f, memory_order_relaxed); atomic_fetch_add_explicit(a + 1, float(i & 3), memory_order_relaxed); }\n");
            if (l && run(l, 8192, 0, wrong) && (((float *)sum.contents)[0] != 4096 || ((float *)sum.contents)[1] != 12288)) wrong = "a wrong sum"; say("floats", wrong); wrong.clear();
            l = build("fragments", head + "struct V { float4 at [[position]]; };\nvertex V v(uint n [[vertex_id]]) { return {float4(n == 1 ? 3 : -1, n == 2 ? 3 : -1, 0, 1)}; }\nfragment float4 f(V in [[stage_in]], device atomic_uint *a [[buffer(0)]], device uint *o [[buffer(1)]]) "
                      "{ if (length(in.at.xy - 100.0f) > 90) discard_fragment(); uint n = atomic_fetch_add_explicit(a, 1, memory_order_relaxed); if (n < 65536) o[n] = uint(in.at.x) | uint(in.at.y) << 16; return 1; }\n");
            if (l) {
                MTLRenderPipelineDescriptor *d = [MTLRenderPipelineDescriptor new]; d.vertexFunction = [l newFunctionWithName:@"v"]; d.fragmentFunction = [l newFunctionWithName:@"f"]; d.colorAttachments[0].pixelFormat = MTLPixelFormatRGBA8Unorm; NSError *e = nil; id<MTLRenderPipelineState> p = [dev newRenderPipelineStateWithDescriptor:d error:&e];
                MTLTextureDescriptor *t = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:200 height:200 mipmapped:NO]; t.usage = MTLTextureUsageRenderTarget; t.storageMode = MTLStorageModePrivate; MTLRenderPassDescriptor *r = [MTLRenderPassDescriptor new];
                r.colorAttachments[0].texture = [dev newTextureWithDescriptor:t]; r.colorAttachments[0].loadAction = MTLLoadActionClear; r.colorAttachments[0].storeAction = MTLStoreActionStore; memset(sum.contents, 0, 64); memset(out.contents, 0xff, out.length);
                id<MTLCommandBuffer> cb = [queue commandBuffer]; id<MTLRenderCommandEncoder> enc = [cb renderCommandEncoderWithDescriptor:r]; [enc setRenderPipelineState:p]; [enc setFragmentBuffer:sum offset:0 atIndex:0]; [enc setFragmentBuffer:out offset:0 atIndex:1]; [enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3]; [enc endEncoding]; [cb commit]; [cb waitUntilCompleted];
                std::vector<uint32_t> have, need; for (uint32_t y = 0; y < 200; ++y) for (uint32_t x = 0; x < 200; ++x) if (std::hypot(x + 0.5f - 100, y + 0.5f - 100) <= 90) need.push_back(x | y << 16);
                const uint32_t n = ((uint32_t *)sum.contents)[0]; for (uint32_t i = 0; i < std::min(n, 65536u); ++i) have.push_back(((uint32_t *)out.contents)[i]); std::sort(have.begin(), have.end()); std::sort(need.begin(), need.end());
                if (have != need) { char text[120]; snprintf(text, sizeof text, "%u entries, not %zu, or others", n, need.size()); wrong = text; }
            }
            say("fragments", wrong);
        }
        printf("%s: %d of %d cases wrong\n", dev.name.UTF8String, bad, all); return bad > 0;
    }
}
