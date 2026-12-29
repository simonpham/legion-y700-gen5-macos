// node play.mjs URL SECONDS OUT: open URL in the tablet's test Chrome (chrome.sh start), log its media player's messages and the video's state in OUT
// WINDOW=left,top,width,height puts the window there first, for instance on the monitor. QUALITY=hd1080 or hd2160 asks YouTube for that size.
import fs from 'node:fs';
const [url, secs, out] = [process.argv[2], Number(process.argv[3]), process.argv[4]];
const log = fs.createWriteStream(out); const t0 = Date.now(); const at = () => ((Date.now() - t0) / 1000).toFixed(2).padStart(7);
const say = s => { log.write(at() + ' ' + s + '\n'); };
// A window of its own when a place is asked for: in a tab beside another film the other one is hidden, and Chrome stops drawing it.
const newWindow = async () => { const { webSocketDebuggerUrl } = await (await fetch('http://127.0.0.1:9222/json/version')).json();
  const b = new WebSocket(webSocketDebuggerUrl); await new Promise((r, e) => { b.onopen = r; b.onerror = e; });
  const made = new Promise(r => { b.onmessage = m => { const d = JSON.parse(m.data); if (d.id === 1) r(d.result.targetId); }; });
  b.send(JSON.stringify({ id: 1, method: 'Target.createTarget', params: { url: 'about:blank', newWindow: true } })); const id = await made; b.close();
  return (await (await fetch('http://127.0.0.1:9222/json/list')).json()).find(t => t.id === id); };
const tab = process.env.WINDOW ? await newWindow() : await (await fetch('http://127.0.0.1:9222/json/new?about:blank', { method: 'PUT' })).json();
const ws = new WebSocket(tab.webSocketDebuggerUrl); await new Promise((r, e) => { ws.onopen = r; ws.onerror = e; });
let id = 0; const wait = new Map();
const call = (method, params = {}) => new Promise(r => { wait.set(++id, r); ws.send(JSON.stringify({ id, method, params })); });
ws.onmessage = m => { const d = JSON.parse(m.data);
  if (d.id) { wait.get(d.id)?.(d.result ?? d.error); wait.delete(d.id); return; }
  if (d.method === 'Media.playerPropertiesChanged') for (const p of d.params.properties) say(`prop ${d.params.playerId.slice(-4)} ${p.name}=${String(p.value).slice(0, 260)}`);
  else if (d.method === 'Media.playerEventsAdded') for (const e of d.params.events) say(`event ${d.params.playerId.slice(-4)} ${String(e.value).slice(0, 260)}`);
  else if (d.method === 'Media.playerMessagesLogged') for (const e of d.params.messages) say(`msg ${d.params.playerId.slice(-4)} ${e.level}: ${e.message.slice(0, 400)}`);
  else if (d.method === 'Media.playerErrorsRaised') say('ERROR ' + JSON.stringify(d.params.errors).slice(0, 900));
  else if (d.method === 'Inspector.targetCrashed') say('PAGE CRASHED'); };
await call('Media.enable'); await call('Page.enable'); await call('Inspector.enable'); if (process.env.WINDOW) { const [left, top, width, height] = process.env.WINDOW.split(',').map(Number); const { windowId } = await call('Browser.getWindowForTarget');
  await call('Browser.setWindowBounds', { windowId, bounds: { left, top, width, height } }); }
await call('Page.navigate', { url });
const probe = `(()=>{const v=[...document.querySelectorAll('video')].find(x=>x.src||x.currentSrc)||document.querySelector('video');if(!v)return 'no video element, title '+document.title;
 if(v.volume>0.3)v.volume=0.3;const q=v.getVideoPlaybackQuality();const b=v.buffered.length?v.buffered.end(v.buffered.length-1):0;
 const e=document.querySelector('.ytp-error,.ytp-error-content');return 't='+v.currentTime.toFixed(2)+' ready='+v.readyState+' net='+v.networkState+' paused='+v.paused+' muted='+v.muted+' '+document.visibilityState+' '+v.videoWidth+'x'+v.videoHeight+' buffered='+b.toFixed(1)+' on '+innerWidth+'x'+innerHeight+'@'+screenX+','+screenY+' frames='+q.totalVideoFrames+' dropped='+q.droppedVideoFrames+(v.error?' error='+v.error.code+' '+v.error.message:'')+(e?' youtube says: '+e.innerText.slice(0,120):'')+' ad='+!!document.querySelector('.ad-showing')})()`;
const ask = process.env.QUALITY && `(()=>{const p=document.querySelector('#movie_player');if(p&&p.setPlaybackQualityRange)p.setPlaybackQualityRange('${process.env.QUALITY}','${process.env.QUALITY}')})()`; let asked = 0;
while (Date.now() - t0 < secs * 1000) { if (ask && asked++ < 6) await Promise.race([call('Runtime.evaluate', { expression: ask }), new Promise(r => setTimeout(r, 2000))]); await new Promise(r => setTimeout(r, 1500)); const r = await Promise.race([call('Runtime.evaluate', { expression: probe }), new Promise(r => setTimeout(() => r({ result: { value: 'the page does not answer' } }), 3000))]); const s = 'STATE ' + (r?.result?.value ?? JSON.stringify(r)); say(s); console.log(at() + ' ' + s); }
const shot = await Promise.race([call('Page.captureScreenshot', { format: 'png' }), new Promise(r => setTimeout(r, 5000))]); if (shot?.data) fs.writeFileSync(out + '.png', Buffer.from(shot.data, 'base64'));
await call('Page.close'); process.exit(0);
