#!/bin/bash
# tools/shaderfarm/test.sh [PROGRAM [JOINED]]: compiles two sets of shaders with our compiler (PROGRAM: a finished shaderfarm, JOINED: a finished joined, else they are built). Runs on this Mac, in about a
# minute. 1: shaders that never end (endless.metal), three crashed it once. 2: the shaders of tools/arraytest, which carry a texture from one part of a program to
# another: none of them may read the table of argument buffers (base2 in the chip's code), only the one that has such a buffer. 3: one small shader for each function
# of Metal (words.py); it may refuse only the features named here, which need more than a function. 4: a vertex shader is compiled once; the version for the
# binning pass (BVERT in Mesa's output) only when it is asked for. 5: two shaders that promise the same position (preserveInvariance) calculate it in the same
# steps: x * 0.31 + 0.07 + x * 0.73 may not become x * 1.04 + 0.07 in the one that has no other use for the first step. Without the promise it may.
# 6: numbers that tools/functest found wrong on the tablet: a search for the nearest hit starts at INFINITY and must still compare, safe math keeps a - a (no number for
# infinity), a half is the nearest one, a byte stops at 255, halves round away from zero, ilogb gives more than its two borders.
# 7: gradients (tools/gradtest): the chip's fast lookup (samgq) takes one gradient for four neighbours. Only where theirs are certainly the same may it be used, and
# there it must be: the exact one (samgp0 to samgp3) takes eight times as long.
# 8: a store has no level and finds no face of a cube, so those textures need a second description (tools/cubetest): the slots a shader asks for, and that no other
# shader asks for one.
# 9: a pointer turned into a number is an address, for which the shader asks for the table of the buffers' addresses (tools/pointertest), in threadgroup memory a place.
set -eu
here=$(cd "$(dirname "$0")" && pwd); d=$(mktemp -d "${TMPDIR:-/tmp}/shaderfarm.XXXXXX"); trap 'rm -r "$d"' EXIT
farm=${1:-$d/shaderfarm}; [ $# -gt 0 ] || bash "$here/build.sh" "$farm" 2> /dev/null
xcrun clang -w -fobjc-arc -framework Foundation -framework Metal "$here/mklib.m" -o "$d/mklib"
"$d/mklib" "$here/endless.metal" "$d/endless.metallib" > /dev/null
"$farm" "$d/endless.metallib"
sed -n '/@R"(/,/^)";/p' "$here/../arraytest/arraytest.mm" | sed '1d;$d' > "$d/lists.metal"; "$d/mklib" "$d/lists.metal" "$d/lists.metallib" > /dev/null
FARM_SHOW=1 "$farm" "$d/lists.metallib" > "$d/lists.txt" 2>&1 || /usr/bin/grep '^FAILED' "$d/lists.txt" || true
wrong=$(awk '/^== [a-zA-Z]+$/{f=$2} /base2/ && f != "argumentBuffer"{print f}' "$d/lists.txt" | sort -u)
echo "== $(/usr/bin/grep -c '^== [a-zA-Z]*$' "$d/lists.txt") shaders that carry a texture, wrong table: $(echo ${wrong:-none})"
[ -z "$wrong" ] && ! /usr/bin/grep -q '^FAILED' "$d/lists.txt" || exit 1
lib=/System/Library/Frameworks/SceneKit.framework/Versions/A/Resources/default.metallib
twice() { env IR3_SHADER_DEBUG=vs FARM_STAGE=v FARM_ONLY=vertex "$@" "$farm" $lib 2>&1 | /usr/bin/grep -c 'BVERT' || true; }
no=$(twice FARM_BINNING_OFF=1); yes=$(twice FARM_BINNING=1); echo "== binning versions compiled: $no when nobody asks, $yes when asked"; [ "$no" = 0 ] && [ "$yes" -gt 0 ] || exit 1
cat > "$d/steps.metal" <<'METAL'
#include <metal_stdlib>
using namespace metal;
struct D { float4 at [[position, invariant]]; }; struct C { float4 at [[position, invariant]]; float3 n; };
static float4 steps(float3 p, constant float4x4 &m, thread float3 &part) { part = p * 0.31f + 0.07f; return m * float4(part + p * 0.73f, 1); }
vertex D depthOnly(uint i [[vertex_id]], device const packed_float3 *p [[buffer(0)]], constant float4x4 &m [[buffer(1)]]) { float3 u; return { steps(p[i], m, u) }; }
vertex C inColor(uint i [[vertex_id]], device const packed_float3 *p [[buffer(0)]], constant float4x4 &m [[buffer(1)]]) { float3 u; C c; c.at = steps(p[i], m, u); c.n = u; return c; }
METAL
joined() { env "$@" "$d/mklib" "$d/steps.metal" "$d/steps.metallib" > /dev/null; FARM_SHOW=1 "$farm" "$d/steps.metallib" 2>&1 | awk '/^== [a-zA-Z]+$/{f=$2} /0x3f851eb[89]/ && !s[f]++{printf "%s ", f}'; }
free=$(joined MKLIB=1); kept=$(joined MKLIB_INVARIANT=1)   # 0x3f851eb8 is 1.04
echo "== steps joined without the promise in: ${free:-none}, with it in: ${kept:-none}"
[ -n "$free" ] && [ -z "$kept" ] || exit 1
cat > "$d/numbers.metal" <<'METAL'
#include <metal_stdlib>
using namespace metal;
#define N(name, type, value) kernel void name(device const float *in [[buffer(0)]], device type *out [[buffer(1)]], uint i [[thread_position_in_grid]]) { float a = in[i]; out[i] = value; }
static int hit(device const float *in, uint i) { float t = INFINITY; int k = -1; for (int j = 0; j < 4; ++j) { float d = in[i + j] * in[i + j] + 1; if (d < t) { t = d; k = j; } } return t < INFINITY ? k : -1; }
N(nearest, int, hit(in, i))
N(itself, float, a - a)
N(shorter, half, half(a + 1.5f))
N(byte, uchar, uchar(a))
N(away, float, round(a))
N(exponent, int, ilogb(a))
METAL
code() { FARM_ONLY=$1 FARM_SHOW=1 "$farm" "$d/numbers$2.metallib" 2>&1 | /usr/bin/grep -c "$3" || true; }
"$d/mklib" "$d/numbers.metal" "$d/numbers.metallib" > /dev/null; MKLIB_MATH=0 "$d/mklib" "$d/numbers.metal" "$d/numbersSafe.metallib" > /dev/null; bad=
[ "$(code nearest '' 'cmps.f')" -gt 0 ] || bad="$bad nearest(INFINITY)"; [ "$(code itself Safe 'add.f')" -gt 0 ] || bad="$bad a-a(safe-math)"
[ "$(code shorter '' 'cov.f32f16 (even)')" -gt 0 ] || bad="$bad half(cut-off)"; [ "$(code byte '' 'min.u')" -gt 0 ] || bad="$bad uchar(wraps)"
[ "$(code away '' 'rndne')" = 0 ] || bad="$bad round(half-to-even)"; [ "$(code exponent '' 'sel.b32')" -gt 1 ] || bad="$bad ilogb"
echo "== numbers: wrong: ${bad:-none}"; [ -z "$bad" ] || exit 1
cat > "$d/gradients.metal" <<'METAL'
#include <metal_stdlib>
using namespace metal;
constexpr sampler s(filter::linear, mip_filter::linear);
struct V { float4 p [[position]]; float2 uv; float2 flat_k [[flat]]; float2 k; };
fragment float4 fastDerivative(V v [[stage_in]], texture2d<float> t [[texture(0)]], constant float &m [[buffer(0)]]) { return t.sample(s, fract(v.uv), gradient2d(dfdx(v.uv) * m, dfdy(v.uv) * m)); }
fragment float4 fastFlat(V v [[stage_in]], texture2d<float> t [[texture(0)]]) { return t.sample(s, fract(v.uv), gradient2d(dfdx(v.uv) * v.flat_k, dfdy(v.uv) * v.flat_k)); }
fragment float4 exactInput(V v [[stage_in]], texture2d<float> t [[texture(0)]]) { return t.sample(s, v.uv, gradient2d(v.k, v.k.yx)); }
kernel void fastConstant(texture2d<float> t [[texture(0)]], constant float2 *g [[buffer(0)]], device float4 *o [[buffer(1)]], uint i [[thread_position_in_grid]]) { o[i] = t.sample(s, float2(i) * 0.01, gradient2d(g[0], g[1])); }
kernel void exactThread(texture2d<float> t [[texture(0)]], device const float2 *g [[buffer(0)]], device float4 *o [[buffer(1)]], uint i [[thread_position_in_grid]]) { o[i] = t.sample(s, float2(0.3), gradient2d(g[i * 2], g[i * 2 + 1])); }
METAL
"$d/mklib" "$d/gradients.metal" "$d/gradients.metallib" > /dev/null; bad=
for f in fastDerivative fastFlat fastConstant exactInput exactThread; do
  text=$(FARM_ONLY=$f FARM_SHOW=1 "$farm" "$d/gradients.metallib" 2>&1 || true); one=$(/usr/bin/grep -c 'samgq' <<< "$text" || true); four=$(/usr/bin/grep -c 'samgp[0-3]' <<< "$text" || true)
  case $f in fast*) [ "$one" -gt 0 ] && [ "$four" = 0 ] ;; *) [ "$one" = 0 ] && [ "$four" -ge 4 ] ;; esac || bad="$bad $f($one,$four)"
done
echo "== gradients: wrong: ${bad:-none}"; [ -z "$bad" ] || exit 1
cat > "$d/texels.metal" <<'METAL'
#include <metal_stdlib>
using namespace metal;
#define K kernel void
K cubeRead(texturecube<float> t [[texture(0)]], device float4 *o [[buffer(0)]], uint2 g [[thread_position_in_grid]]) { o[g.x] = t.read(g, 3, 2); }
K cubeWrite(texturecube<float, access::write> t [[texture(2)]], uint2 g [[thread_position_in_grid]]) { t.write(float4(1), g, 3); }
K levelTwo(texture2d<float, access::write> t [[texture(0)]], texture2d<float> u [[texture(4)]], uint2 g [[thread_position_in_grid]]) { t.write(u.read(g, 1), g, 2); }
K anyLevel(texture2d_array<float, access::write> t [[texture(0)]], constant uint &l [[buffer(0)]], uint2 g [[thread_position_in_grid]]) { t.write(float4(1), g, 1, l); }
K none(texture2d<float, access::write> t [[texture(0)]], texturecube<float> c [[texture(1)]], sampler s [[sampler(0)]], uint2 g [[thread_position_in_grid]]) { t.write(c.sample(s, float3(1, 2, 3), level(1)), g, 0); }
kernel void lineWrite(texture_buffer<uint, access::write> t [[texture(0)]], uint i [[thread_position_in_grid]]) { t.write(uint4(i), i); }
kernel void lineBoth(texture_buffer<float, access::read_write> t [[texture(0)]], uint i [[thread_position_in_grid]]) { t.write(t.read(i) + 1, i); }
METAL
"$d/mklib" "$d/texels.metal" "$d/texels.metallib" > /dev/null; bad=
slots() { FARM_ONLY=$1 FARM_SHOW=1 "$farm" "$d/texels.metallib" 2>&1 | /usr/bin/grep '^slot ' || true; }
[ "$(slots cubeRead)" = "slot 33: texture 0 from level 0, an array" ] || bad="$bad cubeRead"; [ "$(slots cubeWrite)" = "slot 35: texture 2 from level 0, an array" ] || bad="$bad cubeWrite"
[ "$(slots levelTwo)" = "slot 37: texture 0 from level 2" ] || bad="$bad levelTwo"; [ -z "$(slots none)" ] || bad="$bad none"
[ -z "$(slots line)" ] || bad="$bad textureBuffer"       # it has no levels: the number after the color is the access (tools/texbuffer)
[ "$(slots anyLevel | wc -l | tr -d ' ')$(slots anyLevel | tail -1)" = "15slot 47: texture 0 from level 14, an array" ] || bad="$bad anyLevel"
echo "== texels: wrong: ${bad:-none}"; [ -z "$bad" ] || exit 1
cat > "$d/numbers.metal" <<'METAL'
#include <metal_stdlib>
using namespace metal;
kernel void inCompute(constant uint *a [[buffer(0)]], constant uint &n [[buffer(1)]], device uint *o [[buffer(2)]]) { o[0] = *reinterpret_cast<constant uint *>(reinterpret_cast<ulong>(a) + n); }
fragment uint4 inPixel(constant uint *a [[buffer(0)]], constant uint &n [[buffer(1)]]) { return *reinterpret_cast<constant uint *>(reinterpret_cast<ulong>(a) + n); }
vertex float4 inVertex(const device float4 *a [[buffer(0)]], constant uint &n [[buffer(1)]], uint i [[vertex_id]]) { return reinterpret_cast<const device float4 *>(reinterpret_cast<ulong>(a) + n)[i]; }
kernel void inGroup(device uint *a [[buffer(0)]], constant uint &n [[buffer(1)]], uint l [[thread_index_in_threadgroup]]) {
    threadgroup uint u[80]; u[l] = l; threadgroup_barrier(mem_flags::mem_threadgroup); a[l] = *reinterpret_cast<threadgroup uint *>(reinterpret_cast<ulong>(u) + n); }
kernel void plain(constant uint *a [[buffer(0)]], constant uint &n [[buffer(1)]], device uint *o [[buffer(2)]]) { o[0] = a[n]; }
METAL
"$d/mklib" "$d/numbers.metal" "$d/numbers.metallib" > /dev/null; bad=
asks() { FARM_ONLY=$1 FARM_SHOW=1 "$farm" "$d/numbers.metallib" 2>&1 | /usr/bin/grep -c "^slot 31\|^FAILED" || true; }
for f in inCompute inPixel inVertex; do [ "$(asks $f)" = 1 ] || bad="$bad $f"; done; for f in inGroup plain; do [ "$(asks $f)" = 0 ] || bad="$bad $f"; done
echo "== pointers as numbers: wrong: ${bad:-none}"; [ -z "$bad" ] || exit 1
cat > "$d/matrices.metal" <<'METAL'
#include <metal_stdlib>
#include <metal_simdgroup_matrix>
#include <metal_extended_vector>
using namespace metal;
#define ARGS device const half *h [[buffer(0)]], device const float *f [[buffer(1)]], device half *o [[buffer(2)]], device float *p [[buffer(3)]]
kernel void halves(ARGS) { simdgroup_half8x8 a, b; simdgroup_load(a, h, 8); simdgroup_load(b, h + 64, 8); simdgroup_store(a * b, o, 8); }
kernel void singles(ARGS) { simdgroup_float8x8 a, b; simdgroup_load(a, f, 8); simdgroup_load(b, f + 64, 8); simdgroup_store(a * b, p, 8); }
kernel void own(ARGS) { simdgroup_float8x8 a; simdgroup_load(a, f, 8, ulong2(1, 2), true); a.thread_elements()[1] += a.thread_elements()[0]; simdgroup_store(a, p, 8); }
kernel void foreign(ARGS) { simdgroup_float8x8 a; simdgroup_load(a, f, 8); p[0] = a.thread_elements()[2]; }
bfloat3 least(bfloat3, bfloat3) __asm("llvm.minnum.v3bf16"); bfloat most(bfloat, bfloat) __asm("llvm.maxnum.bf16"); bfloat4 sum(bfloat4, bfloat4, bfloat4) __asm("llvm.fmuladd.v4bf16");
kernel void ofBfloats(device bfloat4 *a [[buffer(0)]]) { a[0] = sum(a[1], a[2], a[3]); a[4].xyz = least(a[1].xyz, a[2].xyz); a[5].x = most(a[1].x, a[2].x); }
kernel void inLoop(ARGS, constant uint &n [[buffer(4)]]) { simdgroup_float8x8 a; simdgroup_load(a, f, 8); for (uint k = 0; k < (n & 1) + 1; ++k) a.thread_elements()[k] += 1; simdgroup_store(a, p, 8); }
kernel void longVector(ARGS, constant uint &n [[buffer(4)]]) { vec<half, 64> v = vec<half, 64>(half(0)); v[n & 63] = 3; o[0] = v[n >> 6 & 63]; }
kernel void longBesideMatrix(ARGS, constant uint &n [[buffer(4)]]) { vec<half, 64> v = vec<half, 64>(half(0)); v[n & 63] = 3; o[99] = v[n >> 6 & 63]; simdgroup_half8x8 a; simdgroup_load(a, h, 8); simdgroup_store(a, o, 8); }
kernel void sevenWide(ARGS, constant uint &n [[buffer(4)]]) { vec<float, 7> v = vec<float, 7>(1.0f); v[n % 7] = 3; p[0] = v[n % 5]; }
kernel void roundsOnce(device bfloat *a [[buffer(0)]]) { a[0] = a[1] * a[2] + a[3]; }
kernel void roundsTwice(device bfloat *a [[buffer(0)]]) { a[0] = a[1] * a[2]; a[4] = a[5] + a[3]; }
METAL
"$d/mklib" "$d/matrices.metal" "$d/matrices.metallib" > /dev/null; bad=
counts() { FARM_ONLY=$1 FARM_SHOW=1 "$farm" "$d/matrices.metallib" 2>&1 | /usr/bin/awk '/shfl/{s++} /mad\.f16/{h++} /mad\.f32/{f++} /^FAILED/{r++} END{printf "%d %d %d %d", s, h, f, r}'; }   # shuffles, sums of halves, of floats, refused
[ "$(counts halves)" = "10 14 0 0" ] || bad="$bad halves($(counts halves))"; [ "$(counts singles)" = "20 0 14 0" ] || bad="$bad singles($(counts singles))"
[ "$(counts own)" = "0 0 0 0" ] || bad="$bad own"; [ "$(counts foreign)" = "0 0 0 1" ] || bad="$bad foreign"; [ "$(counts ofBfloats)" = "0 0 4 0" ] || bad="$bad ofBfloats($(counts ofBfloats))"
why() { FARM_ONLY=$1 "$farm" "$d/matrices.metallib" 2>&1 | sed -n 's/^FAILED [^ ]* [^ ]*: -7 \(a [a-z]*\).*/\1/p' || true; }
[ "$(why longVector),$(why longBesideMatrix),$(why sevenWide),$(why inLoop)" = ",a number,a vector," ] || bad="$bad long($(why longVector),$(why longBesideMatrix),$(why sevenWide),$(why inLoop))"
rounds() { FARM_ONLY=$1 FARM_SHOW=1 "$farm" "$d/matrices.metallib" 2>&1 | /usr/bin/grep -c "sad.s32" || true; }
[ "$(rounds roundsOnce)$(rounds roundsTwice)" = 12 ] || bad="$bad rounds($(rounds roundsOnce),$(rounds roundsTwice))"
echo "== matrices, bfloats: wrong: ${bad:-none}"; [ -z "$bad" ] || exit 1

# Rows of a length that is no multiple of a half4: two stores side by side must not become one of 32-bit numbers. In an array of half4 they may.
cat > "$d/rows.metal" <<'EOT'
#include <metal_stdlib>
using namespace metal;
kernel void rows(const device half4 *a [[buffer(0)]], device char *o [[buffer(1)]], constant uint &bytes [[buffer(2)]], uint i [[thread_position_in_grid]]) { device half4 *p = (device half4 *)(o + ulong(i) * bytes); half4 x = a[i * 2], y = a[i * 2 + 1]; p[0] = x; p[1] = y; }
kernel void array(const device half4 *a [[buffer(0)]], device half4 *o [[buffer(1)]], uint i [[thread_position_in_grid]]) { half4 x = a[i * 2], y = a[i * 2 + 1]; device half4 *p = o + ulong(i) * 2; p[0] = x; p[1] = y; }
EOT
"$d/mklib" "$d/rows.metal" "$d/rows.metallib" > /dev/null; bad=
stores() { FARM_ONLY=$1 FARM_SHOW=1 "$farm" "$d/rows.metallib" 2>&1 | /usr/bin/grep -o 'sti*b[^ ]*untyped[^ ]*u[0-9]*\.[0-9]' | sed 's/.*\.u/u/' | tr '\n' ' ' || true; }
[ "$(stores rows)" = "u16.4 u16.4 " ] || bad="$bad rows($(stores rows))"; [ "$(stores array)" = "u32.4 " ] || bad="$bad array($(stores array))"
echo "== rows of an odd length: wrong: ${bad:-none}"; [ -z "$bad" ] || exit 1

# A blur that fetches all its texels first and then adds them up in pairs. In the compiler's usual order all of them live at once and go through private memory.
{ echo '#include <metal_stdlib>'; echo 'using namespace metal;'
  for n in 65 129 243; do
    echo "kernel void blur$n(texture2d<float> in [[texture(0)]], texture2d<float, access::write> out [[texture(1)]], constant float *w [[buffer(0)]], uint2 at [[thread_position_in_grid]]) {"
    echo 'constexpr sampler s(coord::pixel, filter::linear, address::clamp_to_edge); float2 p = float2(at) + 0.5f; float4 sum = 0;'
    for ((i = 0; i < n; ++i)); do echo "float4 t$i = in.sample(s, p + float2($((i - n / 2)).25f, 0));"; done
    for ((i = 0; i < n / 2; ++i)); do echo "sum += (t$i + t$((n - 1 - i))) * w[$i];"; done
    echo "out.write(sum + t$((n / 2)) * w[$((n / 2))], at); }"
  done; } > "$d/blur.metal"
"$d/mklib" "$d/blur.metal" "$d/blur.metallib" > /dev/null; bad=$(FARM_STATS=1 "$farm" "$d/blur.metallib" 2>&1 | /usr/bin/awk '$1 == "STAT"{n++; if ($6) printf "%s(%s bytes) ", $3, $6} END{if (n != 3) print "not all three tried"}')
echo "== wide blurs, registers in memory: wrong: ${bad:-none}"; [ -z "$bad" ] || exit 1

# A table of constants read at a place that each thread works out for itself is one read from the constant registers. As branches a float4 of 32 was 2208 instructions.
{ echo '#include <metal_stdlib>'; echo 'using namespace metal;'
  for n in 16 32 100; do
    printf 'constant float4 t%d[%d] = {' "$n" "$n"; for ((i = 0; i < n; ++i)); do printf '{%d.5,%d.25,%d,%d},' "$i" $((i * 3 % 7)) $((i * 5 % 11)) $((i * i % 13)); done; echo '};'
    echo "kernel void f$n(device float4 *o [[buffer(0)]], uint i [[thread_position_in_grid]]) { float4 x = 0; for (uint n = 0; n < 64; ++n) x += t$n[(i + n * 5) % $n]; o[i] = x; }"
  done; } > "$d/tables.metal"
"$d/mklib" "$d/tables.metal" "$d/tables.metallib" > /dev/null; bad=$(FARM_STATS=1 "$farm" "$d/tables.metallib" 2>&1 | /usr/bin/awk '$1 == "STAT"{n++; if ($5 > 200) printf "%s(%s instructions) ", $3, $5} END{if (n != 3) print "not all three tried"}')
echo "== tables of constants: wrong: ${bad:-none}"; [ -z "$bad" ] || exit 1

# Atomics. A counter for all threads: a thread group counts its threads (cbits), one of them goes to memory. From a fragment program too, where helper pixels do not
# count. And a float atomic in a program whose reciprocals crowd the registers: the variant without them moved out of the loop had lost the atomic without a word.
{ echo '#include <metal_stdlib>'; echo 'using namespace metal;'
  echo 'kernel void counter(device atomic_uint *a [[buffer(0)]]) { atomic_fetch_add_explicit(a, 1, memory_order_relaxed); }'
  echo 'fragment float4 pixels(float4 at [[position]], device atomic_uint *a [[buffer(0)]]) { if (at.x > 90) discard_fragment(); return atomic_fetch_add_explicit(a, 1, memory_order_relaxed); }'
  echo 'kernel void crowded(device atomic_float *sum [[buffer(0)]], const device float *in [[buffer(1)]], constant uint &many [[buffer(2)]], device float *out [[buffer(3)]], uint i [[thread_position_in_grid]]) {'
  echo 'float a = in[i], b = in[i + 1]; for (uint r = 0; r < many; ++r) {'; for ((i = 0; i < 56; ++i)); do echo "a = a / (b + $((i + 2)).0f) + float(r & $i);"; done
  echo '} out[i] = a; atomic_fetch_add_explicit(sum + (i & 63), a, memory_order_relaxed); }'; } > "$d/atomics.metal"
"$d/mklib" "$d/atomics.metal" "$d/atomics.metallib" > /dev/null; bad=
for f in counter:cbits pixels:cbits crowded:atomic.b.cmpxchg; do FARM_ONLY=${f%:*} FARM_SHOW=1 "$farm" "$d/atomics.metallib" 2>&1 | tr -d '\000' > "$d/out" || true; /usr/bin/grep -q "${f#*:}" "$d/out" && /usr/bin/grep -q "atomic\.b\." "$d/out" && ! /usr/bin/grep -q "^FAILED" "$d/out" || bad="$bad${f%:*} "; done
echo "== atomics: wrong: ${bad:-none}"; [ -z "$bad" ] || exit 1

# Groups and lists. A quad's sum without a loop of turns, one of 64 textures without a branch, helper threads for a program that has only a simd_sum, and the second of
# two samplers waits until the first has been read: (ss) in front of the mova1 in a branch (jp).
{ echo '#include <metal_stdlib>'; echo 'using namespace metal;'
  echo 'kernel void sums(device uint *out [[buffer(0)]], const device uint *in [[buffer(1)]], uint i [[thread_position_in_grid]]) { out[i] = quad_sum(in[i]); }'
  echo 'kernel void list(array<texture2d<float>, 64> t [[texture(0)]], device float4 *out [[buffer(0)]], uint2 i [[thread_position_in_grid]]) { out[i.x] = t[i.y & 63].read(i); }'
  echo 'fragment float4 edge(float4 at [[position]]) { return simd_sum(1u); }'
  echo 'kernel void two(texture2d<float> t [[texture(0)]], sampler a [[sampler(0)]], sampler b [[sampler(1)]], device float4 *out [[buffer(0)]], uint i [[thread_position_in_grid]]) { float2 p = i * 0.3f; float4 r; if (i % 3) r = t.sample(a, p); else r = t.sample(b, p); out[i] = r; }'
} > "$d/groups.metal"
"$d/mklib" "$d/groups.metal" "$d/groups.metallib" > /dev/null; bad=
for f in sums list edge two; do FARM_ONLY=$f FARM_SHOW=1 "$farm" "$d/groups.metallib" 2>&1 | tr -d '\000' > "$d/$f.out" || true; done
! /usr/bin/grep -q 'jump' "$d/sums.out" && /usr/bin/grep -q 'quad_shuffle\|brcst' "$d/sums.out" || bad="$bad sums"
/usr/bin/grep -q 'isam' "$d/list.out" && ! /usr/bin/grep -q '^br \|jump' "$d/list.out" || bad="$bad list"
/usr/bin/grep -q 'helper threads take part' "$d/edge.out" || bad="$bad edge"
/usr/bin/grep 'mova1' "$d/two.out" | /usr/bin/grep '(jp)' | /usr/bin/grep -q '(ss)' || bad="$bad two"
echo "== groups: wrong: ${bad:-none}"; [ -z "$bad" ] || exit 1

# A buffer the shader only reads, and no other argument reaches (Apple's compiler promises it), goes through the texture path: isam, two to three times as fast as
# ldib (tools/bufread). Not where the program wants to see what others write: coherent, volatile, atomic, or a barrier for device memory (tools/rereads).
cat > "$d/reads.metal" <<'METAL'
#include <metal_stdlib>
using namespace metal;
#define B device float *b [[buffer(1)]], uint i [[thread_position_in_grid]]
kernel void fast_plain(device const float *a [[buffer(0)]], B) { b[i] = a[i + 1]; }
kernel void fast_unwritten(device float *a [[buffer(0)]], B) { b[i] = a[i + 1]; }
kernel void fast_bytes(device const uchar *a [[buffer(0)]], B) { b[i] = a[i + 1]; }
kernel void fast_groupbarrier(device const float *a [[buffer(0)]], B) { float x = a[i + 1]; b[i] = x; threadgroup_barrier(mem_flags::mem_threadgroup); b[i + 9] = a[i + 2]; }
kernel void fast_pair(device const ushort2 *a [[buffer(0)]], B) { ushort2 v = a[i + 1]; b[i] = v.x * v.y; }
kernel void slow_written(device float *a [[buffer(0)]], B) { b[i] = a[i + 1]; a[i] = 1; }
kernel void slow_coherent(device const coherent float *a [[buffer(0)]], B) { b[i] = a[i + 1]; }
kernel void slow_volatile(device const volatile float *a [[buffer(0)]], B) { b[i] = a[i + 1]; }
kernel void slow_atomic(device const atomic_uint *a [[buffer(0)]], B) { b[i] = atomic_load_explicit(a + i, memory_order_relaxed); }
kernel void slow_barrier(device const float *a [[buffer(0)]], B) { float x = a[i + 1]; b[i] = x; threadgroup_barrier(mem_flags::mem_device); b[i + 9] = a[i + 2]; }
METAL
"$d/mklib" "$d/reads.metal" "$d/reads.metallib" > /dev/null; bad=
for f in $(sed -n 's/^kernel void \([a-z_]*\).*/\1/p' "$d/reads.metal"); do
  FARM_ONLY=$f FARM_SHOW=1 "$farm" "$d/reads.metallib" 2>&1 | tr -d '\000' > "$d/$f.out" || true
  case $f in fast_*) /usr/bin/grep -q '^isam\|)isam' "$d/$f.out" && ! /usr/bin/grep -q 'ldib' "$d/$f.out" || bad="$bad $f";; *) /usr/bin/grep -q 'ldib' "$d/$f.out" && ! /usr/bin/grep -q 'isam' "$d/$f.out" || bad="$bad $f";; esac
done
/usr/bin/grep -q 'isam.*(u32)(x)' "$d/fast_pair.out" || bad="$bad pair"
echo "== reads: wrong: ${bad:-none}"; [ -z "$bad" ] || exit 1

# Copies a SIMD group shares out among its threads: 22 ways in and out of threadgroup memory. What they write is compared on the tablet (tools/simdcopy).
"$d/mklib" "$here/../simdcopy/copies.metal" "$d/stand-in.metallib" > /dev/null; python3 -I "$here/../simdcopy/rename.py" "$d/stand-in.metallib" "$d/copies.metallib" > /dev/null
bad=$("$farm" "$d/copies.metallib" 2>&1 | /usr/bin/grep "^FAILED" | head -2 || true); [ "$("$farm" "$d/copies.metallib" 2>&1 | /usr/bin/grep -c "^== 22 functions, 0 failed" || true)" = 1 ] || bad="$bad not 22"
echo "== shared copies: wrong: ${bad:-none}"; [ -z "$bad" ] || exit 1
# Vectors of 32, 64 and 128 numbers in 15 ways. In inAnArray the array's branches are too many for the compiler: it goes on with the array in memory.
sed '/^WIDTHS(/d' "$here/../longvec/longvec.metal" > "$d/long.metal"; echo 'ALL(half, 64) ALL(bfloat, 32) ONE(built, uchar, 128)' >> "$d/long.metal"; "$d/mklib" "$d/long.metal" "$d/long.metallib" > /dev/null
bad=$("$farm" "$d/long.metallib" 2>&1 | /usr/bin/awk '/^FAILED/ && f++ < 2{print} /^== /{n=$2} END{if (n != 31) print "not all of 31 tried"}' || true)
echo "== long vectors: wrong: ${bad:-none}"; [ -z "$bad" ] || exit 1

# A store through a pointer that is surely null carries an alignment of 4 GiB: such a program does nothing there and works everywhere else. And the level a texture
# would be read at (calculate_clamped_lod), with a sampler that is chosen while the shader runs: one of the two was taken whatever the choice.
cat > "$d/small.metal" <<'EOT'
#include <metal_stdlib>
using namespace metal;
struct V { float4 p [[position]]; float2 uv; };
kernel void nowhere(device uint *a [[buffer(0)]], constant uint &n [[buffer(1)]], uint i [[thread_position_in_grid]]) { if (i < n) { device uint *p = nullptr; *p = i; } a[i] = 1; }
kernel void nowhereByte(device uint *a [[buffer(0)]], constant uint &n [[buffer(1)]], uint i [[thread_position_in_grid]]) { if (i < n) { device uchar *p = nullptr; *p = i; } a[i] = 1; }
kernel void nowhereInGroup(device uint *a [[buffer(0)]], constant uint &n [[buffer(1)]], uint i [[thread_position_in_grid]]) { if (i < n) { threadgroup uint *p = nullptr; *p = i; } a[i] = 1; }
fragment float4 levelChosen(V v [[stage_in]], texture2d<float> t [[texture(0)]], sampler s [[sampler(0)]], sampler r [[sampler(1)]], constant uint &n [[buffer(0)]]) { sampler q = n > 3 ? s : r; return float4(t.calculate_clamped_lod(q, v.uv), t.calculate_unclamped_lod(q, v.uv), 0, 1); }
EOT
"$d/mklib" "$d/small.metal" "$d/small.metallib" > /dev/null; bad=
for f in nowhere nowhereByte nowhereInGroup; do FARM_ONLY=$f "$farm" "$d/small.metallib" 2>&1 | /usr/bin/grep -q "^FAILED" && bad="$bad $f"; done
asked=$(FARM_ONLY=levelChosen FARM_SHOW=1 "$farm" "$d/small.metallib" 2>&1 | /usr/bin/grep -c "^getlod" || true); [ "$asked" = 2 ] || bad="$bad levelChosen($asked)"   # one lookup for each of the two samplers
echo "== stores to nowhere, levels: wrong: ${bad:-none}"; [ -z "$bad" ] || exit 1

# Three textures in a row, each chosen by what the one before it gave: every one of them differs between the threads and is taken thread by thread. The third was not.
cat > "$d/chain.metal" << 'EOT'
#include <metal_stdlib>
using namespace metal;
struct Bag { array<texture2d<float>, 16> color [[id(0)]]; array<texture2d<uint>, 16> pick [[id(16)]]; };
struct V { float4 p [[position]]; uint n [[flat]]; };
kernel void chainRead(constant Bag &bag [[buffer(0)]], constant uint2 &at [[buffer(1)]], device uint *which [[buffer(2)]], device float4 *out [[buffer(3)]], uint id [[thread_position_in_grid]]) {
    const uint second = bag.pick[which[id] & 15].read(at).x, third = bag.pick[second & 15].read(at).x;
    out[id] = bag.color[third & 15].read(at);
}
fragment float4 chainSample(V v [[stage_in]], constant Bag &bag [[buffer(0)]], constant uint2 &at [[buffer(1)]], sampler s [[sampler(0)]]) {
    const uint second = bag.pick[v.n & 15].read(at).x, third = bag.pick[second & 15].read(at).x;
    return bag.color[third & 15].sample(s, float2(at), level(0));
}
EOT
"$d/mklib" "$d/chain.metal" "$d/chain.metallib" > /dev/null; bad=
for f in chainRead chainSample; do
  own=$(FARM_ONLY=$f FARM_SHOW=1 "$farm" "$d/chain.metallib" 2>&1 | /usr/bin/grep -cE "^(\([a-z0-9]*\))*(isam|sam|saml)\.s2en\.nonuniform" || true); [ "$own" = 3 ] || bad="$bad $f($own of 3)"
done
echo "== textures chosen by textures: wrong: ${bad:-none}"; [ -z "$bad" ] || exit 1

# How far a pixel is from its triangle's corners ([[barycentric_coord]]). The chip may start a triangle at any of its corners, so the vertex shader hands on each vertex's
# number, flat and to be read at the corners (joined.cpp). Without the numbers the two may not fit together. tools/barytest looks at the pixels, on the tablet.
awk '/@R"\(/{f=1;next} /^\)";/{f=0} f' "$here/../barytest/barytest.mm" > "$d/corners.txt"; joined=$d/joined; bad=
[ $# -gt 1 ] && joined=$2 || PROGRAM=joined bash "$here/build.sh" "$joined" 2> /dev/null
for kind in center_perspective center_no_perspective centroid_perspective sample_no_perspective; do
  sed "s/KIND/$kind/g; s/MIDDLE/center_perspective/g" "$d/corners.txt" > "$d/corners.metal"; "$d/mklib" "$d/corners.metal" "$d/corners.metallib" > /dev/null
  for f in fs two; do
    text=$("$joined" "$d/corners.metallib" vs $f || true)
    /usr/bin/grep -q "first_corner) mask 3 flat" <<< "$text" && /usr/bin/grep -q "each_corner) mask 3 spread" <<< "$text" && /usr/bin/grep -q "^joined" <<< "$text" || bad="$bad $kind/$f"
    ! JOINED_PLAIN=1 "$joined" "$d/corners.metallib" vs $f > /dev/null || bad="$bad $kind/$f(without-numbers)"
  done
done
echo "== the corners of a triangle: wrong: ${bad:-none}"; [ -z "$bad" ] || exit 1

# A thread's and its group's numbers asked for by a function instead of an argument of the kernel. Apple's compiler makes such a call from nobody else's source, so
# the system's own filters are the test: eight of them were refused.
image=/System/Library/PrivateFrameworks/CMImaging.framework/Versions/A/Resources/default.metallib
"$farm" $image > "$d/image.txt" 2>&1 || true; bad=$(sed -n 's/^FAILED [^ ]* \([^ ]*\): .*intrinsic: air\.get_.*/\1/p' "$d/image.txt" | tr '\n' ' '); /usr/bin/grep -q "^== [1-9][0-9]* functions" "$d/image.txt" || bad="$image not read"
echo "== numbers of their own, by a function: wrong: ${bad:-none}"; [ -z "$bad" ] || exit 1
# Kernels that take their attributes through a description: SceneKit moves its characters with them.
scene=/System/Library/Frameworks/SceneKit.framework/Versions/A/Resources/default.metallib
"$farm" $scene > "$d/scene.txt" 2>&1 || true; bad=$(sed -nE 's/^FAILED [^ ]* ([^ ]*): .*(metadata for arg [0-9]+ \([a-z]|attribute [0-9]).*/\1/p' "$d/scene.txt" | tr '\n' ' '); /usr/bin/grep -q "^== [1-9][0-9]* functions" "$d/scene.txt" || bad="$scene not read"
echo "== kernels with attributes: wrong: ${bad:-none}"; [ -z "$bad" ] || exit 1
# Copies and clears go in the largest whole numbers that fit their address. A struct of 6 bytes was written as a word beside its place, one of 80 bytes was cleared
# byte by byte, and a clear of more than 4 KB refused.
cat > "$d/memory.metal" <<'METAL'
#include <metal_stdlib>
using namespace metal;
struct Six { ushort a[3]; }; struct Light { float3 pos; float range; float4 colour; uint kind; float a[6]; }; struct Big { float a[1500]; };
kernel void copySix(device Six *o [[buffer(0)]], device const Six *i [[buffer(1)]], uint t [[thread_position_in_grid]]) { o[t] = i[t]; }
kernel void clearLight(device Light *o [[buffer(0)]], uint t [[thread_position_in_grid]]) { o[t] = Light{}; }
kernel void clearBig(device Big *o [[buffer(0)]], uint t [[thread_position_in_grid]]) { o[t] = Big{}; }
METAL
"$d/mklib" "$d/memory.metal" "$d/memory.metallib" > /dev/null; bad=
stores() { FARM_ONLY=$1 FARM_SHOW=1 "$farm" "$d/memory.metallib" 2>&1 | /usr/bin/grep -c "^.*stib.*$2" || true; }
[ "$(stores copySix 'u32')" = 0 ] && [ "$(stores copySix 'u16')" -gt 0 ] || bad="$bad copySix"; n=$(stores clearLight ''); [ "$n" -gt 0 ] && [ "$n" -le 20 ] || bad="$bad clearLight($n)"
[ "$(stores clearBig '')" -gt 0 ] || bad="$bad clearBig"
echo "== copies and clears: wrong: ${bad:-none}"; [ -z "$bad" ] || exit 1
# What all threads read alike through a pointer in an argument buffer is read before them, once: the thread is left with one addition, in a loop too (Mesa patch 0021).
cat > "$d/pointers.metal" <<'METAL'
#include <metal_stdlib>
using namespace metal;
struct U { float t, s; uint n; }; struct A { constant U *u; constant float *v; device U *may; };
kernel void nothing(device float *o [[buffer(0)]], uint id [[thread_position_in_grid]]) { o[id] = id; }
kernel void straight(device float *o [[buffer(0)]], constant A &p [[buffer(1)]], uint id [[thread_position_in_grid]]) { o[id] = id + sin(p.u->t) * cos(p.u->s) + p.v[3]; }
kernel void inLoop(device float *o [[buffer(0)]], constant A &p [[buffer(1)]], uint id [[thread_position_in_grid]]) { float a = id; uint i = 0; do a = a * 0.5f + sin(p.u->t) * p.v[3]; while (++i < p.u->n); o[id] = a; }
kernel void guarded(device float *o [[buffer(0)]], constant A &p [[buffer(1)]], uint id [[thread_position_in_grid]]) { o[id] = id > 7 ? p.may->t : 0; }
METAL
"$d/mklib" "$d/pointers.metal" "$d/pointers.metallib" > /dev/null; bad=
reads() { FARM_ONLY=$1 FARM_SHOW=1 "$farm" "$d/pointers.metallib" 2>&1 | awk '/shpe/{n = 0} /ldg/{n++} END{print n + 0}'; }      # by each thread: "shpe" ends the part before them
for k in straight inLoop; do n=$(reads $k); [ "$n" = 0 ] || bad="$bad $k($n)"; done; [ "$(reads guarded)" -gt 0 ] || bad="$bad guarded"
echo "== reads through pointers: wrong: ${bad:-none}"; [ -z "$bad" ] || exit 1
# Reads and writes in turn: the reads of another buffer do not wait for the writes (one wait for all of them), those of the same buffer stay behind them.
cat > "$d/order.metal" <<'EOT'
#include <metal_stdlib>
using namespace metal;
struct Wide { float4 v[5]; };
kernel void inTurn(const device Wide *a [[buffer(0)]], device Wide *o [[buffer(1)]], uint i [[thread_position_in_grid]]) { for (int k = 0; k < 5; ++k) o[i].v[k] = a[i].v[k] * 2; }
kernel void sameBuffer(device Wide *o [[buffer(1)]], constant uint *at [[buffer(2)]], uint i [[thread_position_in_grid]]) { for (int k = 0; k < 4; ++k) o[i].v[at[k]] = o[i].v[at[k + 4]] * 2; }
EOT
"$d/mklib" "$d/order.metal" "$d/order.metallib" > /dev/null; bad=
turns() { FARM_ONLY=$1 FARM_SHOW=1 "$farm" "$d/order.metallib" 2>&1 | awk '/stib/{w = 1} /isam|ldib/{if (w) n++; w = 0} END{print n + 0}'; }      # how often a read comes after a write
[ "$(turns inTurn)" = 0 ] || bad="$bad inTurn($(turns inTurn))"; [ "$(turns sameBuffer)" = 3 ] || bad="$bad sameBuffer($(turns sameBuffer))"
echo "== reads and writes in turn: wrong: ${bad:-none}"; [ -z "$bad" ] || exit 1
known="image_atomic_ulong m_mesh m_object raster_rate ray_query t_tile v_tessellation"
mkdir "$d/words"; python3 -I "$here/words.py" > "$d/words.txt"; "$d/mklib" "$d/words.txt" "$d/words/" > /dev/null
find "$d/words" -name '*.metallib' -print0 | xargs -0 -P 4 -n 60 "$farm" > "$d/out" 2>&1 || true
seen=$(awk '/^== /{n+=$2} END{print n+0}' "$d/out"); all=$(ls "$d/words" | wc -l | tr -d ' ')
sed -n 's/^FAILED \([a-z0-9_]*\)\.metallib.*/\1/p' "$d/out" | sort > "$d/refused"; tr ' ' '\n' <<< "$known" | sort > "$d/known"
echo "== $seen of $all small shaders looked at, $(wc -l < "$d/refused" | tr -d ' ') refused, $(wc -l < "$d/known" | tr -d ' ') of them known"
[ "$seen" = "$all" ] || { echo "the compiler died on one"; exit 1; }
new=$(comm -23 "$d/refused" "$d/known"); [ -z "$new" ] || { echo "refused:" $new; exit 1; }
echo "shaderfarm test: all good"
