// node look.mjs URL SECONDS OUT: open URL in the tablet's test Chrome (chrome.sh start); its console, its canvases and a picture every few seconds.
// FRESH=1 loads it without the cache; PASSES=1 counts what the page's WebGL draws; INJECT=FILE runs that script before the page's own; SCROLL=SELECTOR brings that element into view after the first picture.
// WINDOW=left,top,width,height puts the window there first, for instance on the monitor.
import fs from 'node:fs';
const [url, secs, out] = [process.argv[2], Number(process.argv[3]), process.argv[4]];
const port = process.env.PORT ?? 9222; const t0 = Date.now(); const at = () => ((Date.now() - t0) / 1000).toFixed(1).padStart(5);
const tab = await (await fetch(`http://127.0.0.1:${port}/json/new?about:blank`, { method: 'PUT' })).json();
const ws = new WebSocket(tab.webSocketDebuggerUrl); await new Promise((r, e) => { ws.onopen = r; ws.onerror = e; });
let id = 0; const wait = new Map(); const pending = new Map(); const seen = new Map();
const call = (method, params = {}) => new Promise(r => { wait.set(++id, r); ws.send(JSON.stringify({ id, method, params })); });
const soon = (p, ms, other) => Promise.race([p, new Promise(r => setTimeout(() => r(other), ms))]);
const say = s => { const n = (seen.get(s) ?? 0) + 1; seen.set(s, n); if (n === 1) console.log(at(), s.slice(0, 420)); };
ws.onmessage = m => { const d = JSON.parse(m.data), p = d.params;
  if (d.id) { wait.get(d.id)?.(d.result ?? d.error); wait.delete(d.id); }
  else if (d.method === 'Runtime.consoleAPICalled') say(`console.${p.type}: ${p.args.map(a => a.value ?? a.description ?? a.type).join(' ')}`);
  else if (d.method === 'Runtime.exceptionThrown') say(`EXCEPTION ${p.exceptionDetails.exception?.description ?? p.exceptionDetails.text}`);
  else if (d.method === 'Log.entryAdded') say(`log.${p.entry.level}: ${p.entry.text} ${p.entry.url ?? ''}`);
  else if (d.method === 'Network.requestWillBeSent') pending.set(p.requestId, p.request.url);
  else if (d.method === 'Network.loadingFinished') { bytes += p.encodedDataLength; big.push([Math.round(p.encodedDataLength / 1024), at().trim(), (pending.get(p.requestId) ?? '').replace(/^https?:\/\//, '').slice(0, 70)]); pending.delete(p.requestId); }
  else if (d.method === 'Network.loadingFailed') { say(`FAILED ${pending.get(p.requestId)} ${p.errorText}`); pending.delete(p.requestId); } };
for (const m of ['Runtime.enable', 'Log.enable', 'Network.enable', 'Page.enable']) await call(m);
if (process.env.INJECT) await call('Page.addScriptToEvaluateOnNewDocument', { source: fs.readFileSync(process.env.INJECT, 'utf8') });
if (process.env.PASSES) await call('Page.addScriptToEvaluateOnNewDocument', { source: `(()=>{const T=window.__gl={frames:0,rows:{}};const size=new WeakMap();
  const count=()=>{++T.frames;requestAnimationFrame(count)};requestAnimationFrame(count);
  for(const P of [WebGLRenderingContext.prototype,WebGL2RenderingContext.prototype]){const st=new WeakMap();const S=g=>{let s=st.get(g);if(!s)st.set(g,s={fb:null,open:null});return s};
   const row=g=>{const s=S(g);if(s.open)return s.open;const v=g.getParameter(g.VIEWPORT);const k=(g.canvas.id||g.canvas.className||'canvas')+' '+(s.fb?'texture':'screen')+' '+v[2]+'x'+v[3]+' aa='+g.getParameter(g.SAMPLES);s.open=T.rows[k]??={passes:0,draws:0,clears:0,vertices:0};++s.open.passes;return s.open};
   const b=P.bindFramebuffer;P.bindFramebuffer=function(t,f){const s=S(this);if(s.fb!==f){s.fb=f;s.open=null}return b.call(this,t,f)};
   for(const n of ['drawArrays','drawElements','drawArraysInstanced','drawElementsInstanced'])if(P[n]){const d=P[n];P[n]=function(...a){const r=row(this);++r.draws;r.vertices+=n.includes('Arrays')?a[2]:a[1];return d.apply(this,a)}}
   const c=P.clear;P.clear=function(m){++row(this).clears;return c.call(this,m)}}
  const oldRaf=window.requestAnimationFrame;})()` });
if (process.env.FRESH) await call('Network.setCacheDisabled', { cacheDisabled: true });
let bytes = 0; const big = [];
if (process.env.WINDOW) { const [left, top, width, height] = process.env.WINDOW.split(',').map(Number); const { windowId } = await call('Browser.getWindowForTarget');
  await call('Browser.setWindowBounds', { windowId, bounds: { left, top, width, height } }); }
await call('Page.navigate', { url });
const probe = `JSON.stringify({ready:document.readyState,visible:document.visibilityState,size:innerWidth+'x'+innerHeight,canvases:[...document.querySelectorAll('canvas')].map(c=>{const b=c.getBoundingClientRect();return (c.id||c.className||'canvas').toString().slice(0,30)+' '+c.width+'x'+c.height+' at '+[b.x,b.y,b.width,b.height].map(Math.round)}),text:document.body.innerText.length,middle:document.elementsFromPoint(innerWidth/2,innerHeight/2).slice(0,6).map(e=>e.tagName+(e.id?'#'+e.id:'')+'.'+String(e.className).slice(0,30)+' o='+getComputedStyle(e).opacity)})`;
for (let n = 0; Date.now() - t0 < secs * 1000; ++n) {
  await new Promise(r => setTimeout(r, n ? 7000 : 3000));
  console.log(at(), (await soon(call('Runtime.evaluate', { expression: probe }), 3000))?.result?.value ?? 'the page does not answer', `waiting for ${pending.size}, ${(bytes / 1048576).toFixed(1)} MB so far`);
  const fps = await soon(call('Runtime.evaluate', { awaitPromise: true, expression: `new Promise(r=>{let n=0,t0=performance.now(),last=t0,worst=0;const f=t=>{++n;worst=Math.max(worst,t-last);last=t;t-t0<2000?requestAnimationFrame(f):r((1000*n/(t-t0)).toFixed(0)+' frames/s, longest gap '+worst.toFixed(0)+' ms')};requestAnimationFrame(f)})` }), 6000);
  console.log(at(), fps?.result?.value ?? 'no frames');
  const shot = await soon(call('Page.captureScreenshot', { format: 'jpeg', quality: 60 }), 6000);
  if (shot?.data) fs.writeFileSync(`${out}-${n}.jpg`, Buffer.from(shot.data, 'base64')); else console.log(at(), 'no picture');
  if (!n && process.env.SCROLL) await call('Runtime.evaluate', { expression: `document.querySelector(${JSON.stringify(process.env.SCROLL)})?.scrollIntoView()` });
}
if (process.env.PASSES) { const v = (await soon(call('Runtime.evaluate', { expression: 'JSON.stringify(window.__gl)' }), 3000))?.result?.value; const T = JSON.parse(v ?? '{"frames":0,"rows":{}}');
  console.log('a frame, on average over', T.frames, 'frames:'); for (const [k, r] of Object.entries(T.rows).sort((a, b) => b[1].draws - a[1].draws).slice(0, 14)) console.log('  ', k.padEnd(44), Object.entries(r).map(([n, x]) => n + ' ' + (x / T.frames).toFixed(1)).join('  ')); }
console.log('biggest (KB, done at):', JSON.stringify(big.sort((a, b) => b[0] - a[0]).slice(0, 6)));
console.log('still loading:', [...pending.values()].slice(0, 6).map(u => u.slice(0, 120)));
await call('Page.close'); process.exit(0);
