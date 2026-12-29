// load.sh's part that talks to Chrome: opens the page, waits until it runs evenly, takes sample.sh's numbers and the page's own.
import { spawnSync, spawn } from 'node:child_process';
const [url, secs, sample, label] = process.argv.slice(2);
const tab = await (await fetch('http://127.0.0.1:9222/json/new?about:blank', { method: 'PUT' })).json();
const ws = new WebSocket(tab.webSocketDebuggerUrl); await new Promise((r, e) => { ws.onopen = r; ws.onerror = e; });
let id = 0; const wait = new Map(); const call = (method, params = {}) => new Promise(r => { wait.set(++id, r); ws.send(JSON.stringify({ id, method, params })); });
ws.onmessage = m => { const d = JSON.parse(m.data); if (d.id) { wait.get(d.id)?.(d.result ?? d.error); wait.delete(d.id); }
  else if (d.method === 'Runtime.exceptionThrown') console.log('EXCEPTION', d.params.exceptionDetails.exception?.description ?? d.params.exceptionDetails.text); };
await call('Runtime.enable'); await call('Page.enable'); await call('Page.bringToFront');
const [left, top, width, height] = process.env.WINDOW.split(',').map(Number); const { windowId } = await call('Browser.getWindowForTarget');
// Chrome keeps a window that comes from the other screen there now and then: ask again, and say so if it stays.
for (let i = 0; i < 5; ++i) {
  await call('Browser.setWindowBounds', { windowId, bounds: { left, top, width, height } }); await new Promise(r => setTimeout(r, 400));
  const { bounds: b } = await call('Browser.getWindowForTarget'); if (Math.abs(b.top - top) < 60 && b.width === width) break;
  if (i === 4) { console.log('WRONG PLACE: ' + JSON.stringify(b)); process.exit(1); }
}
await call('Page.navigate', { url });
await new Promise(r => setTimeout(r, 6000)); const ask = async e => (await call('Runtime.evaluate', { expression: e }))?.result?.value;
console.log(await ask("innerWidth+'x'+innerHeight+' at '+devicePixelRatio+', canvases '+[...document.querySelectorAll('canvas')].map(c=>c.id+' '+c.width+'x'+c.height).join(', ')+', '+(window.vertices??0)+' vertices'"));
await ask('times.length=0'); await new Promise(r => spawn(sample, [secs, label], { stdio: 'inherit' }).on('close', r)); console.log('  ', await ask('numbers()'));
await call('Page.close'); process.exit(0);
