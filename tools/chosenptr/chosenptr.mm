// chosenptr: atomics, reads and writes through a pointer that a shader chooses while it runs (one of several buffers, one out of a table, the next node of a list). Every case
// says how often each place must have been counted, whatever the order of the threads; the processor counts the same. Right on an M1 Pro: 11 of 11.
// Build: clang++ -std=c++17 -fobjc-arc -O1 -o chosenptr chosenptr.mm -framework Foundation -framework Metal
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>

static NSString *const kShaders = @R"MSL(
#include <metal_stdlib>
using namespace metal;
struct Table { device atomic_uint *one; device atomic_uint *two; uint which; uint rest; };
struct Node { device Node *next; atomic_uint count; uint plain; };
kernel void twoBuffers(device atomic_uint *a [[buffer(0)]], device atomic_uint *b [[buffer(1)]], constant uint &n [[buffer(2)]], uint i [[thread_position_in_grid]])
{ device atomic_uint *p = ((i * 7) >> 3) & 1 ? a : b; atomic_fetch_add_explicit(p + (i & 63), 1, memory_order_relaxed); }
kernel void threeBuffers(device atomic_uint *a [[buffer(0)]], device atomic_uint *b [[buffer(1)]], constant uint &n [[buffer(2)]], device atomic_uint *c [[buffer(3)]], uint i [[thread_position_in_grid]])
{ device atomic_uint *p = i % 3 == 0 ? a : i % 3 == 1 ? b + 16 : c; atomic_fetch_add_explicit(p + (i & 31), i, memory_order_relaxed); }
kernel void tableOrBuffer(constant Table *t [[buffer(4)]], device atomic_uint *b [[buffer(1)]], constant uint &n [[buffer(2)]], uint i [[thread_position_in_grid]])
{ device atomic_uint *p = i % 5 < 2 ? t[0].one : b; atomic_fetch_add_explicit(p + (i & 63), 1, memory_order_relaxed); }
kernel void bothFromTable(constant Table *t [[buffer(4)]], constant uint &n [[buffer(2)]], uint i [[thread_position_in_grid]])
{ device atomic_uint *p = i & 4 ? t[i & 3].one : t[i & 3].two; atomic_fetch_xor_explicit(p + (i & 63), i, memory_order_relaxed); }
kernel void tableInDevice(device Table *t [[buffer(4)]], constant uint &n [[buffer(2)]], uint i [[thread_position_in_grid]])
{ device Table &s = t[i & 3]; device atomic_uint *p = s.which & 1 ? s.one : s.two; atomic_fetch_add_explicit(p + (i >> 2 & 63), 3, memory_order_relaxed); }
kernel void loopChosen(device atomic_uint *a [[buffer(0)]], device atomic_uint *b [[buffer(1)]], constant uint &n [[buffer(2)]], uint i [[thread_position_in_grid]])
{ device atomic_uint *p = a; for (uint k = 0; k < n; ++k) { atomic_fetch_add_explicit(p, 1, memory_order_relaxed); p = (k ^ i) & 1 ? b + k : p + 1; } }
kernel void walkCount(device Node *list [[buffer(5)]], constant uint &n [[buffer(2)]], uint i [[thread_position_in_grid]])
{ device Node *p = list + (i & 31); for (uint k = 0; k < n && p; ++k) { atomic_fetch_add_explicit(&p->count, k + 1, memory_order_relaxed); p = p->next; } }
kernel void walkCountNoEnd(device Node *list [[buffer(5)]], constant uint &n [[buffer(2)]], uint i [[thread_position_in_grid]])
{ device Node *p = list + (i & 15); for (uint k = 0; k < 9; ++k) { atomic_fetch_add_explicit(&p->count, 1, memory_order_relaxed); p = p->next; } }
kernel void walkRead(device Node *list [[buffer(5)]], device uint *a [[buffer(0)]], constant uint &n [[buffer(2)]], uint i [[thread_position_in_grid]])
{ if (i >= 64) return; device Node *p = list + i; uint s = 0; for (uint k = 0; k < n && p; ++k) { s = s * 3 + p->plain; p = p->next; } a[i] = s; }
kernel void exchangeChosen(device atomic_uint *a [[buffer(0)]], device atomic_uint *b [[buffer(1)]], constant uint &n [[buffer(2)]], uint i [[thread_position_in_grid]])
{ if (i >= 128) return; device atomic_uint *p = (i & 1 ? a : b) + (i >> 1); uint e = 0; while (!atomic_compare_exchange_weak_explicit(p, &e, i + 9, memory_order_relaxed, memory_order_relaxed) && e == 0) {} }
kernel void loadStoreChosen(device atomic_uint *a [[buffer(0)]], device atomic_uint *b [[buffer(1)]], constant uint &n [[buffer(2)]], uint i [[thread_position_in_grid]])
{ if (i >= 64) return; device atomic_uint *p = (i & 1 ? a : b) + i; atomic_store_explicit(p, atomic_load_explicit(p, memory_order_relaxed) + i + 1, memory_order_relaxed); }
)MSL";

enum { Threads = 4096, Words = 64, Nodes = 64, Steps = 12 };
typedef struct { uint64_t next; uint32_t count, plain; } Node;
typedef struct { uint64_t one, two; uint32_t which, rest; } Table;
typedef struct { uint32_t a[Words], b[Words], c[Words], count[Nodes]; } Result;

// The list: from i to i * 5 + 3 within 64; the last eight have no next one.
static int after(int i) { return i >= Nodes - 8 ? -1 : (i * 5 + 3) % Nodes; }
// Without an end: the first sixteen go round among themselves.
static int around(int i) { return (i * 5 + 3) % 16; }

static void expect(const char *name, Result *r)
{
#define IS(x) !strcmp(name, x)
    for (uint32_t i = 0; i < Threads; ++i) {
        if (IS("twoBuffers")) ++(((i * 7) >> 3) & 1 ? r->a : r->b)[i & 63];
        if (IS("threeBuffers")) (i % 3 == 0 ? r->a : i % 3 == 1 ? r->b + 16 : r->c)[i & 31] += i;
        if (IS("tableOrBuffer")) ++(i % 5 < 2 ? r->a : r->b)[i & 63];
        if (IS("bothFromTable")) (((i & 4) != 0) ^ ((i & 3) == 2) ? r->a : r->b)[i & 63] ^= i;
        if (IS("tableInDevice")) ((((i & 3) & 1) != 0) ^ ((i & 3) == 2) ? r->a : r->b)[i >> 2 & 63] += 3;
        if (IS("loopChosen")) { uint32_t *p = r->a; for (uint32_t k = 0; k < Steps; ++k) { ++*p; p = (k ^ i) & 1 ? r->b + k : p + 1; } }
        if (IS("walkCount")) for (int p = i & 31, k = 0; k < Steps && p >= 0; ++k, p = after(p)) r->count[p] += k + 1;
        if (IS("walkCountNoEnd")) for (int p = i & 15, k = 0; k < 9; ++k, p = around(p)) ++r->count[p];
        if (IS("walkRead") && i < 64) { uint32_t s = 0; for (int p = i, k = 0; k < Steps && p >= 0; ++k, p = after(p)) s = s * 3 + (uint32_t)p * 11 + 1; r->a[i] = s; }
        if (IS("exchangeChosen") && i < 128) (i & 1 ? r->a : r->b)[i >> 1] = i + 9;
        if (IS("loadStoreChosen") && i < 64) (i & 1 ? r->a : r->b)[i] = i + 1;
    }
}

int main(int argc, char **argv)
{
    @autoreleasepool {
        id<MTLDevice> device = MTLCreateSystemDefaultDevice();
        id<MTLCommandQueue> queue = [device newCommandQueue];
        NSError *error = nil;
        id<MTLLibrary> library = [device newLibraryWithSource:kShaders options:nil error:&error];
        if (!library) return printf("no library: %s\n", error.description.UTF8String), 2;
        int right = 0, all = 0;
        for (NSString *name in @[@"twoBuffers", @"threeBuffers", @"tableOrBuffer", @"bothFromTable", @"tableInDevice", @"loopChosen", @"walkCount", @"walkCountNoEnd", @"walkRead", @"exchangeChosen", @"loadStoreChosen"]) {
            @autoreleasepool {
                ++all;
                id<MTLComputePipelineState> pipe = [device newComputePipelineStateWithFunction:[library newFunctionWithName:name] error:&error];
                if (!pipe) { printf("%-16s refused: %s\n", name.UTF8String, error.localizedDescription.UTF8String); continue; }
                id<MTLBuffer> words[3], list = [device newBufferWithLength:Nodes * sizeof(Node) options:0], table = [device newBufferWithLength:4 * sizeof(Table) options:0];
                for (int w = 0; w < 3; ++w) words[w] = [device newBufferWithLength:Words * 4 options:0];
                Node *nodes = (Node *)list.contents; Table *t = (Table *)table.contents;
                for (int i = 0; i < Nodes; ++i) { const int next = [name isEqual:@"walkCountNoEnd"] ? around(i) : after(i); nodes[i] = (Node){next < 0 ? 0 : list.gpuAddress + next * sizeof(Node), 0, (uint32_t)i * 11 + 1}; }
                for (int i = 0; i < 4; ++i) t[i] = (Table){words[i == 2].gpuAddress, words[i != 2].gpuAddress, (uint32_t)i, 0};
                id<MTLCommandBuffer> job = [queue commandBuffer];
                id<MTLComputeCommandEncoder> e = [job computeCommandEncoder];
                const uint32_t steps = Steps;
                [e setComputePipelineState:pipe];
                [e setBuffer:words[0] offset:0 atIndex:0]; [e setBuffer:words[1] offset:0 atIndex:1]; [e setBytes:&steps length:4 atIndex:2]; [e setBuffer:words[2] offset:0 atIndex:3];
                [e setBuffer:table offset:0 atIndex:4]; [e setBuffer:list offset:0 atIndex:5];
                for (int w = 0; w < 3; ++w) [e useResource:words[w] usage:MTLResourceUsageRead | MTLResourceUsageWrite];
                [e dispatchThreads:MTLSizeMake(Threads, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
                [e endEncoding]; [job commit]; [job waitUntilCompleted];
                Result want = {}, got = {};
                expect(name.UTF8String, &want);
                memcpy(got.a, words[0].contents, sizeof got.a); memcpy(got.b, words[1].contents, sizeof got.b); memcpy(got.c, words[2].contents, sizeof got.c);
                for (int i = 0; i < Nodes; ++i) got.count[i] = nodes[i].count;
                int wrong = 0, first = -1;
                for (int i = 0; i < (int)(sizeof want / 4); ++i) if (((uint32_t *)&want)[i] != ((uint32_t *)&got)[i]) { ++wrong; if (first < 0) first = i; }
                if (job.error) printf("%-16s failed: %s\n", name.UTF8String, job.error.localizedDescription.UTF8String);
                else if (wrong) printf("%-16s %d of %d places wrong, the first %d: %u, not %u\n", name.UTF8String, wrong, (int)(sizeof want / 4), first, ((uint32_t *)&got)[first], ((uint32_t *)&want)[first]);
                else ++right;
            }
        }
        printf("%s: %d of %d right\n", device.name.UTF8String, right, all);
        return right != all;
    }
}
