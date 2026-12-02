import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { mkdir, mkdtemp, readFile, rm } from 'node:fs/promises';
import { createServer } from 'node:https';
import { once } from 'node:events';
import { resolve } from 'node:path';
import { pathToFileURL } from 'node:url';
import { BOB, CAROL, DAVE, ERIN, ADDRESS, OPEN_PRICE, CONTINUE_PRICE } from '../chain/fixture.mjs';
import { bytesToHex, encodeCall, formatIMD, IMD_ADDRESS, IPFS_ORIGIN, retryParentBytes } from '../../dist/core/index.mjs';
import { fixture, CID, CID_TWO, PROOF } from './fixture.mjs';

const [entry, executablePath] = process.argv.slice(2);
if (!entry || !executablePath) throw new Error('Supply playwright-core ESM entry and Chromium executable paths.');
const { chromium } = await import(pathToFileURL(resolve(entry)).href);
const scratch = resolve('test/scratch');
await mkdir(scratch, { recursive: true });
const directory = await mkdtemp(scratch + '/site-tls-');
const f = fixture();
let server, browser, page;
try {
  execFileSync('openssl', ['req', '-x509', '-newkey', 'rsa:2048', '-nodes', '-days', '1',
    '-subj', '/CN=localhost', '-addext', 'subjectAltName=IP:127.0.0.1', '-keyout', 'key.pem',
    '-out', 'cert.pem'], { cwd: directory, stdio: 'ignore' });
  server = createServer({
    key: await readFile(directory + '/key.pem'), cert: await readFile(directory + '/cert.pem'),
  }, (req, res) => { f.serve(req, res).catch(() => { res.statusCode = 500; res.end(); }); });
  server.listen(0, '127.0.0.1');
  await once(server, 'listening');
  const origin = `https://127.0.0.1:${server.address().port}`;
  browser = await chromium.launch({ executablePath, headless: true, args: ['--no-sandbox', '--disable-dev-shm-usage'] });
  const context = await browser.newContext({ ignoreHTTPSErrors: true });
  page = await context.newPage();
  page.setDefaultTimeout(10000);
  const errors = [], unexpected = [], frameRequests = [];
  page.on('pageerror', error => errors.push(error.message));
  await context.route('**/*', route => {
    const url = route.request().url();
    if (new URL(url).origin === origin) return route.continue();
    if ([CID, CID_TWO].some(cid => url === `${IPFS_ORIGIN}/ipfs/${cid}/`)) {
      frameRequests.push(url);
      return route.fulfill({ contentType: 'text/html', body: '<title>Fixture page</title><p>fixture publication</p>' });
    }
    unexpected.push(url);
    return route.abort();
  });
  await page.exposeBinding('fixtureWalletRequest', ({ frame }, payload) => {
    assert.equal(frame, page.mainFrame());
    return f.walletRequest(payload);
  });
  await page.addInitScript(() => {
    if (window !== window.top) return;
    const listeners = new Map();
    window.ethereum = {
      request: payload => window.fixtureWalletRequest(payload),
      on(name, fn) { if (!listeners.has(name)) listeners.set(name, new Set()); listeners.get(name).add(fn); },
      removeListener(name, fn) { listeners.get(name)?.delete(fn); },
    };
    window.fixtureAccountChanged = () => listeners.get('accountsChanged')?.forEach(fn => fn());
  });

  const control = key => page.locator(`[data-action="${key}"]`);
  const message = page.locator('[data-message]');
  const refresh = () => page.getByRole('button', { name: 'refresh', exact: true }).click();
  const visible = locator => locator.waitFor({ state: 'visible', timeout: 8000 });
  const disabled = async locator => page.waitForFunction(selector => document.querySelector(selector)?.disabled, await locator.evaluate(el =>
    el.hasAttribute('data-message') ? '[data-message]' : `[data-action="${el.dataset.action}"]`));
  const assertApproval = (index, due) => {
    assert.equal(f.sent[index].to, IMD_ADDRESS);
    assert.equal(f.sent[index].data, encodeCall('imd', 'approve', [ADDRESS, due]));
  };
  const submit = async (controlName, text) => {
    await message.fill(text);
    await control(controlName).click();
    await visible(page.getByRole('region', { name: 'Review wallet action' }));
    await page.getByRole('button', { name: 'confirm', exact: true }).click();
    await visible(page.getByText('action: confirmed', { exact: true }));
  };
  const handoff = async account => {
    f.setAccount(account);
    await page.evaluate(() => window.fixtureAccountChanged());
    await page.waitForFunction(() => document.querySelector('[data-action="connect"]')?.textContent === 'disconnect' &&
      !document.querySelector('[data-action="add"]')?.disabled);
  };

  await page.goto(origin + '/site/');
  await control('chat').click();
  await visible(page.getByText('No deployment has been configured.'));
  await disabled(control('connect'));
  assert.equal(await page.locator('[data-version]').textContent(), 'no version yet');
  assert.equal(await page.locator('iframe').count(), 0);
  assert.deepEqual(f.walletCalls, []);
  f.configure();
  await refresh();
  await page.waitForFunction(() => !document.querySelector('[data-action="connect"]')?.disabled);
  assert.deepEqual(f.walletCalls, []);
  await page.evaluate(() => document.querySelector('[data-changeme-shell]').dispatchEvent(new CustomEvent('changeme:connect')));
  assert.deepEqual(f.walletCalls, []);
  await control('connect').click();
  await page.waitForFunction(() => !document.querySelector('[data-action="add"]')?.disabled);
  assert.equal(f.walletCalls.filter(method => method === 'eth_requestAccounts').length, 1);

  const firstDue = (OPEN_PRICE + 4n) / 5n;
  assert.equal(await control('add').textContent(), `add · ${formatIMD(firstDue)} IMD`);
  await message.fill('make it blue');
  await control('add').click();
  await visible(page.getByText('Wish “make it blue”'));
  assert.deepEqual(f.sent, []);
  await page.getByRole('button', { name: 'cancel', exact: true }).click();
  assert.equal(await message.inputValue(), 'make it blue');
  await submit('add', 'make it blue');
  await visible(page.getByText('make it blue', { exact: false }).and(page.locator('.bubble')));
  assertApproval(0, firstDue);
  assert.equal(f.sent[1].data, encodeCall('changeme', 'add', ['make it blue', false, '0x']));
  await disabled(control('add'));
  assert.equal(await message.inputValue(), '');

  f.chain.mine(t => {
    for (const author of [BOB, CAROL, DAVE]) t.add(author, 'keep the border');
    t.s.prices.open = 2n * OPEN_PRICE;
  });
  await handoff(ERIN);
  assert.equal(await control('add').textContent(), `add · ${formatIMD(2n * OPEN_PRICE - 4n * firstDue)} IMD`);
  await submit('add', 'add a star');
  assertApproval(2, 2n * OPEN_PRICE - 4n * firstDue);
  assert.equal(f.sent[3].data, encodeCall('changeme', 'add', ['add a star', false, '0x']));
  await visible(page.getByText('build pending — chat is locked while strangers work'));
  await disabled(message);
  assert.equal(await page.locator('.bubble:has(.sender)').count(), 5);
  f.advance();
  await refresh();
  await visible(page.getByText('A late result can still arrive until retry or skip.'));
  await disabled(control('skip'));
  f.setCorruptProof(true);
  f.accept(1n);
  await refresh();
  await visible(page.getByText('Latest build proof unavailable.', { exact: false }));
  await disabled(control('build'));
  f.setCorruptProof(false);
  await refresh();
  await page.waitForFunction(() => !document.querySelector('[data-action="build"]')?.disabled);
  assert.equal(await page.locator('[data-version]').textContent(), 'version 1 of 1');
  await visible(page.frameLocator('iframe').getByText('fixture publication'));
  assert.equal(await page.locator('iframe').getAttribute('sandbox'), 'allow-scripts');
  const generated = page.frames().find(frame => frame.url().startsWith(IPFS_ORIGIN));
  assert.deepEqual(await generated.evaluate(() => [window.origin, typeof window.ethereum]), ['null', 'undefined']);
  assert.ok(f.proofCalls.length >= 2);

  const layout = [];
  for (const width of [320, 390, 1440]) {
    await page.setViewportSize({ width, height: 800 });
    const dimensions = await page.evaluate(() => {
      const rect = selector => {
        const { left, right, top, bottom } = document.querySelector(selector).getBoundingClientRect();
        return { left, right, top, bottom };
      };
      const panel = document.querySelector('.chat-panel');
      return { width: innerWidth, height: innerHeight, scroll: document.documentElement.scrollWidth,
        chatScroll: panel.scrollWidth, chatClient: panel.clientWidth,
        bar: rect('.bar'), chat: rect('.chat-panel'), frame: rect('iframe') };
    });
    const { scroll, bar, chat, frame } = dimensions;
    assert.equal(scroll, width);
    assert.equal(dimensions.chatScroll, dimensions.chatClient);
    assert.ok(bar.left >= 0 && bar.right <= width && bar.bottom <= 800);
    assert.ok(chat.left >= 0 && chat.right <= width && chat.top >= 0 && chat.bottom <= bar.top);
    assert.ok(frame.right <= width && frame.bottom <= bar.top && frame.bottom > 500);
    layout.push(dimensions);
  }

  await submit('build', 'give it stars');
  assertApproval(4, CONTINUE_PRICE);
  assert.equal(f.sent[5].data, encodeCall('changeme', 'add', ['give it stars', true, bytesToHex(PROOF)]));
  f.accept(2n, CID_TWO);
  await refresh();
  await visible(page.getByText('version 2 of 2', { exact: true }));
  await control('previous').click();
  await visible(page.getByText('version 1 of 2', { exact: true }));
  await refresh();
  await visible(page.getByText('version 1 of 2', { exact: true }));
  await control('next').click();
  await visible(page.getByText('version 2 of 2', { exact: true }));

  await submit('build', 'add a moon');
  f.chain.mine(t => t.failure(3n, 2n, hashFailure()));
  await refresh();
  await visible(control('retry'));
  await disabled(control('skip'));
  const parent = 'ABCD5678-abcd-1234-abcd-123456789012';
  await page.locator('[data-retry-parent]').fill(parent);
  await control('retry').click();
  await visible(page.getByText('Retry job ' + parent));
  await page.getByRole('button', { name: 'confirm', exact: true }).click();
  await visible(page.getByText('build pending — chat is locked while strangers work'));
  assertApproval(8, CONTINUE_PRICE);
  assert.equal(f.sent[9].data, encodeCall('changeme', 'retry', [retryParentBytes(parent)]));
  f.advance();
  f.advance();
  await refresh();
  await visible(control('skip'));
  await control('skip').click();
  await visible(page.getByText(/Round 3 · skip · 0 IMD/));
  await page.getByRole('button', { name: 'confirm', exact: true }).click();
  await visible(page.getByText('action: confirmed', { exact: true }));
  assert.equal(f.sent.length, 11);
  assert.equal(f.sent[10].data, encodeCall('changeme', 'skip'));
  assert.equal(f.chain.head.state.current, 4n);
  assert.equal(await page.locator('[data-version]').textContent(), 'version 2 of 2');

  f.setRpcDown(true);
  await refresh();
  await visible(page.getByText('Chain data is stale.', { exact: false }));
  await disabled(control('add'));
  f.setRpcDown(false);
  await refresh();
  await page.waitForFunction(() => !document.querySelector('[data-action="add"]')?.disabled);
  assert.deepEqual(errors, []);
  assert.deepEqual(unexpected, []);
  assert.ok(frameRequests.some(url => url.includes(CID_TWO)));
  console.log(JSON.stringify({ browser: browser.version(), outcome: 'passed', layout, transactions: f.sent.length,
    checks: ['no deployment', 'initial collection', 'cancel', 'fifth message and push', 'exact approvals',
      'pending lock', 'late result', 'corrupt and exact proof', 'saved navigation', 'retry', 'timed skip', 'stale read recovery'] }, null, 2));
} catch (error) {
  if (page) console.error(await page.locator('.shell').innerText({ timeout: 1000 }).catch(() => 'Page unavailable.'));
  throw error;
} finally {
  await browser?.close();
  if (server?.listening) await new Promise(done => server.close(done));
  await rm(directory, { recursive: true, force: true });
}

function hashFailure() { return '0x' + 'ab'.repeat(32); }
