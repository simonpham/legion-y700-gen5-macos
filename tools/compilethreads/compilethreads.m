// compilethreads [TIMES [AT_ONCE]]: compiles a small Metal source TIMES times, each a little different (so that no cache has it), and says how long each took and
// how many threads the program started for it. Built twice: the program, and with -DCOUNT -dynamiclib the library that counts pthread_create (insert it with
// DYLD_INSERT_LIBRARIES; the program finds its counter by name).
#ifdef COUNT
#include <pthread.h>
#include <stdatomic.h>
_Atomic long threads_started; static int counted(pthread_t *t, const pthread_attr_t *a, void *(*f)(void *), void *p) { atomic_fetch_add(&threads_started, 1); return pthread_create(t, a, f, p); }
__attribute__((used, section("__DATA,__interpose"))) static struct { const void *new_, *old; } i[] = {{(const void *)counted, (const void *)pthread_create}};
#else
#import <Metal/Metal.h>
#import <QuartzCore/QuartzCore.h>
#include <dlfcn.h>
#include <stdatomic.h>
static NSString *source(int i) { return [NSString stringWithFormat:@"#include <metal_stdlib>\nusing namespace metal;\nconstant int nr = %d;\ntemplate<int N> struct Sum { static float of(float x) { return Sum<N - 1>::of(x * 1.01f) + float(N); } };\n"
 "template<> struct Sum<0> { static float of(float x) { return x; } };\nstruct V { float4 at [[position]]; float3 n; };\nvertex V v(uint i [[vertex_id]], constant float4 *p [[buffer(0)]]) { V o; o.at = p[i]; o.n = normalize(p[i].xyz) * float(nr); return o; }\n"
 "fragment float4 f(V in [[stage_in]], texture2d<float> t [[texture(0)]], sampler s [[sampler(0)]]) { float3 l = reflect(normalize(in.n), float3(0, 1, 0)); return t.sample(s, in.at.xy) * pow(saturate(l.y), 4.0f) + Sum<40>::of(l.x); }\n", i]; }
int main(int c, char **v) { @autoreleasepool {
    const int times = c > 1 ? atoi(v[1]) : 8, atonce = c > 2 ? atoi(v[2]) : 1; id<MTLDevice> d = MTLCreateSystemDefaultDevice(); _Atomic long *n = dlsym(RTLD_DEFAULT, "threads_started"); static double ms[4096]; static long th[4096]; __block int bad = 0;
    const int seed = arc4random_uniform(1 << 30); const double a = CACurrentMediaTime(); const long n0 = n ? atomic_load(n) : 0;
    dispatch_queue_t q = dispatch_queue_create("c", DISPATCH_QUEUE_CONCURRENT); dispatch_semaphore_t s = dispatch_semaphore_create(atonce); dispatch_group_t g = dispatch_group_create();
    for (int i = 0; i < times && i < 4096; i++) { dispatch_semaphore_wait(s, DISPATCH_TIME_FOREVER); dispatch_group_async(g, q, ^{ @autoreleasepool { const double b = CACurrentMediaTime(); const long m = n ? atomic_load(n) : 0; NSError *e = nil;
        if (![d newLibraryWithSource:source(seed + i) options:nil error:&e]) { bad++; if (bad == 1) fprintf(stderr, "%s\n", e.localizedDescription.UTF8String); } ms[i] = (CACurrentMediaTime() - b) * 1000; th[i] = n ? atomic_load(n) - m : -1; dispatch_semaphore_signal(s); } }); }
    dispatch_group_wait(g, DISPATCH_TIME_FOREVER); const double all = (CACurrentMediaTime() - a) * 1000;
    if (atonce == 1) { printf("ms:"); for (int i = 0; i < times && i < 24; i++) printf(" %.0f", ms[i]); printf("\nthreads:"); for (int i = 0; i < times && i < 24; i++) printf(" %ld", th[i]); printf("\n"); }
    printf("%s: %d libraries, %d at once, in %.0f ms, %ld threads started, %d failed\n", d.name.UTF8String, times, atonce, all, n ? atomic_load(n) - n0 : -1, bad); return bad != 0; } }
#endif
