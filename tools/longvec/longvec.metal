// Vectors of 32, 64 and 128 numbers (metal_extended_vector). Apple's kernels for weights of 4 bits are written with them.
#include <metal_stdlib>
using namespace metal;
template <typename T, int N> struct Mixed { T before; vec<T, N> v; T behind; };
#define IN device const vec<T, N> *a [[buffer(0)]], device const vec<T, N> *b [[buffer(1)]], device vec<T, N> *o [[buffer(2)]], constant uint &n [[buffer(3)]], uint i [[thread_position_in_grid]]
template <typename T, int N> kernel void moved(IN) { o[i] = a[(i + n) & 15]; }
template <typename T, int N> kernel void picked(IN) { vec<T, N> v = a[i]; device T *p = (device T *)(o + i); p[0] = v[(i * 7 + n) % N]; p[1] = v[(i * 3 + n * 5) % N]; p[2] = v[N - 1]; p[3] = v[17]; }
template <typename T, int N> kernel void put(IN) { vec<T, N> v = a[i]; v[(i * 5 + n) % N] = T(3); v[16] = T(4); v[(i * 9) % N] = v[(i + n) % N]; o[i] = v; }
template <typename T, int N> kernel void built(IN) { device const T *s = (device const T *)a; vec<T, N> v = vec<T, N>(T(0)); for (int k = 0; k < N; ++k) v[k] = s[i * 3 + k * 2]; o[i] = v; }
template <typename T, int N> kernel void builtInPart(IN) { device const T *s = (device const T *)a; vec<T, N> v = b[i]; for (uint k = 0; k < n * 4; ++k) v[(k * 5 + i) % N] = s[i + k]; o[i] = v; }
template <typename T, int N> kernel void calculated(IN) { o[i] = a[i] * b[i] + a[i + 1] - b[i + 2]; }
template <typename T, int N> kernel void summed(IN) { device const T *s = (device const T *)b; vec<T, N> t = vec<T, N>(T(0)); for (uint k = 0; k < n; ++k) t += a[(i + k) & 15] * s[k]; o[i] = t; }
template <typename T, int N> kernel void addedUp(IN) { vec<T, N> v = a[i], w = b[i]; T t = T(0), u = T(0); for (int k = 0; k < N; ++k) { t += v[k]; u += w[(k + n) % N] * v[k]; } device T *p = (device T *)(o + i); p[0] = t; p[1] = u; }
template <typename T, int N> kernel void inAnArray(IN) { vec<T, N> all[4]; for (uint k = 0; k < 4; ++k) all[k] = a[(i + k) & 15]; all[n & 3][i % N] = T(9); all[(n + 1) & 3][(i + 18) % N] = T(7); o[i] = all[(i + n) & 3]; }
template <typename T, int N> kernel void shared(IN, threadgroup vec<T, N> *t [[threadgroup(0)]]) { t[i] = a[i]; t[i][(i + n) % N] = T(5); threadgroup_barrier(mem_flags::mem_threadgroup); o[i] = t[(i + 1) & 15]; }
template <typename T, int N> kernel void oneOfTwo(IN) { vec<T, N> v; if ((i ^ n) & 1) { v = a[i]; v[3] = T(2); } else v = b[i]; o[i] = v; }
template <typename T, int N> kernel void inAStruct(IN) { Mixed<T, N> m; m.before = T(1); m.v = a[i]; m.behind = T(2); m.v[(i + n) % N] = T(6); device Mixed<T, N> *p = (device Mixed<T, N> *)o; if (i < 4) p[i] = m; }
template <typename T, int N> [[gnu::noinline]] vec<T, N> twice(vec<T, N> v, uint at) { v[at] = T(1); return v + v; }
template <typename T, int N> kernel void throughACall(IN) { o[i] = twice<T, N>(a[i], (i + n) % N); }
template <typename T, int N> kernel void atPlaces(IN) { device T *p = (device T *)(o + i); p[0] = a[i][(i + n) % N]; p[5] = a[n][i]; o[i][(i * 2 + 9) % N] = T(8); }
// Number by number: vec<float, N>(a[i]) stops the compiler of macOS 27.2.
template <typename T, int N> kernel void toFloats(IN) { vec<T, N> v = a[i]; vec<float, N> f; for (int k = 0; k < N; ++k) f[k] = float(v[k]); f = f * 0.5f + 1.0f; for (int k = 0; k < N; ++k) v[k] = T(f[k]); o[i] = v; }
#define ONE(K, T, N) template [[host_name(#K "_" #T "_" #N)]] kernel void K<T, N>(device const vec<T, N> *, device const vec<T, N> *, device vec<T, N> *, constant uint &, uint);
#define SHARED(T, N) template [[host_name("shared_" #T "_" #N)]] kernel void shared<T, N>(device const vec<T, N> *, device const vec<T, N> *, device vec<T, N> *, constant uint &, uint, threadgroup vec<T, N> *);
#define ALL(T, N) ONE(moved, T, N) ONE(picked, T, N) ONE(put, T, N) ONE(built, T, N) ONE(builtInPart, T, N) ONE(calculated, T, N) ONE(summed, T, N) ONE(addedUp, T, N) ONE(inAnArray, T, N) SHARED(T, N) ONE(oneOfTwo, T, N) ONE(inAStruct, T, N) ONE(throughACall, T, N) ONE(atPlaces, T, N) ONE(toFloats, T, N)
#define WIDTHS(T) ALL(T, 32) ALL(T, 64) ALL(T, 128)
WIDTHS(half) WIDTHS(float) WIDTHS(bfloat)
WIDTHS(int) WIDTHS(ushort) WIDTHS(uchar)
