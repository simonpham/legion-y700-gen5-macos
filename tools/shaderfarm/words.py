#!/usr/bin/env python3
"""tools/shaderfarm/words.py > words.txt: one small shader for each function of Metal's standard library (and for some everyday code from which Apple's compiler makes
functions of its own), for mklib and shaderfarm: which of them does our compiler not know? Shaders are separated by lines "//// NAME"."""
HEAD = '#include <metal_stdlib>\nusing namespace metal;\n'
out = []
def add(name, code): out.append((name, HEAD + code))
def kern(name, body, args=''):
    add(name, 'kernel void w(device float4 *f [[buffer(0)]], device uint4 *u [[buffer(1)]], device int4 *s [[buffer(2)]], device half4 *h [[buffer(3)]],\n'
        '  device ushort4 *us [[buffer(4)]], device short4 *ss [[buffer(5)]], device ulong2 *ul [[buffer(6)]], device long2 *sl [[buffer(7)]],\n'
        '  device uchar4 *uc [[buffer(8)]], device char4 *sc [[buffer(9)]]%s, uint i [[thread_position_in_grid]])\n{ %s }\n' % (args, body))
F = {'float': 'f', 'half': 'h'}
I = {'uint': 'u', 'int': 's', 'ushort': 'us', 'short': 'ss', 'ulong': 'ul', 'long': 'sl', 'uchar': 'uc', 'char': 'sc'}
for t, b in F.items():
    for fn in 'abs acos acosh asin asinh atan atanh ceil cos cosh cospi exp exp10 exp2 fabs floor fract log log10 log2 rint round rsqrt saturate sign sin sinh sinpi sqrt tan tanh tanpi trunc'.split():
        kern(f'{fn}_{t}', f'{b}[i] = {fn}({b}[i]);')
        if t == 'float': kern(f'precise_{fn}', f'f[i] = precise::{fn}(f[i]);') if fn not in ('sign', 'saturate', 'fabs') else None
    for fn in 'atan2 copysign fdim fmax fmin fmod max min pow powr step nextafter'.split(): kern(f'{fn}_{t}', f'{b}[i] = {fn}({b}[i], {b}[i + 1]);')
    for fn in 'clamp fma mix smoothstep fmin3 fmax3 fmedian3 max3 min3 median3'.split(): kern(f'{fn}_{t}', f'{b}[i] = {fn}({b}[i], {b}[i + 1], {b}[i + 2]);')
    for fn in 'isfinite isinf isnan isnormal signbit'.split(): kern(f'{fn}_{t}', f'u[i] = uint4({fn}({b}[i]));')
    for fn in 'isordered isunordered'.split(): kern(f'{fn}_{t}', f'u[i] = uint4({fn}({b}[i], {b}[i + 1]));')
    kern(f'frexp_{t}', f'int4 e; {b}[i] = frexp({b}[i], e); s[i] = e;'); kern(f'ldexp_{t}', f'{b}[i] = ldexp({b}[i], s[i]);'); kern(f'ilogb_{t}', f's[i] = ilogb({b}[i]);')
    kern(f'modf_{t}', f'{t}4 w; {b}[i] = modf({b}[i], w); {b}[i + 1] = w;'); kern(f'sincos_{t}', f'{t}4 c; {b}[i] = sincos({b}[i], c); {b}[i + 1] = c;')
    for fn in 'length length_squared'.split(): kern(f'{fn}_{t}', f'{b}[i].x = {fn}({b}[i].xyz);')
    for fn in 'dot distance distance_squared'.split(): kern(f'{fn}_{t}', f'{b}[i].x = {fn}({b}[i].xyz, {b}[i + 1].xyz);')
    kern(f'cross_{t}', f'{b}[i].xyz = cross({b}[i].xyz, {b}[i + 1].xyz);'); kern(f'normalize_{t}', f'{b}[i].xyz = normalize({b}[i].xyz);')
    kern(f'reflect_{t}', f'{b}[i].xyz = reflect({b}[i].xyz, {b}[i + 1].xyz);'); kern(f'refract_{t}', f'{b}[i].xyz = refract({b}[i].xyz, {b}[i + 1].xyz, {b}[i].w);')
    kern(f'faceforward_{t}', f'{b}[i].xyz = faceforward({b}[i].xyz, {b}[i + 1].xyz, {b}[i + 2].xyz);')
    kern(f'matrix_{t}', f'{t}4x4 m({b}[i], {b}[i + 1], {b}[i + 2], {b}[i + 3]); {b}[i] = transpose(m) * {b}[i] * determinant(m);'); kern(f'matmat_{t}', f'{t}4x4 m({b}[i], {b}[i + 1], {b}[i + 2], {b}[i + 3]); m = m * m; {b}[i] = m[i & 3];')
for t, b in I.items():
    n = 2 if 'long' in t else 4; un = 'u' in t[:1]; U = t if un else 'u' + t
    for fn in 'abs clz ctz popcount reverse_bits'.split(): kern(f'{fn}_{t}', f'{b}[i] = {t}{n}({fn}({b}[i]));')
    for fn in 'absdiff addsat subsat hadd rhadd max min mulhi rotate'.split(): kern(f'{fn}_{t}', f'{b}[i] = {t}{n}({fn}({b}[i], {b}[i + 1]));')
    for fn in 'clamp madhi madsat max3 min3 median3'.split(): kern(f'{fn}_{t}', f'{b}[i] = {fn}({b}[i], {b}[i + 1], {b}[i + 2]);')
    kern(f'div_{t}', f'{b}[i] = {b}[i] / {b}[i + 1];'); kern(f'rem_{t}', f'{b}[i] = {b}[i] % {b}[i + 1];'); kern(f'shift_{t}', f'{b}[i] = ({b}[i] << {b}[i + 1]) ^ ({b}[i] >> {b}[i + 2]);')
    kern(f'extract_{t}', f'{b}[i] = extract_bits({b}[i], u[i].x, u[i].y);'); kern(f'insert_{t}', f'{b}[i] = insert_bits({b}[i], {b}[i + 1], u[i].x, u[i].y);')
    # what the compiler makes of everyday code
    kern(f'a_minus_b_or_0_{t}', f'{b}[i] = select({t}{n}(0), {t}{n}({b}[i] - {b}[i + 1]), {b}[i] > {b}[i + 1]);'); kern(f'scalar_minus_or_0_{t}', f'{t} a = {b}[i].x, c = {b}[i].y; {b}[i].x = a > c ? a - c : 0;')
    kern(f'max_minus_{t}', f'{b}[i] = max({b}[i], {b}[i + 1]) - {b}[i + 1];'); kern(f'plus_or_full_{t}', f'{t} a = {b}[i].x, c = {b}[i].y, r = a + c; {b}[i].x = r < a ? {t}(~{t}(0)) : r;')
    kern(f'min_of_not_{t}', f'{t} a = {b}[i].x, c = {b}[i].y; {b}[i].x = {t}(a + min({t}(~a), c));'); kern(f'funnel_{t}', f'uint k = u[i].x & 7; {b}[i].x = {t}(({b}[i].x << k) | ({U}({b}[i].y) >> ((8 * sizeof({t}) - k) & (8 * sizeof({t}) - 1))));')
    kern(f'bits_loop_{t}', f'{U} a = {U}({b}[i].x); uint c = 0; while (a) {{ a &= a - 1; ++c; }} u[i].x = c;'); kern(f'carry_{t}', f'{t} a = {b}[i].x, c = {b}[i].y; u[i].x = {t}(a + c) < a;')
    kern(f'to_float_{t}', f'f[i].xy = float2({b}[i].xy);'); kern(f'from_float_{t}', f'{b}[i].xy = {t}2(f[i].xy);'); kern(f'to_half_{t}', f'h[i].xy = half2({b}[i].xy);'); kern(f'from_half_{t}', f'{b}[i].xy = {t}2(h[i].xy);')
for fn, to in (('mad24', 'uint'), ('mul24', 'uint')): kern(fn, 'u[i] = %s;' % ('mad24(u[i], u[i + 1], u[i + 2])' if fn == 'mad24' else 'mul24(u[i], u[i + 1])'))
for p, n in (('unorm4x8', 4), ('snorm4x8', 4), ('unorm2x16', 2), ('snorm2x16', 2), ('unorm10a2', 4), ('unorm565', 3)):
    c = 'xyzw'[:n]
    kern(f'pack_{p}', f'u[i].x = pack_float_to_{p}(f[i].{c});'); kern(f'unpack_{p}', f'f[i].{c} = unpack_{p}_to_float({"ushort(u[i].x)" if p == "unorm565" else "u[i].x"});'); kern(f'pack_half_{p}', f'u[i].x = pack_half_to_{p}(h[i].{c});'); kern(f'unpack_half_{p}', f'h[i].{c} = unpack_{p}_to_half({"ushort(u[i].x)" if p == "unorm565" else "u[i].x"});') if '16' not in p else None
for name, body in {'as_type_f16': 'u[i].x = as_type<uint>(h[i].xy); h[i + 1].xy = as_type<half2>(u[i].y);', 'as_type_8': 'u[i].x = as_type<uint>(uc[i]); uc[i + 1] = as_type<uchar4>(f[i].x);', 'as_type_64': 'ul[i].x = as_type<ulong>(u[i].xy); u[i].zw = as_type<uint2>(ul[i].y);',
                   'any_all': 'u[i].x = any(f[i] > 0) + 2 * all(f[i] < f[i + 1]);', 'select_f': 'f[i] = select(f[i], f[i + 1], u[i] > 3);',
                   'packed': 'device packed_float3 *p = (device packed_float3 *)f; p[i] = p[i + 1] * 2;', 'bool_vec': 'bool4 b = f[i] > 1; u[i] = uint4(!b || (u[i] > 2));', 'switch_': 'switch (u[i].x) { case 0: f[i] = 1; break; case 1: f[i] = 2; case 7: f[i] += 3; break; case 900: return; default: f[i] = 0; }',
                   'local_array': 'float a[16]; for (uint k = 0; k < 16; ++k) a[k] = f[k].x; f[i].x = a[u[i].x & 15];', 'const_array': 'const float a[5] = {1, 5, 2, 9, 4}; f[i].x = a[u[i].x % 5];', 'struct_copy': 'struct T { float4 a[9]; uint b; }; device T *t = (device T *)f; t[i] = t[i + 1];',
                   'memcpy_big': 'struct T { float4 a[600]; }; device T *t = (device T *)f; t[i] = t[i + 1];', 'fc_mod': 'f[i] = fmod(f[i], 3.0f) + f[i] / 0.0f;'}.items(): kern(name, body)
for t, a, n in (('uint', 'atomic_uint', 'u'), ('int', 'atomic_int', 's')):
    for sp in ('device', 'threadgroup'):
        for fn in 'add and max min or sub xor'.split(): kern(f'atomic_{fn}_{t}_{sp}', f'{n}[i].x = atomic_fetch_{fn}_explicit(&a[i & 3], {n}[i].y, memory_order_relaxed);', f', {sp} {a} *a [[{"buffer(10)" if sp == "device" else "threadgroup(0)"}]]')
        kern(f'atomic_exchange_{t}_{sp}', f'{n}[i].x = atomic_exchange_explicit(&a[i & 3], {n}[i].y, memory_order_relaxed);', f', {sp} {a} *a [[{"buffer(10)" if sp == "device" else "threadgroup(0)"}]]')
        kern(f'atomic_cas_{t}_{sp}', f'{t} e = {n}[i].x; {n}[i].y = atomic_compare_exchange_weak_explicit(&a[i & 3], &e, {n}[i].z, memory_order_relaxed, memory_order_relaxed); {n}[i].x = e;', f', {sp} {a} *a [[{"buffer(10)" if sp == "device" else "threadgroup(0)"}]]')
kern('atomic_float_add', 'f[i].x = atomic_fetch_add_explicit(&a[i & 3], f[i].y, memory_order_relaxed);', ', device atomic_float *a [[buffer(10)]]')
kern('atomic_float_cas', 'float e = f[i].x; u[i].y = atomic_compare_exchange_weak_explicit(&a[i & 3], &e, f[i].z, memory_order_relaxed, memory_order_relaxed);', ', device atomic_float *a [[buffer(10)]]')
for fn in 'min max'.split(): kern(f'atomic_{fn}_ulong', f'atomic_{fn}_explicit(&a[i & 3], ul[i].y, memory_order_relaxed);', ', device atomic_ulong *a [[buffer(10)]]')
for g in ('simd', 'quad'):
    for t, b in (('float', 'f'), ('half', 'h'), ('uint', 'u'), ('int', 's'), ('ushort', 'us'), ('uchar', 'uc')):
        for fn in 'sum product min max prefix_inclusive_sum prefix_exclusive_sum prefix_inclusive_product prefix_exclusive_product broadcast_first'.split(): kern(f'{g}_{fn}_{t}', f'{b}[i] = {g}_{fn}({b}[i]);')
        kern(f'{g}_broadcast_{t}', f'{b}[i] = {g}_broadcast({b}[i], 2);'); kern(f'{g}_shuffle_{t}', f'{b}[i] = {g}_shuffle({b}[i], ushort(u[i].x & 3));')
        for d in ('up', 'down'): kern(f'{g}_shuffle_{d}_{t}', f'{b}[i] = {g}_shuffle_{d}({b}[i], 1);'); kern(f'{g}_rotate_{d}_{t}', f'{b}[i] = {g}_shuffle_rotate_{d}({b}[i], 1);'); kern(f'{g}_fill_{d}_{t}', f'{b}[i] = {g}_shuffle_and_fill_{d}({b}[i], {b}[i + 1], 1);')
        if t in ('uint', 'int', 'ushort', 'uchar'):
            for fn in 'and or xor'.split(): kern(f'{g}_{fn}_{t}', f'{b}[i] = {g}_{fn}({b}[i]);')
    for fn in 'all any'.split(): kern(f'{g}_{fn}', f'u[i].x = {g}_{fn}(u[i].x > 3);')
    kern(f'{g}_ballot', f'u[i].x = uint({g}_ballot(u[i].x > 3).all()); u[i].y = {g}_is_first();' if g == 'simd' else f'u[i].x = uint({g}_ballot(u[i].x > 3).all()); u[i].y = {g}_is_first();')
kern('simd_ids', 'u[i] = uint4(a, b, c, d);', ', uint a [[simdgroup_index_in_threadgroup]], uint b [[thread_index_in_simdgroup]], uint c [[threads_per_simdgroup]], uint d [[simdgroups_per_threadgroup]]')
kern('barriers', 't[i & 7] = u[i].x; threadgroup_barrier(mem_flags::mem_threadgroup | mem_flags::mem_device | mem_flags::mem_texture); u[i].y = t[(i + 1) & 7]; simdgroup_barrier(mem_flags::mem_threadgroup);', ', threadgroup uint *t [[threadgroup(0)]]')
# textures
S = 'constexpr sampler q(filter::linear, mip_filter::linear, address::repeat); constexpr sampler z(compare_func::less, filter::linear);'
T = {'1d': ('texture1d<%s>', 'f[i].x', None), '2d': ('texture2d<%s>', 'f[i].xy', 'u[i].xy'), '3d': ('texture3d<%s>', 'f[i].xyz', 'u[i].xyz'), 'cube': ('texturecube<%s>', 'f[i].xyz', None), '2d_array': ('texture2d_array<%s>', 'f[i].xy, u[i].z', 'u[i].xy, u[i].z'), 'cube_array': ('texturecube_array<%s>', 'f[i].xyz, u[i].z', None), '1d_array': ('texture1d_array<%s>', 'f[i].x, u[i].z', None)}
for n, (ty, at, rd) in T.items():
    for t in ('float', 'half', 'uint', 'int'):
        if t in ('float', 'half'):
            kern(f'sample_{n}_{t}', f'{S} f[i] = float4(t.sample(q, {at}));', f', {ty % t} t [[texture(0)]]')
            if '1d' not in n:
                kern(f'sample_level_{n}_{t}', f'{S} f[i] = float4(t.sample(q, {at}, level(f[i].w)));', f', {ty % t} t [[texture(0)]]')
                g = {'2d': 'gradient2d(f[i].xy, f[i].zw)', '3d': 'gradient3d(f[i].xyz, f[i].yzw)', 'cube': 'gradientcube(f[i].xyz, f[i].yzw)', '2d_array': 'gradient2d(f[i].xy, f[i].zw)', 'cube_array': 'gradientcube(f[i].xyz, f[i].yzw)'}[n]
                kern(f'sample_grad_{n}_{t}', f'{S} f[i] = float4(t.sample(q, {at}, {g}));', f', {ty % t} t [[texture(0)]]'); kern(f'sample_grad_clamp_{n}_{t}', f'{S} f[i] = float4(t.sample(q, {at}, {g}, min_lod_clamp(f[i].w)));', f', {ty % t} t [[texture(0)]]')
                if n != '3d': [kern(f'gather_{c}_{n}_{t}', f'{S} f[i] = float4(t.gather(q, {at}{", int2(0)" if "2d" in n else ""}, component::{c}));', f', {ty % t} t [[texture(0)]]') for c in 'xw']
        if rd:
            kern(f'read_{n}_{t}', f'f[i] = float4(t.read({rd}));', f', {ty % t} t [[texture(0)]]'); kern(f'read_lod_{n}_{t}', f'f[i] = float4(t.read({rd}, u[i].w));', f', {ty % t} t [[texture(0)]]')
            kern(f'write_{n}_{t}', f't.write({t}4(f[i]), {rd});', f', {(ty % (t + ", access::write"))} t [[texture(0)]]'); kern(f'read_write_{n}_{t}', f't.write(t.read({rd}) + 1, {rd});', f', {(ty % (t + ", access::read_write"))} t [[texture(0)]]')
    kern(f'size_{n}', f'u[i].x = t.get_width(){" + t.get_height() + t.get_num_mip_levels()" if "1d" not in n else ""}{" + t.get_array_size()" if "array" in n else ""}{" + t.get_depth()" if n == "3d" else ""};', f', {ty % "float"} t [[texture(0)]]')
for n, at in (('depth2d', 'f[i].xy'), ('depthcube', 'f[i].xyz'), ('depth2d_array', 'f[i].xy, u[i].z'), ('depthcube_array', 'f[i].xyz, u[i].z')):
    a = f', {n}<float> t [[texture(0)]]'; o = ', int2(0)' if '2d' in n else ''
    kern(f'{n}_sample', f'{S} f[i].x = t.sample(q, {at});', a); kern(f'{n}_compare', f'{S} f[i].x = t.sample_compare(z, {at}, f[i].w);', a); kern(f'{n}_compare0', f'{S} f[i].x = t.sample_compare(z, {at}, f[i].w, level(0));', a)
    kern(f'{n}_gather', f'{S} f[i] = t.gather(q, {at}{o});', a); kern(f'{n}_gather_compare', f'{S} f[i] = t.gather_compare(z, {at}, f[i].w{o});', a)
kern('ms_read', 'f[i] = t.read(u[i].xy, u[i].z) + t.get_num_samples();', ', texture2d_ms<float> t [[texture(0)]]'); kern('ms_array_read', 'f[i] = t.read(u[i].xy, u[i].z, u[i].w);', ', texture2d_ms_array<float> t [[texture(0)]]'); kern('depth_ms_read', 'f[i].x = t.read(u[i].xy, u[i].z);', ', depth2d_ms<float> t [[texture(0)]]')
kern('texture_buffer', 'f[i] = t.read(i) + t.get_width();', ', texture_buffer<float> t [[texture(0)]]'); kern('texture_buffer_write', 't.write(f[i], i);', ', texture_buffer<float, access::write> t [[texture(0)]]')
for t in ('uint', 'int'):
    for fn in 'fetch_add fetch_min fetch_max fetch_and fetch_or fetch_xor exchange'.split(): kern(f'image_{fn}_{t}', f'u[i] = uint4(t.atomic_{fn}(u[i].xy, {t}4(u[i + 1])));', f', texture2d<{t}, access::read_write> t [[texture(0)]]')
kern('image_atomic_ulong', 't.atomic_max(u[i].xy, ulong4(ul[i].x));', ', texture2d<ulong, access::read_write> t [[texture(0)]]')
kern('texture_array_arg', f'{S} f[i] = t[u[i].x & 7].sample(q, f[i].xy, level(0));', ', array<texture2d<float>, 8> t [[texture(0)]]'); kern('sampler_arg', 'f[i] = t.sample(q, f[i].xy, level(0));', ', texture2d<float> t [[texture(0)]], sampler q [[sampler(0)]]')
# pixels
V = 'struct V { float4 p [[position]]; float2 t; float3 n; };\n'
def frag(name, body, args='', ret='float4', extra=''): add(name, V + extra + f'fragment {ret} w(V v [[stage_in]], constant float4 *f [[buffer(0)]], constant uint4 *u [[buffer(1)]]{args}) {{ {body} }}\n')
for fn in 'dfdx dfdy fwidth'.split(): frag(fn, f'return float4({fn}(v.t), {fn}(half2(v.t)).x, 1);')
tx = ', texture2d<float> t [[texture(0)]], depth2d<float> d [[texture(1)]], texturecube<float> c [[texture(2)]], texture2d_array<float> a [[texture(3)]]'
for name, e in {'f_sample': 't.sample(q, v.t)', 'f_bias': 't.sample(q, v.t, bias(f[0].x))', 'f_bias_clamp': 't.sample(q, v.t, bias(1.0), min_lod_clamp(2.0))', 'f_offset': 't.sample(q, v.t, int2(1, -2))', 'f_clamp': 't.sample(q, v.t, min_lod_clamp(f[0].x))', 'f_compare': 'float4(d.sample_compare(z, v.t, v.p.z))',
                'f_clamped_lod': 'float4(t.calculate_clamped_lod(q, v.t))', 'f_unclamped_lod': 'float4(t.calculate_unclamped_lod(q, v.t))', 'f_cube_lod': 'float4(c.calculate_clamped_lod(q, v.n))', 'f_array_lod': 'float4(a.calculate_unclamped_lod(q, v.t))', 'f_depth_lod': 'float4(d.calculate_clamped_lod(q, v.t))', 'f_sparse': 't.sparse_sample(q, v.t).value()'}.items(): frag(name, f'{S} return {e};', tx)
frag('f_discard', 'if (v.t.x > 0.5) discard_fragment(); return f[0];'); frag('f_front', 'return b ? f[0] : f[1];', ', bool b [[front_facing]]'); frag('f_ids', 'return f[a + b];', ', uint a [[sample_id]], uint b [[primitive_id]]'); frag('f_point', 'return p.xyxy;', ', float2 p [[point_coord]]')
frag('f_bary', 'return b.xyzz;', ', float3 b [[barycentric_coord]]'); frag('f_mask_in', 'return f[popcount(m)];', ', uint m [[sample_mask]]'); frag('f_layer', 'return f[l + w_];', ', uint l [[render_target_array_index]], uint w_ [[viewport_array_index]]'); frag('f_sample_pos', 'return get_sample_position(1).xyxy;'); frag('f_num_samples', 'return float4(get_num_samples());')
frag('f_helper', 'return float4(simd_is_helper_thread());'); frag('f_blend_read', 'return c * f[0];', ', float4 c [[color(0)]]')
for name, body in {'o_depth': 'float4 c [[color(0)]]; float d [[depth(any)]];|O{f[0], f[0].x}', 'o_depth_less': 'float4 c [[color(0)]]; float d [[depth(less)]];|O{f[0], f[0].x}', 'o_stencil': 'float4 c [[color(0)]]; uint s [[stencil]];|O{f[0], 3}', 'o_mask': 'float4 c [[color(0)]]; uint m [[sample_mask]];|O{f[0], 5}', 'o_dual': 'float4 c [[color(0), index(0)]]; float4 e [[color(0), index(1)]];|O{f[0], f[1]}', 'o_mrt': 'float4 a [[color(0)]]; uint4 b [[color(3)]]; half2 c [[color(6)]];|O{f[0], u[0], half2(1)}'}.items():
    st, r = body.split('|'); frag(name, f'return {r};', ret='O', extra='struct O { ' + st + ' };\n')
# corners
for name, st, body, args in (('v_basic', '', 'o.p = f[i];', ''), ('v_point_size', 'float s [[point_size]];', 'o.p = f[i]; o.s = 4;', ''), ('v_clip', 'float c [[clip_distance]] [3];', 'o.p = f[i]; o.c[0] = o.c[1] = o.c[2] = f[i].x;', ''), ('v_layer', 'uint l [[render_target_array_index]]; uint w [[viewport_array_index]];', 'o.p = f[i]; o.l = i; o.w = 0;', ''), ('v_ids', 'float4 c;', 'o.p = f[i + n + a + b]; o.c = f[0];', ', uint n [[instance_id]], uint a [[base_vertex]], uint b [[base_instance]]'), ('v_flat', 'uint c [[flat]]; float2 t [[center_no_perspective]]; float2 s [[sample_perspective]]; float2 e [[centroid_perspective]];', 'o.p = f[i]; o.c = i; o.t = o.s = o.e = f[i].xy;', ''), ('v_invariant', '', 'o.p = f[i];', ''), ('v_amplify', 'float4 c;', 'o.p = f[i + a]; o.c = 1;', ', ushort a [[amplification_id]]')):
    add(name, f'struct O {{ float4 p [[position{", invariant" if name == "v_invariant" else ""}]]; {st} }};\nvertex O w(uint i [[vertex_id]], constant float4 *f [[buffer(0)]]{args}) {{ O o; {body} return o; }}\n')
add('v_stage_in', 'struct I { float3 a [[attribute(0)]]; half4 b [[attribute(1)]]; uint2 c [[attribute(5)]]; };\nvertex float4 w(I v [[stage_in]]) { return float4(v.a, 1) * float4(v.b) + v.c.x; }\n')
add('v_tessellation', 'struct C { float3 a [[attribute(0)]]; };\n[[patch(triangle, 3)]] vertex float4 w(patch_control_point<C> c [[stage_in]], float3 b [[position_in_patch]]) { return float4(c[0].a * b.x + c[1].a * b.y + c[2].a * b.z, 1); }\n')
add('m_mesh', 'struct A { float4 p [[position]]; }; struct Q { float3 n; };\n[[mesh]] void w(mesh<A, Q, 3, 1, topology::triangle> m, constant float4 *f [[buffer(0)]], uint i [[thread_index_in_threadgroup]]) { m.set_primitive_count(1); for (uint k = 0; k < 3; ++k) { A a; a.p = f[k]; m.set_vertex(k, a); m.set_index(k, k); } m.set_primitive(0, Q{float3(i)}); }\n')
add('m_object', 'struct L { float4 a; };\n[[object]] void w(object_data L &o [[payload]], mesh_grid_properties g, constant float4 *f [[buffer(0)]]) { o.a = f[0]; g.set_threadgroups_per_grid(uint3(2, 1, 1)); }\n')
add('t_tile', 'struct P { half4 c [[color(0)]]; };\nkernel void w(imageblock<P> b, ushort2 i [[thread_position_in_threadgroup]]) { P p = b.read(i); p.c *= 2; b.write(p, i); }\n')
add('argument_buffer', 'struct A { texture2d<float> t; sampler s; device float4 *b; float4 c; array<texture2d<float>, 4> m; };\nkernel void w(constant A &a [[buffer(0)]], device float4 *f [[buffer(1)]], uint i [[thread_position_in_grid]]) { f[i] = a.t.sample(a.s, f[i].xy, level(0)) + a.b[i] + a.c + a.m[i & 3].read(uint2(i)); }\n')
add('gpu_pointer', 'struct N { device N *next; float4 v; };\nkernel void w(device N *n [[buffer(0)]], device float4 *f [[buffer(1)]], uint i [[thread_position_in_grid]]) { for (uint k = 0; k < 4 && n; ++k) { f[i] += n->v; n = n->next; } }\n')
add('raster_rate', V + 'fragment float4 w(V v [[stage_in]], constant rasterization_rate_map_data &d [[buffer(0)]]) { rasterization_rate_map_decoder m(d); return m.map_screen_to_physical_coordinates(v.p.xy).xyxy; }\n')
add('ray_query', '#include <metal_raytracing>\nusing namespace raytracing;\nkernel void w(primitive_acceleration_structure s [[buffer(0)]], device float4 *f [[buffer(1)]], uint i [[thread_position_in_grid]]) { ray r(f[i].xyz, f[i + 1].xyz); intersection_query<triangle_data> q; q.reset(r, s); while (q.next()); f[i].x = q.get_committed_distance(); }\n')
for n, c in out: print('//// ' + n); print(c)
