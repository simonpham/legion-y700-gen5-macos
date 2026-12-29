// node webgl.mjs [ONLY]: 96 kinds of WebGL canvas in the tablet's test Chrome (chrome.sh start); says which one loses its context. Ends after two:
// each stops the graphics chip, and Chrome gives up on WebGL after a few.
const only = process.argv[2] ?? '';
const tab = await (await fetch('http://127.0.0.1:9222/json/new?about:blank', { method: 'PUT' })).json();
const ws = new WebSocket(tab.webSocketDebuggerUrl); await new Promise((r, e) => { ws.onopen = r; ws.onerror = e; });
let id = 0; const wait = new Map(); ws.onmessage = m => { const d = JSON.parse(m.data); if (d.id) { wait.get(d.id)?.(d.result ?? d.error); wait.delete(d.id); } };
const call = (method, params = {}) => new Promise(r => { wait.set(++id, r); ws.send(JSON.stringify({ id, method, params })); });
const run = `async (k) => { document.body.innerHTML=''; document.body.style.background='#456'; const c=document.createElement('canvas'); c.width=k.w; c.height=k.h; c.style.cssText='width:'+Math.min(k.w,900)+'px'; document.body.append(c);
  let lost=false; c.addEventListener('webglcontextlost',e=>{lost=true;}); const g=c.getContext(k.api,k.attr); if(!g) return 'no context';
  let prog=null; if(k.draw){ const sh=(t,s)=>{const x=g.createShader(t);g.shaderSource(x,s);g.compileShader(x);return x;}; prog=g.createProgram();
    g.attachShader(prog,sh(g.VERTEX_SHADER,'attribute vec2 p;void main(){gl_Position=vec4(p,0.5,1.0);}')); g.attachShader(prog,sh(g.FRAGMENT_SHADER,'precision mediump float;uniform vec4 u;void main(){gl_FragColor=u;}')); g.linkProgram(prog); g.useProgram(prog);
    const b=g.createBuffer(); g.bindBuffer(g.ARRAY_BUFFER,b); g.bufferData(g.ARRAY_BUFFER,new Float32Array([-1,-1,3,-1,-1,3]),g.STATIC_DRAW); g.enableVertexAttribArray(0); g.vertexAttribPointer(0,2,g.FLOAT,false,0,0); }
  const n0=performance.now(); let f=0; while(performance.now()-n0<k.ms && !lost){ await new Promise(r=>requestAnimationFrame(r)); ++f; g.clearColor(f%60/60,0.5,0.2,1); let bits=g.COLOR_BUFFER_BIT; if(k.attr.depth!==false) bits|=g.DEPTH_BUFFER_BIT; if(k.attr.stencil) bits|=g.STENCIL_BUFFER_BIT; g.clear(k.colorOnly?g.COLOR_BUFFER_BIT:bits);
    if(k.draw){ g.uniform4f(g.getUniformLocation(prog,'u'),f%30/30,0,1,1); g.drawArrays(g.TRIANGLES,0,3); } }
  await new Promise(r=>setTimeout(r,250)); const l=lost||g.isContextLost(); g.getExtension('WEBGL_lose_context')?.loseContext(); return (l?'LOST':'ok')+' after '+f+' frames'; }`;
const cases = [];
for (const [w, h] of [[300, 150], [640, 360], [1280, 720], [16, 16]]) for (const api of ['webgl', 'webgl2']) for (const draw of [false, true])
  for (const [n, attr] of [['default', {}], ['no-aa', { antialias: false }], ['plain', { antialias: false, depth: false }], ['stencil', { stencil: true }], ['opaque', { alpha: false, antialias: false, depth: false }], ['keep', { preserveDrawingBuffer: true }]])
    cases.push({ name: `${w}x${h} ${api} ${draw ? 'draw' : 'clear'} ${n}`, w, h, api, draw, attr, ms: 350 });
let bad = 0, good = 0;
for (const k of cases) { if (!k.name.includes(only)) continue;
  const r = await Promise.race([call('Runtime.evaluate', { expression: `(${run})(${JSON.stringify(k)})`, awaitPromise: true, returnByValue: true }), new Promise(r => setTimeout(() => r({ result: { value: 'NO ANSWER' } }), 6000))]);
  const v = r?.result?.value ?? JSON.stringify(r).slice(0, 200); if (/^ok/.test(v)) ++good; else { ++bad; console.log(k.name.padEnd(36), v); if (bad === 2) break; } }
console.log(`${good} of ${cases.filter(k => k.name.includes(only)).length} fine, ${bad} not`); await call('Page.close'); process.exit(bad ? 1 : 0);
