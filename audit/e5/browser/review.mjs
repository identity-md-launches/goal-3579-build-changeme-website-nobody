// Independent browser review driver. Run from repo root: node audit/e5/browser/review.mjs <playwright-core/index.mjs> <chromium executable>
// Needs fonts (FONTCONFIG_FILE) or Chromium renderers crash on form controls. Writes captures/ and observations.json here.
import { execFileSync } from 'node:child_process';
import { mkdir, mkdtemp, readFile, writeFile } from 'node:fs/promises';
import { createServer } from 'node:https';
import { once } from 'node:events';
import { resolve } from 'node:path';
import { pathToFileURL } from 'node:url';
import { BOB, CAROL, DAVE, ERIN, ALICE } from '../../../web-checks/chain/fixture.mjs';
import { IPFS_ORIGIN } from '../../../dist/core/index.mjs';
import { fixture, CID, CID_TWO } from '../../../web-checks/integration/fixture.mjs';

const [entry, executablePath] = process.argv.slice(2);
const { chromium } = await import(pathToFileURL(resolve(entry)).href);
const out = resolve('audit/e5/browser/captures');
await mkdir(out, { recursive: true });
const dir = await mkdtemp((process.env.TMPDIR || '/tmp') + '/tls-');
execFileSync('openssl', ['req', '-x509', '-newkey', 'rsa:2048', '-nodes', '-days', '1', '-subj', '/CN=localhost',
  '-addext', 'subjectAltName=IP:127.0.0.1', '-keyout', 'key.pem', '-out', 'cert.pem'], { cwd: dir, stdio: 'ignore' });
const f = fixture();
const server = createServer({ key: await readFile(dir + '/key.pem'), cert: await readFile(dir + '/cert.pem') },
  (q, r) => { f.serve(q, r).catch(() => { r.statusCode = 500; r.end(); }); });
server.listen(0, '127.0.0.1'); await once(server, 'listening');
const origin = `https://127.0.0.1:${server.address().port}`;
const results = {};
const rec = (id, outcome, data = {}) => { results[id] = { outcome, ...data }; console.log(id, outcome, JSON.stringify(data).slice(0, 400)); };

const HOSTILE = `<!doctype html><title>hostile fixture</title><p id=p>hostile publication</p>
<a id=top href="https://evil.example/top" target="_top">top link</a>
<a id=blank href="https://evil.example/blank" target="_blank">blank link</a>
<form id=f action="https://evil.example/form" target="_top" method=get><button id=fb>go</button></form>
<script>
window.__ran = true; document.title = 'script-ran';
const log = []; window.__log = log;
try { const w = window.open('https://evil.example/popup'); log.push('open:' + (w ? 'window' : 'null')); } catch (e) { log.push('open-throw'); }
try { top.location.href = 'https://evil.example/toploc'; log.push('top-assign-ok'); } catch (e) { log.push('top-throw'); }
try { document.getElementById('blank').click(); log.push('blank-click-dispatched'); } catch (e) { log.push('blank-throw'); }
try { document.getElementById('f').submit(); log.push('form-submitted'); } catch (e) { log.push('form-throw'); }
setTimeout(() => { try { top.location = 'https://evil.example/timer'; } catch (e) { log.push('timer-throw'); } }, 300);
try { parent.postMessage({ type: 'changeme:connect' }, '*'); parent.postMessage('navigate', '*'); log.push('post-ok'); } catch (e) { log.push('post-throw'); }
const n = document.createElement('iframe'); n.src = 'https://evil.example/nested'; document.body.append(n);
fetch('https://evil.example/fetch').catch(() => log.push('fetch-blocked'));
log.push('eth:' + typeof window.ethereum);
try { localStorage.x = 1; log.push('storage-ok'); } catch (e) { log.push('storage-throw'); }
</script>`;

const browser = await chromium.launch({ executablePath, headless: true, args: ['--no-sandbox', '--disable-dev-shm-usage'] });
const context = await browser.newContext({ ignoreHTTPSErrors: true });
const popups = [];
const frameDocs = [], unexpected = [];
await context.route('**/*', route => {
  const url = route.request().url();
  if (new URL(url).origin === origin) return route.continue();
  if (url === `${IPFS_ORIGIN}/ipfs/${CID}/`) { frameDocs.push(url); return route.fulfill({ contentType: 'text/html', body: HOSTILE }); }
  if (url === `${IPFS_ORIGIN}/ipfs/${CID_TWO}/`) { frameDocs.push(url); return route.fulfill({ contentType: 'text/html', body: '<title>v</title><p>second fixture publication</p>' }); }
  unexpected.push(url); return route.abort();
});
const page = await context.newPage();
context.on('page', p => { popups.push(p.url()); });
page.setDefaultTimeout(8000);
const errors = []; page.on('pageerror', e => errors.push(e.message));
const consoleCsp = []; page.on('console', m => { if (/Content Security Policy|sandbox|Blocked/i.test(m.text())) consoleCsp.push(m.text().slice(0, 200)); });
await page.addInitScript(() => { if (window !== window.top) return; window.ethereum = { request: p => window.fixtureWalletRequest(p), on() {}, removeListener() {} }; });
await page.exposeBinding('fixtureWalletRequest', (_s, p) => f.walletRequest(p));
const shot = async (name, width, height = 800) => { await page.setViewportSize({ width, height }); await page.waitForTimeout(150); await page.screenshot({ path: `${out}/${name}-${width}.png` }); return `captures/${name}-${width}.png`; };
const refresh = async () => { await page.getByRole('button', { name: 'refresh', exact: true }).click(); await page.waitForTimeout(700); };
const text = s => page.locator(s).first().textContent().catch(() => null);
const overflow = () => page.evaluate(() => { const p = document.querySelector('.chat-panel'); const b = document.querySelector('.bar').getBoundingClientRect();
  return { vw: innerWidth, scrollW: document.documentElement.scrollWidth, chatScroll: p ? p.scrollWidth : null, chatClient: p ? p.clientWidth : null, barBottom: b.bottom, vh: innerHeight }; });
const step = async (id, fn) => { try { await fn(); } catch (e) { rec(id, 'error', { error: String(e.message).slice(0, 300) }); } };

await step('A-no-deployment', async () => {
  await page.goto(origin + '/site/');
  await page.waitForTimeout(800);
  const caps = [await shot('A-no-deployment', 1440), await shot('A-no-deployment', 390)];
  await page.locator('[data-action="chat"]').click();
  await page.waitForTimeout(300);
  caps.push(await shot('A-no-deployment-chat', 390));
  rec('A-no-deployment', 'observed', { version: await text('[data-version]'), iframes: await page.locator('iframe').count(),
    readOnly: await page.getByText('No deployment has been configured.').count(), connectDisabled: await page.locator('[data-action="connect"]').isDisabled(),
    walletCalls: [...f.walletCalls], caps });
});

await step('B-empty-round', async () => {
  f.configure(); await refresh();
  const panel = await text('[data-chat-panel]');
  const caps = [await shot('B-empty-round-chat', 1440), await shot('B-empty-round-chat', 320)];
  rec('B-empty-round', 'observed', { version: await text('[data-version]'), bubbles: await page.locator('.bubble').count(),
    panelText: panel?.replace(/\s+/g, ' ').slice(0, 300), addLabel: await text('[data-action="add"]'), buildLabel: await text('[data-action="build"]'), caps });
});

await step('C-senders', async () => {
  const long = 'a'.repeat(80);
  f.chain.mine(t => { t.add(BOB, 'make it blue'); t.add(CAROL, long); t.add(DAVE, 'add a star!'); });
  await refresh();
  const bubbles = await page.locator('.bubble').evaluateAll(n => n.map(b => ({ sender: b.querySelector('.sender')?.textContent, text: b.textContent })));
  const of = {};
  for (const w of [320, 390, 1440]) { await page.setViewportSize({ width: w, height: 800 }); await page.waitForTimeout(150); of[w] = await overflow(); }
  const caps = [await shot('C-senders-chat', 1440), await shot('C-senders-chat', 390), await shot('C-senders-chat', 320)];
  rec('C-senders', 'observed', { bubbles, overflow: of, caps });
});

await step('D-keyboard', async () => {
  await page.setViewportSize({ width: 1440, height: 800 });
  await page.locator('[data-action="chat"]').click(); await page.waitForTimeout(200);
  const expandedClosed = await page.locator('[data-action="chat"]').getAttribute('aria-expanded');
  await page.evaluate(() => document.activeElement?.blur());
  const order = [];
  for (let i = 0; i < 14; i++) { await page.keyboard.press('Tab'); order.push(await page.evaluate(() => { const a = document.activeElement; return a ? `${a.tagName.toLowerCase()}${a.dataset.action ? '[' + a.dataset.action + ']' : ''}${a.getAttribute('aria-label') ? '(' + a.getAttribute('aria-label') + ')' : ''}:${(a.textContent || a.title || '').trim().slice(0, 20)}` : null; })); }
  await page.locator('[data-action="chat"]').focus(); await page.keyboard.press('Enter'); await page.waitForTimeout(200);
  const expandedAfterEnter = await page.locator('[data-action="chat"]').getAttribute('aria-expanded');
  await page.keyboard.press('Tab');
  const afterChatTab = await page.evaluate(() => document.activeElement?.outerHTML.slice(0, 80));
  const focusVisible = await page.evaluate(() => { const a = document.activeElement; const s = getComputedStyle(a); return { outline: s.outlineStyle + ' ' + s.outlineWidth, box: s.boxShadow }; });
  await shot('D-keyboard-focus', 1440);
  rec('D-keyboard', 'observed', { expandedClosed, order, expandedAfterEnter, afterChatTab, focusVisible, roles: await page.evaluate(() => [...document.querySelectorAll('[role],[aria-label],[aria-live]')].map(e => e.tagName + ':' + (e.getAttribute('role') || '') + ':' + (e.getAttribute('aria-label') || '') + ':' + (e.getAttribute('aria-live') || ''))) });
});

await step('E-history', async () => {
  // round 1 success saved CID (hostile doc); round 2 failed+skipped; round 3 success unsaved; round 4 success invalid cid; round 5 success saved CID_TWO
  f.chain.mine(t => { t.add(ERIN, 'five'); t.add(ALICE, 'six'); });
  f.accept(1n, CID);
  for (let i = 0; i < 3; i++) f.chain.mine();
  f.chain.mine(t => { for (const a of [BOB, CAROL, DAVE, ERIN, ALICE]) t.add(a, 'r2'); t.failure(2n, 2n, '0x' + '00'.repeat(32)); });
  f.advance(); f.chain.mine(t => t.skip());
  f.chain.mine(t => { for (const a of [BOB, CAROL, DAVE, ERIN, ALICE]) t.add(a, 'r3'); });
  f.chain.mine(t => t.result(3n, '0x' + '11'.repeat(32), 'ipfs://x/result.json'));
  f.chain.mine(t => { for (const a of [BOB, CAROL, DAVE, ERIN, ALICE]) t.add(a, 'r4'); });
  f.chain.mine(t => t.result(4n, '0x' + '12'.repeat(32), 'ipfs://y/result.json'));
  f.chain.mine(t => { for (const a of [BOB, CAROL, DAVE, ERIN, ALICE]) t.add(a, 'r5'); });
  f.chain.mine(t => t.result(5n, '0x' + '13'.repeat(32), 'ipfs://z/result.json'));
  f.chain.mine(t => t.save(CID_TWO));
  for (let i = 0; i < 4; i++) f.chain.mine();
  await refresh(); await page.waitForTimeout(800);
  const seq = [];
  const snap = async () => ({ version: await text('[data-version]'), prevDisabled: await page.locator('[data-action="previous"]').isDisabled(),
    nextDisabled: await page.locator('[data-action="next"]').isDisabled(), iframeSrc: await page.locator('iframe').getAttribute('src', { timeout: 500 }).catch(() => null),
    status: (await text('.changeme-frame [role=status]'))?.trim() });
  seq.push(await snap()); await shot('E-history-latest', 1440);
  for (let i = 0; i < 4; i++) { if (await page.locator('[data-action="previous"]').isDisabled()) break; await page.locator('[data-action="previous"]').click(); await page.waitForTimeout(500); seq.push(await snap()); await shot(`E-history-prev${i + 1}`, 1440); }
  rec('E-history', 'observed', { seq });
});

await step('F-hostile-frame', async () => {
  // currently on version 1 (CID → hostile doc) if history worked
  await page.waitForTimeout(2500);
  const fr = page.frames().find(x => x.url().startsWith(IPFS_ORIGIN + '/ipfs/' + CID));
  const inner = fr ? await fr.evaluate(() => ({ ran: window.__ran, title: document.title, log: window.__log, origin: window.origin })) : null;
  let userTopClick = null;
  if (fr) { await page.setViewportSize({ width: 1440, height: 800 });
    await fr.locator('#top').click({ timeout: 3000 }).catch(e => { userTopClick = 'click-error ' + e.message.slice(0, 80); });
    await fr.locator('#blank').click({ timeout: 3000, modifiers: [] }).catch(() => {});
    await page.waitForTimeout(1000); }
  const iframe = await page.locator('iframe').evaluate(e => ({ sandbox: e.getAttribute('sandbox'), allow: e.getAttribute('allow'), referrer: e.getAttribute('referrerpolicy'), title: e.title })).catch(() => null);
  const exit = await page.locator('.changeme-frame a').evaluate(a => ({ href: a.href, target: a.target, rel: a.rel, hidden: a.hidden, text: a.textContent })).catch(() => null);
  rec('F-hostile-frame', 'observed', { inner, userTopClick, topUrl: page.url(), popups: [...popups], iframe, exit, frameDocs: [...new Set(frameDocs)], unexpected: [...new Set(unexpected)], csp: consoleCsp.slice(0, 8) });
  await shot('F-hostile-frame', 1440);
  // untrusted synthetic click on exit link must not leave
  const before = page.url();
  await page.evaluate(() => document.querySelector('.changeme-frame a')?.click());
  await page.waitForTimeout(500);
  const afterSynthetic = page.url();
  let afterReal = null;
  if (exit && !exit.hidden) { await page.locator('.changeme-frame a').click(); await page.waitForTimeout(1200); afterReal = page.url(); }
  rec('F-exit', 'observed', { before, afterSynthetic, afterReal });
});

rec('Z-summary', 'observed', { pageErrors: errors, unexpected: [...new Set(unexpected)], popups });
await writeFile(resolve('audit/e5/browser/observations.json'), JSON.stringify({ browser: 'Chromium ' + browser.version(), origin: 'https://127.0.0.1:<ephemeral>/site/ (local static copy of dist/ via web-checks/integration/fixture.mjs)', results }, null, 2) + '\n');
await browser.close(); server.close();
