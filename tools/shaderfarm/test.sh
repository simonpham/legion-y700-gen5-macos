#!/bin/bash
# tools/shaderfarm/test.sh [PROGRAM]: compiles two sets of shaders with our compiler (PROGRAM: a finished shaderfarm, else it is built). Runs on this Mac, in about a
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
METAL
"$d/mklib" "$d/texels.metal" "$d/texels.metallib" > /dev/null; bad=
slots() { FARM_ONLY=$1 FARM_SHOW=1 "$farm" "$d/texels.metallib" 2>&1 | /usr/bin/grep '^slot ' || true; }
[ "$(slots cubeRead)" = "slot 33: texture 0 from level 0, an array" ] || bad="$bad cubeRead"; [ "$(slots cubeWrite)" = "slot 35: texture 2 from level 0, an array" ] || bad="$bad cubeWrite"
[ "$(slots levelTwo)" = "slot 37: texture 0 from level 2" ] || bad="$bad levelTwo"; [ -z "$(slots none)" ] || bad="$bad none"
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

# Copies a SIMD group shares out among its threads: 22 ways in and out of threadgroup memory. What they write is compared on the tablet (tools/simdcopy).
"$d/mklib" "$here/../simdcopy/copies.metal" "$d/stand-in.metallib" > /dev/null; python3 -I "$here/../simdcopy/rename.py" "$d/stand-in.metallib" "$d/copies.metallib" > /dev/null
bad=$("$farm" "$d/copies.metallib" 2>&1 | /usr/bin/grep "^FAILED" | head -2 || true); [ "$("$farm" "$d/copies.metallib" 2>&1 | /usr/bin/grep -c "^== 22 functions, 0 failed" || true)" = 1 ] || bad="$bad not 22"
echo "== shared copies: wrong: ${bad:-none}"; [ -z "$bad" ] || exit 1
# Vectors of 32, 64 and 128 numbers in 15 ways. In inAnArray the array's branches are too many for the compiler: it goes on with the array in memory.
sed '/^WIDTHS(/d' "$here/../longvec/longvec.metal" > "$d/long.metal"; echo 'ALL(half, 64) ALL(bfloat, 32) ONE(built, uchar, 128)' >> "$d/long.metal"; "$d/mklib" "$d/long.metal" "$d/long.metallib" > /dev/null
bad=$("$farm" "$d/long.metallib" 2>&1 | /usr/bin/awk '/^FAILED/ && f++ < 2{print} /^== /{n=$2} END{if (n != 31) print "not all of 31 tried"}' || true)
echo "== long vectors: wrong: ${bad:-none}"; [ -z "$bad" ] || exit 1
known="f_bary image_atomic_ulong m_mesh m_object raster_rate ray_query t_tile v_tessellation"
mkdir "$d/words"; python3 -I "$here/words.py" > "$d/words.txt"; "$d/mklib" "$d/words.txt" "$d/words/" > /dev/null
find "$d/words" -name '*.metallib' -print0 | xargs -0 -P 4 -n 60 "$farm" > "$d/out" 2>&1 || true
seen=$(awk '/^== /{n+=$2} END{print n+0}' "$d/out"); all=$(ls "$d/words" | wc -l | tr -d ' ')
sed -n 's/^FAILED \([a-z0-9_]*\)\.metallib.*/\1/p' "$d/out" | sort > "$d/refused"; tr ' ' '\n' <<< "$known" | sort > "$d/known"
echo "== $seen of $all small shaders looked at, $(wc -l < "$d/refused" | tr -d ' ') refused, $(wc -l < "$d/known" | tr -d ' ') of them known"
[ "$seen" = "$all" ] || { echo "the compiler died on one"; exit 1; }
new=$(comm -23 "$d/refused" "$d/known"); [ -z "$new" ] || { echo "refused:" $new; exit 1; }
echo "shaderfarm test: all good"
