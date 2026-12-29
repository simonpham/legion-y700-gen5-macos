// node tools/live/webgpu.mjs [ROUNDS]: WebGPU in the tablet's test Chrome (chrome.sh start). Every case works out numbers or a picture whose right result is known.
// Chrome's WebGPU (Dawn) asks Metal for argument buffers of tier 2, so this is a real program behind BACKLOG item 99.
const rounds = Number(process.argv[2] || 3);
const page = `(async (rounds) => {
  if (!navigator.gpu) return 'no navigator.gpu here';
  const adapter = await navigator.gpu.requestAdapter(); if (!adapter) return 'no adapter';
  const device = await adapter.requestDevice(); const said = []; device.addEventListener('uncapturederror', e => said.push('ERROR ' + e.error.message.slice(0, 200)));
  const i = adapter.info || {}; said.push('adapter ' + [i.vendor, i.architecture, i.description].join(' / ') + ', ' + adapter.features.size + ' features, fallback ' + !!(adapter.isFallbackAdapter ?? i.isFallbackAdapter));
  const N = 65536, U = GPUBufferUsage;
  const buffer = (bytes, usage, data) => { const b = device.createBuffer({ size: bytes, usage, mappedAtCreation: !!data }); if (data) { new Uint32Array(b.getMappedRange()).set(data); b.unmap(); } return b; };
  const read = async (from, bytes) => { const r = buffer(bytes, U.MAP_READ | U.COPY_DST), e = device.createCommandEncoder(); e.copyBufferToBuffer(from, 0, r, 0, bytes); device.queue.submit([e.finish()]);
    await r.mapAsync(GPUMapMode.READ); const a = new Uint32Array(r.getMappedRange().slice(0)); r.unmap(); r.destroy(); return a; };
  const pipe = code => device.createComputePipeline({ layout: 'auto', compute: { module: device.createShaderModule({ code }), entryPoint: 'main' } });
  const tell = (name, wrong, of) => said.push((wrong ? 'WRONG ' : 'right ') + name + ': ' + wrong + ' of ' + of);
  const step = pipe('@group(0) @binding(0) var<storage, read> a: array<u32>; @group(0) @binding(1) var<storage, read_write> b: array<u32>; @compute @workgroup_size(64) fn main(@builtin(global_invocation_id) id: vec3u) { b[id.x] = a[id.x] * 3u + id.x; }');
  for (const passes of ['one pass', 'a pass each']) {                               // twenty steps, each reads what the one before wrote
    let wrong = 0;
    for (let r = 0; r < rounds; ++r) {
      const first = Uint32Array.from({ length: N }, (_, k) => k * 7 + r), one = buffer(N * 4, U.STORAGE | U.COPY_SRC, first), two = buffer(N * 4, U.STORAGE | U.COPY_SRC);
      const group = (x, y) => device.createBindGroup({ layout: step.getBindGroupLayout(0), entries: [{ binding: 0, resource: { buffer: x } }, { binding: 1, resource: { buffer: y } }] });
      const there = group(one, two), back = group(two, one), e = device.createCommandEncoder(); let p = passes === 'one pass' ? e.beginComputePass() : null;
      for (let s = 0; s < 20; ++s) { const q = p || e.beginComputePass(); q.setPipeline(step); q.setBindGroup(0, s % 2 ? back : there); q.dispatchWorkgroups(N / 64); if (!p) q.end(); }
      if (p) p.end(); device.queue.submit([e.finish()]);
      const got = await read(one, N * 4);
      for (let k = 0; k < N; ++k) { let v = first[k]; for (let s = 0; s < 20; ++s) v = (Math.imul(v, 3) + k) >>> 0; if (v !== got[k]) ++wrong; }
    }
    tell('twenty steps, ' + passes, wrong, N * rounds);
  }
  { // sums by atomics
    const sum = pipe('@group(0) @binding(0) var<storage, read_write> t: array<atomic<u32>, 64>; @compute @workgroup_size(64) fn main(@builtin(global_invocation_id) id: vec3u) { atomicAdd(&t[id.x % 64u], id.x); }');
    const t = buffer(256, U.STORAGE | U.COPY_SRC), g = device.createBindGroup({ layout: sum.getBindGroupLayout(0), entries: [{ binding: 0, resource: { buffer: t } }] }), e = device.createCommandEncoder(), q = e.beginComputePass();
    q.setPipeline(sum); q.setBindGroup(0, g); for (let s = 0; s < 8; ++s) q.dispatchWorkgroups(1024); q.end(); device.queue.submit([e.finish()]);
    const got = await read(t, 256); let wrong = 0; for (let k = 0; k < 64; ++k) { let v = 0; for (let x = k; x < N; x += 64) v = (v + x * 8) >>> 0; if (v !== got[k]) ++wrong; } tell('sums by atomics', wrong, 64);
  }
  { // a picture computed, then drawn through a sampler with a color from a uniform buffer, then read back
    const S = 256, tex = device.createTexture({ size: [S, S], format: 'rgba8unorm', usage: GPUTextureUsage.STORAGE_BINDING | GPUTextureUsage.TEXTURE_BINDING });
    const out = device.createTexture({ size: [S, S], format: 'rgba8unorm', usage: GPUTextureUsage.RENDER_ATTACHMENT | GPUTextureUsage.COPY_SRC });
    const fill = pipe('@group(0) @binding(0) var t: texture_storage_2d<rgba8unorm, write>; @compute @workgroup_size(8, 8) fn main(@builtin(global_invocation_id) id: vec3u) { textureStore(t, id.xy, vec4f(f32(id.x) / 255.0, f32(id.y) / 255.0, f32((id.x ^ id.y) & 255u) / 255.0, 1.0)); }');
    const m = device.createShaderModule({ code: 'struct O { @builtin(position) p: vec4f, @location(0) c: vec2f } @vertex fn v(@builtin(vertex_index) i: u32) -> O { let q = vec2f(f32((i << 1u) & 2u), f32(i & 2u)); return O(vec4f(q * vec2f(2, -2) + vec2f(-1, 1), 0, 1), q); } @group(0) @binding(0) var t: texture_2d<f32>; @group(0) @binding(1) var s: sampler; @group(0) @binding(2) var<uniform> u: vec4u; @fragment fn f(i: O) -> @location(0) vec4f { return textureSample(t, s, i.c).zyxw + vec4f(0, 0, 0, f32(u.x)); }' });
    const draw = device.createRenderPipeline({ layout: 'auto', vertex: { module: m, entryPoint: 'v' }, fragment: { module: m, entryPoint: 'f', targets: [{ format: 'rgba8unorm' }] } });
    const u = buffer(16, U.UNIFORM, [0, 0, 0, 0]), e = device.createCommandEncoder(), c = e.beginComputePass(); c.setPipeline(fill); c.setBindGroup(0, device.createBindGroup({ layout: fill.getBindGroupLayout(0), entries: [{ binding: 0, resource: tex.createView() }] })); c.dispatchWorkgroups(S / 8, S / 8); c.end();
    const d = e.beginRenderPass({ colorAttachments: [{ view: out.createView(), loadOp: 'clear', storeOp: 'store', clearValue: [1, 0, 1, 1] }] }); d.setPipeline(draw);
    d.setBindGroup(0, device.createBindGroup({ layout: draw.getBindGroupLayout(0), entries: [{ binding: 0, resource: tex.createView() }, { binding: 1, resource: device.createSampler() }, { binding: 2, resource: { buffer: u } }] })); d.draw(3); d.end();
    const b = buffer(S * S * 4, U.COPY_DST | U.COPY_SRC); e.copyTextureToBuffer({ texture: out }, { buffer: b, bytesPerRow: S * 4 }, [S, S]); device.queue.submit([e.finish()]);
    const got = await read(b, S * S * 4); let wrong = 0; for (let y = 0; y < S; ++y) for (let x = 0; x < S; ++x) if (got[y * S + x] !== (((255 << 24) | (x << 16) | (y << 8) | (x ^ y)) >>> 0)) ++wrong; tell('a picture computed, then drawn', wrong, S * S);
  }
  return said.join('\\n');
})(${rounds})`;
const tab = await (await fetch('http://127.0.0.1:9222/json/new?chrome://version', { method: 'PUT' })).json();
const ws = new WebSocket(tab.webSocketDebuggerUrl); await new Promise((r, e) => { ws.onopen = r; ws.onerror = e; });
let id = 0; const wait = new Map(); ws.onmessage = m => { const d = JSON.parse(m.data); wait.get(d.id)?.(d.result ?? d.error); wait.delete(d.id); };
const call = (method, params = {}) => new Promise(r => { wait.set(++id, r); ws.send(JSON.stringify({ id, method, params })); });
await call('Page.navigate', { url: 'http://localhost:9222/json/version' }); await new Promise(r => setTimeout(r, 1500));    // WebGPU wants a page from localhost or https
const got = await call('Runtime.evaluate', { expression: page, awaitPromise: true, returnByValue: true });
console.log(got.result?.value ?? JSON.stringify(got).slice(0, 600)); await call('Page.close'); ws.close(); process.exit(0);
