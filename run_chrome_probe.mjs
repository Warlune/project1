// Drive a single local, synthetic font page through Chrome DevTools Protocol.
// Node's built-in fetch and WebSocket are enough; no package install or
// network service is involved. The browser listens on localhost only.
import {spawn} from 'node:child_process';
import {mkdtemp, readFile, writeFile} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {join, resolve} from 'node:path';
import {pathToFileURL} from 'node:url';

const [chromePath, sourceHtml, outputPayload] = process.argv.slice(2);
if (!chromePath || !sourceHtml || !outputPayload) {
  throw Error('usage: node run_chrome_probe.mjs <chrome> <html> <payload.txt>');
}
const profile = await mkdtemp(join(tmpdir(), 'generic-font-chrome-'));
const chrome = spawn(chromePath, [
  '--headless=new', '--no-first-run', '--no-default-browser-check',
  '--disable-background-networking', '--disable-extensions',
  '--remote-debugging-port=0', `--user-data-dir=${profile}`,
  pathToFileURL(resolve(sourceHtml)).href,
], {stdio: 'ignore'});
let socket;
const delay = ms => new Promise(done => setTimeout(done, ms));

async function devtoolsPort() {
  for (let i = 0; i < 200; i++) {
    try {
      const data = await readFile(join(profile, 'DevToolsActivePort'), 'utf8');
      const port = Number(data.split(/\r?\n/)[0]);
      if (Number.isInteger(port) && port > 0) return port;
    } catch { /* browser is starting */ }
    await delay(100);
  }
  throw Error('Chrome did not open its local DevTools port');
}

async function connect(url) {
  const ws = new WebSocket(url);
  let connectTimer;
  try {
    await Promise.race([
      new Promise((done, fail) => {
        ws.addEventListener('open', done, {once: true});
        ws.addEventListener('error', fail, {once: true});
      }),
      new Promise((_, fail) => {
        connectTimer = setTimeout(() => fail(Error('CDP connection timeout')), 10000);
      }),
    ]);
  } finally {
    clearTimeout(connectTimer);
  }
  let nextId = 1;
  const pending = new Map();
  ws.addEventListener('message', event => {
    let message;
    try { message = JSON.parse(event.data); } catch { return; }
    const item = pending.get(message.id);
    if (!item) return;
    pending.delete(message.id);
    if (message.error) item.reject(Error(JSON.stringify(message.error)));
    else item.resolve(message.result);
  });
  return {ws, call(method, params = {}) {
    const id = nextId++;
    return new Promise((resolveCall, rejectCall) => {
      pending.set(id, {resolve: resolveCall, reject: rejectCall});
      ws.send(JSON.stringify({id, method, params}));
    });
  }};
}

try {
  const port = await devtoolsPort();
  let target;
  for (let i = 0; i < 100; i++) {
    const list = await (await fetch(`http://127.0.0.1:${port}/json/list`,
                                    {signal: AbortSignal.timeout(3000)})).json();
    target = list.find(item => item.type === 'page' &&
      item.url.startsWith('file:'));
    if (target) break;
    await delay(100);
  }
  if (!target) throw Error('Chrome did not open the synthetic local page');
  const conn = await connect(target.webSocketDebuggerUrl);
  socket = conn.ws;
  await conn.call('Runtime.enable');
  const expression = `(async()=>{
    for(let i=0;i<300;i++){
      const value=document.getElementById('payload')?.textContent;
      if(value && value!=='PENDING') return value;
      await new Promise(done=>setTimeout(done,50));
    }
    throw Error('synthetic canvas page did not finish');
  })()`;
  let timeoutId;
  let evaluated;
  try {
    evaluated = await Promise.race([
      conn.call('Runtime.evaluate', {
        expression, awaitPromise: true, returnByValue: true,
      }),
      new Promise((_, reject) => {
        timeoutId = setTimeout(() => reject(Error('CDP payload timeout')), 25000);
      }),
    ]);
  } finally {
    clearTimeout(timeoutId);
  }
  if (evaluated.exceptionDetails) {
    throw Error('Chrome evaluation failed: ' +
                JSON.stringify(evaluated.exceptionDetails).slice(0, 300));
  }
  const value = evaluated.result?.value;
  if (typeof value !== 'string' || !value || value.startsWith('ERROR:')) {
    throw Error('Local font page failed: ' + String(value).slice(0, 300));
  }
  if (!/^[A-Za-z0-9+/=]+$/.test(value)) throw Error('Invalid payload encoding');
  await writeFile(outputPayload, value, 'ascii');
  console.log('Wrote synthetic atlas payload (' + value.length + ' characters)');
  conn.ws.send(JSON.stringify({id: 99999, method: 'Browser.close'}));
  await delay(250);
} finally {
  socket?.close();
  chrome.kill();
}

