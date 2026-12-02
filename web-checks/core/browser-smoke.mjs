// Optional real-browser smoke. Arguments: installed playwright-core ESM entry, Chromium executable.
// This is outside the mandatory offline *.test.mjs suite and installs nothing.
import { createServer } from 'node:http';
import { readFile } from 'node:fs/promises';
import { once } from 'node:events';
import { pathToFileURL } from 'node:url';
import assert from 'node:assert/strict';

const [playwrightEntry, executablePath] = process.argv.slice(2);
if (!playwrightEntry || !executablePath) throw Error('Supply playwright-core entry and Chromium executable paths');
const { chromium } = await import(pathToFileURL(playwrightEntry).href);
const site = new URL('../../dist/', import.meta.url);
const server = createServer(async (req, res) => {
  try {
    if (req.url === '/') { res.setHeader('content-type', 'text/html'); return res.end('<!doctype html><title>core import check</title>'); }
    if (!/^\/(core|vendor)\/[a-zA-Z0-9.-]+\.mjs$/.test(req.url)) { res.statusCode = 404; return res.end(); }
    const bytes = await readFile(new URL(req.url.slice(1), site));
    res.setHeader('content-type', 'text/javascript'); res.end(bytes);
  } catch { res.statusCode = 500; res.end(); }
});
server.listen(0, '127.0.0.1');
await once(server, 'listening');
let browser;
try {
  browser = await chromium.launch({ executablePath, headless: true, args: ['--no-sandbox'] });
  const page = await browser.newPage();
  const errors = [], external = [];
  page.on('pageerror', e => errors.push(e.message));
  const origin = `http://127.0.0.1:${server.address().port}`;
  page.on('request', r => { if (!r.url().startsWith(origin + '/')) external.push(r.url()); });
  await page.goto(origin);
  const result = await page.evaluate(async () => {
    const core = await import('/core/index.mjs');
    const div = document.createElement('div');
    let intent;
    div.addEventListener(core.UI_EVENTS.ADD, e => { intent = e.detail; });
    core.emitUiEvent(div, core.UI_EVENTS.ADD, { message: 'blue', push: false });
    const call = core.encodeCall('changeme', 'recoverProof', ['0x0102']);
    return {
      hash: core.keccak256(core.utf8Bytes('abc')),
      abiHash: core.hashJson(core.CHANGEME_ABI), selector: call.slice(0, 10),
      proof: core.decodeCall('changeme', 'recoverProof', call)[0],
      readOnly: core.createShellState().deployment.status,
      due: core.quoteAction({ kind: 'add', price: 11n, contributed: 6n, push: true }).due.toString(),
      intent, nodeGlobals: typeof process !== 'undefined' || typeof Buffer !== 'undefined',
    };
  });
  assert.deepEqual(result, {
    hash: '0x4e03657aea45a94fc7d47ba826c8d667c0d1e6e33a64a036ec44f58fa12d6c45',
    abiHash: '0x6ba81f9cbe27f24e90136db832488e61aacb02ecc7e2f3275200b32d9a68361f',
    selector: '0x2b68492a', proof: '0x0102', readOnly: 'read-only', due: '5',
    intent: { message: 'blue', push: false }, nodeGlobals: false,
  });
  assert.deepEqual(errors, []); assert.deepEqual(external, []);
  console.log(JSON.stringify({ browser: browser.version(), outcome: 'passed', checks: ['ES module imports', 'Keccak', 'ABI identity', 'recovery calldata', 'read-only default', 'dues', 'DOM intent', 'no Node globals', 'no external requests'] }));
} finally {
  await browser?.close();
  await new Promise(resolve => server.close(resolve));
}
