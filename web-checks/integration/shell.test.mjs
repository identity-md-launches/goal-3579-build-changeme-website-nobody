import assert from 'node:assert/strict';
import test from 'node:test';
import { createProofFetch, createReadRequest, mountShell } from '../../dist/app.mjs';
import { createReader, createSync, deriveRound } from '../../dist/chain/index.mjs';
import { createProofClient } from '../../dist/proof/index.mjs';
import { selectVersion } from '../../dist/frame/index.mjs';
import { bytesToHex, IPFS_ORIGIN, loadDeployment } from '../../dist/core/index.mjs';
import { ALICE, BOB } from '../chain/fixture.mjs';
import { fixture, CID, PROOF, PROOF_PATH } from './fixture.mjs';

test('normal static entry and relative module assets are served without fixtures', async () => {
  const f = fixture();
  const { base, fetch } = offlineOrigin(f);
  assert.equal(typeof mountShell, 'function');
  const response = await fetch(base);
  assert.equal(response.status, 200);
  const html = await response.text();
  assert.match(html, /data-changeme-shell/);
  assert.match(html, /<script type="module" src="\.\/app\.mjs">/);
  assert.match(html, /connect-src 'self'/);
  for (const asset of ['app.mjs', 'assets/shell.css', 'frame/frame.css',
    ...['chain', 'core', 'frame', 'proof', 'view', 'wallet'].map(name => name + '/index.mjs')]) {
    const file = await fetch(new URL(asset, base));
    assert.equal(file.status, 200, asset);
    assert.doesNotMatch(await file.text(), /fixtureWalletRequest|web-checks\/integration/);
  }
  const missing = await loadDeployment({
    origin: new URL(base).origin, fetch, request: () => assert.fail('Read RPC with no deployment'),
  });
  assert.equal(missing.status, 'read-only');
  assert.equal(missing.reason, 'deployment-missing');
  assert.deepEqual(f.walletCalls, []);
});

test('static-origin transports feed coherent sync, pending, timeout, late acceptance and proof', async t => {
  const f = fixture();
  const { base, fetch } = offlineOrigin(f);
  f.configure();
  const life = new AbortController();
  t.after(() => life.abort());
  const request = createReadRequest(new URL('rpc', base).href, fetch, life.signal);
  await assert.rejects(request({ method: 'eth_sendTransaction', params: [] }), /Unsupported/);
  const deployment = await loadDeployment({ origin: new URL(base).origin, fetch, request });
  assert.equal(deployment.status, 'verified');
  const reader = createReader({ deployment, request, confirmations: 0n });
  const errors = [];
  const sync = createSync({ reader, onError: error => errors.push(error) });
  const proofClient = createProofClient({ reader, fetch: createProofFetch(base, fetch, life.signal) });
  t.after(() => { sync.destroy(); proofClient.destroy(); reader.destroy(); });
  const initial = await sync.setAccount(ALICE);
  assert.equal(initial.snapshot.messages.length, 0);
  assert.equal(initial.funds.block.hash, initial.snapshot.block.hash);
  assert.equal(selectVersion(initial.history).selection, null);
  f.chain.mine(tx => tx.add(BOB, 'keep the border', true));
  const pending = await sync.refresh();
  assert.equal(deriveRound(pending.snapshot).phase, 'pending');
  assert.equal(pending.snapshot.messages[0].author, BOB);
  f.advance();
  const timedOut = deriveRound((await sync.refresh()).snapshot);
  assert.equal(timedOut.canRetry, true);
  assert.equal(timedOut.canSkip, false);
  f.accept(1n);
  const success = await sync.refresh();
  assert.equal(success.snapshot.currentRound, 2n);
  assert.deepEqual(selectVersion(success.history).selection, { kind: 'saved', round: 1n, cid: CID });
  f.setCorruptProof(true);
  assert.equal((await proofClient.load(success.snapshot.lastSuccess)).status, 'unavailable');
  f.setCorruptProof(false);
  const proof = await proofClient.load(success.snapshot.lastSuccess);
  assert.equal(proof.status, 'verified');
  assert.equal(proof.hex, bytesToHex(PROOF));
  assert.deepEqual(f.proofCalls, [PROOF_PATH, PROOF_PATH]);
  f.setRpcDown(true);
  assert.equal(await sync.refresh(), null);
  assert.equal(sync.state.stale, true);
  assert.equal(errors.length, 1);
  f.setRpcDown(false);
  assert.equal((await sync.refresh()).stale, false);
  assert.deepEqual(f.walletCalls, []);
});

test('proof relay rejects untrusted input and upstream provenance failures', async () => {
  const base = 'https://shell.example/site/';
  const canonical = IPFS_ORIGIN + PROOF_PATH;
  let calls = 0;
  const read = createProofFetch(base, async (url, options) => {
    calls++;
    assert.equal(url, new URL('.' + PROOF_PATH, base).href);
    assert.equal(options.redirect, 'error');
    return { url, redirected: false, headers: new Headers() };
  });
  const options = { redirect: 'error' };
  await assert.rejects(read(canonical + '?x', options), /Invalid proof destination/);
  await assert.rejects(read('https://other.example' + PROOF_PATH, options), /Invalid proof destination/);
  assert.equal(calls, 0);
  await assert.rejects(read(canonical, options), /did not attest/);
  assert.equal(calls, 1);
});

function offlineOrigin(f) {
  const base = 'https://shell.example/site/';
  const fetch = async (target, options = {}) => {
    const url = new URL(target);
    assert.equal(url.origin, new URL(base).origin);
    options.signal?.throwIfAborted();
    const req = {
      url: url.pathname + url.search,
      method: options.method ?? 'GET',
      async *[Symbol.asyncIterator]() { if (options.body) yield options.body; },
    };
    const headers = new Headers();
    let response;
    const res = {
      statusCode: 200,
      setHeader: (name, value) => headers.set(name, value),
      end(body) { response = new Response(body, { status: this.statusCode, headers }); },
    };
    await f.serve(req, res);
    Object.defineProperty(response, 'url', { value: url.href });
    return response;
  };
  return { base, fetch };
}
