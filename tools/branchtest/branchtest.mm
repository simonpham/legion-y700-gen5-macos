// tools/branchtest: does the graphics chip take the right way through a program full of branches?
// branchtest [PROGRAMS=100] [FIRST=1] [STATEMENTS=40]: makes up programs of ifs, switches, loops, breaks, continues and early returns, runs each with 4096
// threads on the graphics chip, works the same out on the processor, and compares every value. No window, nothing stays. Exit 1 when anything differs.
// SHRINK=1: takes statements out of a program that goes wrong for as long as it still does, and prints what is left. SHOW=1: prints every program.
//   clang++ -std=c++20 -O2 -fobjc-arc -framework Metal -framework Foundation branchtest.mm -o branchtest
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <memory>
#include <random>
#include <string>
#include <vector>
namespace {
constexpr uint32_t kThreads = 4096, kWords = 8; // what a thread leaves: its four numbers, and four that it wrote to on its way
std::mt19937 rnd; uint32_t any(uint32_t n) { return rnd() % n; }
struct Cond { uint32_t v, kind, k; }; // a test of one number, or of a setting that is the same for all threads
struct Stmt; using Body = std::vector<std::unique_ptr<Stmt>>;
struct Stmt { enum K { Set, Write, If, Switch, Loop, Break, Continue, Return } k; uint32_t a = 0, b = 0, op = 0, n = 0; std::vector<Cond> cond; bool all = false; std::vector<Body> body; std::vector<uint8_t> falls; };
struct Thread { uint32_t v[4]; uint32_t *out; const uint32_t *set; };

Body make(int &left, int depth, int loops, bool in_switch) {
    Body b; const uint32_t n = 1 + any(4);
    for (uint32_t i = 0; i < n && left > 0; ++i) {
        --left; auto s = std::make_unique<Stmt>(); const uint32_t r = any(100);
        if (r < 34 || depth > 7) { s->k = Stmt::Set; s->a = any(4); s->b = any(4); s->op = any(6); s->n = rnd() | 1; }
        else if (r < 48) { s->k = Stmt::Write; s->a = any(4); s->b = any(4); }
        else if (r < 74) { s->k = Stmt::If; const uint32_t c = 1 + any(3); s->all = any(2); for (uint32_t j = 0; j < c; ++j) s->cond.push_back({any(4), any(4), any(32)}); s->body.push_back(make(left, depth + 1, loops, in_switch)); if (any(2)) s->body.push_back(make(left, depth + 1, loops, in_switch)); }
        else if (r < 84) { s->k = Stmt::Switch; s->a = any(4); const uint32_t c = 2 + any(6); for (uint32_t j = 0; j < c; ++j) { s->body.push_back(make(left, depth + 1, loops, true)); s->falls.push_back(j + 1 < c && any(4) == 0); } }
        else if (r < 92 && loops < 2) { s->k = Stmt::Loop; s->a = any(4); s->n = 2 + any(5); s->b = loops; s->body.push_back(make(left, depth + 1, loops + 1, false)); }
        else if (r < 95 && loops && !in_switch) { s->k = Stmt::Break; s->cond.push_back({any(4), any(4), any(32)}); }
        else if (r < 98 && loops) { s->k = Stmt::Continue; s->cond.push_back({any(4), any(4), any(32)}); }
        else { s->k = Stmt::Return; s->cond.push_back({any(4), 1, any(32)}); s->cond.push_back({any(4), 1, any(32)}); s->all = true; }
        b.push_back(std::move(s));
    }
    return b;
}
bool holds(const Cond &c, const Thread &t) { switch (c.kind) { case 0: return (t.v[c.v] >> (c.k % 32)) & 1; case 1: return t.v[c.v] % 7 == c.k % 7; case 2: return t.v[c.v] > c.k * 134217728u; default: return (t.set[c.k % 8] >> c.v) & 1; } }
std::string text(const Cond &c) { const std::string v = "v" + std::to_string(c.v), k = std::to_string(c.k); switch (c.kind) { case 0: return "((" + v + " >> " + k + ") & 1) != 0"; case 1: return v + " % 7 == " + std::to_string(c.k % 7); case 2: return v + " > " + std::to_string(c.k * 134217728u) + "u"; default: return "((set[" + std::to_string(c.k % 8) + "] >> " + std::to_string(c.v) + ") & 1) != 0"; } }
bool holds(const Stmt &s, const Thread &t) { for (const Cond &c : s.cond) if (holds(c, t) != s.all) return !s.all; return s.all; }
std::string test(const Stmt &s) { std::string r; for (const Cond &c : s.cond) r += (r.empty() ? "" : s.all ? " && " : " || ") + text(c); return r; }
uint32_t apply(uint32_t op, uint32_t a, uint32_t b, uint32_t n) { switch (op) { case 0: return a + b * n; case 1: return (a ^ b) * n; case 2: return (a << 5) + (a >> 27) + b; case 3: return a - (b ^ n); case 4: return (a >> 3) ^ (b * 9) ^ n; default: return a * 1664525u + b + n; } }
std::string text(uint32_t op, const std::string &a, const std::string &b, const std::string &n) { switch (op) { case 0: return a + " + " + b + " * " + n; case 1: return "(" + a + " ^ " + b + ") * " + n; case 2: return "(" + a + " << 5) + (" + a + " >> 27) + " + b; case 3: return a + " - (" + b + " ^ " + n + ")"; case 4: return "(" + a + " >> 3) ^ (" + b + " * 9) ^ " + n; default: return a + " * 1664525u + " + b + " + " + n; } }

enum Way { Next, Broke, Continued, Returned };
Way run(const Body &b, Thread &t) {
    for (const auto &p : b) { const Stmt &s = *p; Way w = Next;
        switch (s.k) {
            case Stmt::Set: t.v[s.a] = apply(s.op, t.v[s.a], t.v[s.b], s.n); break;
            case Stmt::Write: t.out[4 + s.a] = t.out[4 + s.a] * 31 + t.v[s.b]; break;
            case Stmt::If: if (holds(s, t)) w = run(s.body[0], t); else if (s.body.size() > 1) w = run(s.body[1], t); break;
            case Stmt::Switch: for (size_t i = t.v[s.a] % (s.body.size() + 1); i < s.body.size(); ++i) { w = run(s.body[i], t); if (w != Next || !s.falls[i]) break; } break;
            case Stmt::Loop: for (uint32_t i = 0, n = 1 + t.v[s.a] % s.n; i < n; ++i) { t.v[s.a] += i; w = run(s.body[0], t); if (w == Broke || w == Returned) break; } if (w != Returned) w = Next; break;
            case Stmt::Break: if (holds(s, t)) return Broke; break;
            case Stmt::Continue: if (holds(s, t)) return Continued; break;
            case Stmt::Return: if (holds(s, t)) return Returned; break;
        }
        if (w != Next) return w;
    }
    return Next;
}
void text(const Body &b, std::string &o) {
    for (const auto &p : b) { const Stmt &s = *p; const std::string a = "v" + std::to_string(s.a), c = "v" + std::to_string(s.b), i = "i" + std::to_string(s.b), n = "n" + std::to_string(s.b);
        switch (s.k) {
            case Stmt::Set: o += a + " = " + text(s.op, a, c, std::to_string(s.n) + "u") + ";\n"; break;
            case Stmt::Write: o += "out[4 + " + std::to_string(s.a) + "] = out[4 + " + std::to_string(s.a) + "] * 31 + " + c + ";\n"; break;
            case Stmt::If: o += "if (" + test(s) + ") {\n"; text(s.body[0], o); if (s.body.size() > 1) { o += "} else {\n"; text(s.body[1], o); } o += "}\n"; break;
            case Stmt::Switch: o += "switch (" + a + " % " + std::to_string(s.body.size() + 1) + ") {\n"; for (size_t k = 0; k < s.body.size(); ++k) { o += "case " + std::to_string(k) + ": {\n"; text(s.body[k], o); o += s.falls[k] ? "}\n" : "} break;\n"; } o += "default: break; }\n"; break;
            case Stmt::Loop: o += "{ const uint " + n + " = 1 + " + a + " % " + std::to_string(s.n) + "; for (uint " + i + " = 0; " + i + " < " + n + "; ++" + i + ") {\n" + a + " += " + i + ";\n"; text(s.body[0], o); o += "} }\n"; break;
            case Stmt::Break: o += "if (" + test(s) + ") break;\n"; break;
            case Stmt::Continue: o += "if (" + test(s) + ") continue;\n"; break;
            case Stmt::Return: o += "if (" + test(s) + ") { OUT return; }\n"; break;
        }
    }
}
void start(uint32_t at, uint32_t *v) { v[0] = at * 2654435761u; v[1] = (at ^ 0x5bd1e995u) * 40503u; v[2] = at; v[3] = ~at * 69069u; }
std::string source(const Body &body) {
    std::string o = "#include <metal_stdlib>\nusing namespace metal;\n#define OUT out[0] = v0; out[1] = v1; out[2] = v2; out[3] = v3;\nkernel void go(device uint *all [[buffer(0)]], constant uint *set [[buffer(1)]], uint at [[thread_position_in_grid]]) {\n"
                    "device uint *out = all + at * 8; uint v0 = at * 2654435761u, v1 = (at ^ 0x5bd1e995u) * 40503u, v2 = at, v3 = ~at * 69069u;\n";
    text(body, o); return o + "OUT }\n";
}
struct Result { NSString *error = nil; bool refused = false; uint32_t wrong = 0, thread = 0, word = 0, got = 0, want = 0; double gpu = 0, made = 0; };
struct Gpu {
    id<MTLDevice> dev = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [dev newCommandQueue]; id<MTLBuffer> out = [dev newBufferWithLength:kThreads * kWords * 4 options:MTLResourceStorageModeShared];
    Result run(const Body &body, const uint32_t *set) { @autoreleasepool {
        Result r; NSError *e = nil; id<MTLLibrary> lib = [dev newLibraryWithSource:@(source(body).c_str()) options:nil error:&e]; if (!lib) { r.error = e.localizedDescription; return r; }
        const CFAbsoluteTime t0 = CFAbsoluteTimeGetCurrent(); id<MTLComputePipelineState> ps = [dev newComputePipelineStateWithFunction:[lib newFunctionWithName:@"go"] error:&e]; r.made = CFAbsoluteTimeGetCurrent() - t0;
        if (!ps) { r.refused = true; r.error = e.localizedDescription ?: @"no pipeline"; return r; }
        memset(out.contents, 0, out.length); id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLComputeCommandEncoder> c = [cb computeCommandEncoder]; [c setComputePipelineState:ps]; [c setBuffer:out offset:0 atIndex:0]; [c setBytes:set length:32 atIndex:1];
        [c dispatchThreads:MTLSizeMake(kThreads, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)]; [c endEncoding]; [cb commit]; [cb waitUntilCompleted]; r.gpu = cb.GPUEndTime - cb.GPUStartTime; r.error = cb.error.localizedDescription;
        const uint32_t *got = (const uint32_t *)out.contents;
        for (uint32_t at = 0; at < kThreads; ++at) { uint32_t want[kWords] = {}; Thread t{{}, want, set}; start(at, t.v); ::run(body, t); memcpy(want, t.v, 16);
            for (uint32_t w = 0; w < kWords; ++w) if (want[w] != got[at * kWords + w]) { if (!r.wrong++) { r.thread = at; r.word = w; r.got = got[at * kWords + w]; r.want = want[w]; } break; } }
        return r; } }
};
// Takes out what is not needed for `fails`, the large pieces first. True when anything went.
template <class F> bool shrink(Body &b, const F &fails) {
    bool any = false;
    for (size_t i = b.size(); i-- > 0;) {
        std::unique_ptr<Stmt> gone = std::move(b[i]); b.erase(b.begin() + i);
        if (fails()) { any = true; continue; }
        if (gone->k == Stmt::If && gone->body.size() == 2) { Body other = std::move(gone->body[1]); gone->body.pop_back(); b.insert(b.begin() + i, std::move(gone)); if (fails()) any = true; else b[i]->body.push_back(std::move(other)); }
        else b.insert(b.begin() + i, std::move(gone));
        Stmt &s = *b[i];
        for (size_t c = s.cond.size(); s.k == Stmt::If && s.cond.size() > 1 && c-- > 0;) { const Cond old = s.cond[c]; s.cond.erase(s.cond.begin() + c); if (fails()) any = true; else s.cond.insert(s.cond.begin() + c, old); }
        for (Body &in : s.body) any |= shrink(in, fails);
    }
    return any;
}
} // namespace

int main(int argc, char **argv) {
    @autoreleasepool {
        const uint32_t programs = argc > 1 ? atoi(argv[1]) : 100, first = argc > 2 ? atoi(argv[2]) : 1, statements = argc > 3 ? atoi(argv[3]) : 40;
        Gpu gpu; uint32_t bad = 0, refused = 0; double chip = 0, made = 0;
        for (uint32_t seed = first; seed < first + programs; ++seed) @autoreleasepool {
            rnd.seed(seed); int left = statements; Body body; while (left > 0) for (auto &s : make(left, 0, 0, false)) body.push_back(std::move(s));
            uint32_t set[8]; for (uint32_t &x : set) x = rnd();
            if (getenv("SHOW")) puts(source(body).c_str());
            const Result r = gpu.run(body, set); chip += r.gpu; made += r.made;
            if (r.error) { if (r.refused) ++refused; else ++bad; printf("program %u: %s\n", seed, r.error.UTF8String); continue; }
            if (!r.wrong) continue;
            ++bad; printf("program %u: %u of %u threads wrong, the first is %u, word %u: %08x, not %08x\n", seed, r.wrong, kThreads, r.thread, r.word, r.got, r.want);
            if (!getenv("SHRINK")) continue;
            const auto fails = [&] { return gpu.run(body, set).wrong != 0; };
            while (shrink(body, fails)) {}
            const Result e = gpu.run(body, set); printf("%swith set = { ", source(body).c_str()); for (uint32_t x : set) printf("0x%08x, ", x);
            printf("}: %u wrong, the first is %u, word %u: %08x, not %08x\n", e.wrong, e.thread, e.word, e.got, e.want);
        }
        printf("%s: %u programs of %u statements, %u wrong, %u refused, %.1f ms on the graphics chip, %.0f ms to prepare\n", gpu.dev.name.UTF8String, programs, statements, bad, refused, chip * 1e3, made * 1e3);
        return bad || refused;
    }
}
