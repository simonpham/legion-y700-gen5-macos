// tools/consttables: tables of constants in a program, of every type and of 3 to 600 entries, each thread reading at a place of its own: is it always the right entry?
// The compiler has four ways for them (packed into one number, constant registers, the shader's constant memory, branches), chosen by size and use.
//   consttables [PART]     one line for each wrong table (its name has PART in it), then how many were wrong
// clang++ -std=c++20 -O1 -fobjc-arc -arch arm64e -mmacosx-version-min=26.0 -framework Foundation -framework Metal -o consttables consttables.mm && codesign -s - -f consttables
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <string>
#include <vector>
static int value(int k, int c) { return (k * 7 + c * 31 + (k >> 4) * 3) % 120; }        // fits every type
int main(int argc, char **argv)
{
    @autoreleasepool {
        id<MTLDevice> dev = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> queue = [dev newCommandQueue]; const uint32_t threads = 4096; const char *part = argc > 1 ? argv[1] : "";
        id<MTLBuffer> out = [dev newBufferWithLength:threads * 16 options:0], add = [dev newBufferWithLength:16 options:0]; ((uint32_t *)add.contents)[0] = 5;
        const struct { const char *type; int parts; } types[] = {{"char", 1}, {"uchar", 1}, {"short", 1}, {"ushort", 1}, {"half", 1}, {"int", 1}, {"uint", 1}, {"float", 1}, {"uchar2", 2}, {"half2", 2}, {"float2", 2},
            {"uchar3", 3}, {"ushort3", 3}, {"half3", 3}, {"float3", 3}, {"packed_float3", 3}, {"uchar4", 4}, {"half4", 4}, {"int4", 4}, {"float4", 4}, {"Mixed", 4}, {"rows", 4}};
        int all = 0, bad = 0;
        for (auto &t : types) for (int size : {3, 4, 5, 8, 9, 17, 64, 100, 129, 300, 600}) for (int way = 0; way < 3; ++way) @autoreleasepool {
            // way 0: a constant of the program, one read; 1: a const array within the function, one read; 2: a constant, read in a loop that is not unrolled, twice by each round
            const std::string type = t.type, name = type + " of " + std::to_string(size) + (way == 0 ? "" : way == 1 ? ", in the function" : ", in a loop"); if (name.find(part) == std::string::npos) continue;
            const bool mixed = type == "Mixed", rows = type == "rows"; if (rows && size > 129) continue;
            std::string s = "#include <metal_stdlib>\nusing namespace metal;\nstruct Mixed { float a; uchar b; ushort c; half2 d; };\n", table = rows ? "const float table[" + std::to_string(size) + "][4] = {" : "const " + type + " table[" + std::to_string(size) + "] = {";
            for (int k = 0; k < size; ++k) {
                table += t.parts > 1 && !mixed && !rows ? type + "(" : t.parts > 1 ? "{" : "";
                for (int c = 0; c < t.parts; ++c) table += (c ? ", " : "") + (mixed && c == 3 ? "half2(3, " + std::to_string(value(k, c)) + ")" : std::to_string(value(k, c)));
                table += t.parts > 1 && !mixed && !rows ? "), " : t.parts > 1 ? "}, " : ", ";
            }
            table += "};\n"; if (way != 1) s += "constant " + table.substr(6);
            const std::string read = mixed ? "float4(table[k].a, table[k].b, table[k].c, table[k].d.y)" : rows ? "float4(table[k][0], table[k][(k + a) % 4 == 9 ? 0 : 1], table[k][2], table[k][3])"
                : t.parts == 1 ? "float4(float(table[k]), 0, 0, 0)" : t.parts == 2 ? "float4(float2(table[k]), 0, 0)" : t.parts == 3 ? "float4(float3(table[k]), 0)" : "float4(table[k])";
            s += "kernel void k(device float4 *o [[buffer(0)]], constant uint &a [[buffer(1)]], uint i [[thread_position_in_grid]]) {\n" + (way == 1 ? table : "") + "uint k = (i * a) % " + std::to_string(size) + ";\n";
            s += way == 2 ? "float4 x = 0; for (uint n = 0; n < a + (i & 3); ++n) { x += " + read + "; k = (k + n) % " + std::to_string(size) + "; x += " + read + "; }\no[i] = x; }\n" : "o[i] = " + read + "; }\n";
            NSError *e = nil; id<MTLLibrary> lib = [dev newLibraryWithSource:@(s.c_str()) options:nil error:&e]; if (!lib) { printf("%s: %s\n", name.c_str(), e.localizedDescription.UTF8String); return 2; }
            id<MTLComputePipelineState> p = [dev newComputePipelineStateWithFunction:[lib newFunctionWithName:@"k"] error:&e]; ++all; if (!p) { printf("%s: refused: %s\n", name.c_str(), e.localizedDescription.UTF8String); ++bad; continue; }
            memset(out.contents, 0xee, out.length); id<MTLCommandBuffer> cb = [queue commandBuffer]; id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder]; [enc setComputePipelineState:p];
            [enc setBuffer:out offset:0 atIndex:0]; [enc setBuffer:add offset:0 atIndex:1]; [enc dispatchThreads:MTLSizeMake(threads, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)]; [enc endEncoding]; [cb commit]; [cb waitUntilCompleted];
            const float *got = (const float *)out.contents; int wrong = 0, first = -1;
            for (uint32_t i = 0; i < threads; ++i) {
                float want[4] = {}; int k = int(i * 5) % size; const int rounds = way == 2 ? 5 + int(i & 3) : 1;
                for (int n = 0; n < rounds; ++n) for (int c = 0; c < t.parts; ++c) { want[c] += value(k, c); if (way == 2) want[c] += value((k + n) % size, c); if (c == t.parts - 1) k = (k + n) % size; }
                if (memcmp(want, got + i * 4, 16)) { if (!wrong++) first = int(i); }
            }
            if (wrong || cb.error) { ++bad; printf("%s: %d of %u threads wrong, the first %d: %g %g %g %g\n", name.c_str(), wrong, threads, first, got[first * 4], got[first * 4 + 1], got[first * 4 + 2], got[first * 4 + 3]); }
        }
        printf("%s: %d of %d tables wrong\n", dev.name.UTF8String, bad, all); return bad > 0;
    }
}
