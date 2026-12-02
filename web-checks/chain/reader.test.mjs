import test from 'node:test';
import assert from 'node:assert/strict';
import { BUILD, ZERO_HASH, TIMEOUT_SECONDS, createShellState, loadDeployment } from '../../dist/core/index.mjs';
import { createReader, openReader, createSync, deriveRound, toNotice, ChainReadError } from '../../dist/chain/index.mjs';
import { FakeChain, ADDRESS, INCEPTION, ALICE, BOB, CAROL, DAVE, ERIN, OPEN_PRICE, CONTINUE_PRICE, hashOf } from './fixture.mjs';

const T = TIMEOUT_SECONDS;
const ceil5 = p => p / 5n + (p % 5n ? 1n : 0n);
const CID = 'bafybeigdyrzt5sfp7udm7hu76uh7y26nf3efuylqabf3oclgtqy55fbzdi';
const reader = (chain, options = {}) => createReader({ request: chain.request, deployment: chain.deployment(), confirmations: 0n, ...options });
const rejectsCode = (promise, code) => assert.rejects(promise, e => e instanceof ChainReadError && e.code === code);
const fiveAdds = (tx, push = false) => {
  tx.add(ALICE, 'make it blue'); tx.add(BOB, 'add a cat!');
  if (push) return tx.add(CAROL, 'now please', true);
  tx.add(CAROL, 'a big title'); tx.add(DAVE, 'more cats?'); return tx.add(ERIN, 'and a footer.');
};
const writes = calls => calls.filter(c => !['eth_chainId', 'eth_getBlockByNumber', 'eth_getCode', 'eth_call', 'eth_getLogs'].includes(c.method));

test('missing or unverified deployment never creates a live reader', async () => {
  const chain = new FakeChain();
  assert.throws(() => createReader({ request: chain.request, deployment: createShellState().deployment }), e => e.code === 'deployment-unverified');
  assert.throws(() => createReader({ request: chain.request, deployment: undefined }), e => e.code === 'deployment-unverified');
  const tampered = chain.deployment(); tampered.manifest.runtimeKeccak256 = '0x' + '01'.repeat(32);
  assert.throws(() => createReader({ request: chain.request, deployment: tampered }), e => e.code === 'deployment-unverified');
  for (const manifest of [undefined, null, {}]) {
    const opened = await openReader({ manifest, request: chain.request });
    assert.equal(opened.reader, null); assert.equal(opened.deployment.status, 'read-only');
  }
  const missing = await loadDeployment({ origin: 'https://changeme.imd.site', fetch: async () => new Response('', { status: 404 }), request: chain.request });
  assert.deepEqual([missing.status, missing.reason], ['read-only', 'deployment-missing']);
  assert.equal(chain.calls.length, 0, 'no RPC without a deployment record');
});

test('openReader verifies chain, block, code identity and constants before live mode', async () => {
  const chain = new FakeChain(); chain.advance(12n);
  const manifest = { schemaVersion: 1, chainId: 1, address: ADDRESS, inceptionBlock: INCEPTION.toString(), inceptionBlockHash: chain.inception.hash,
    runtimeKeccak256: BUILD.runtimeKeccak256, abiKeccak256: BUILD.abiKeccak256, sourceHash: BUILD.sourceHash };
  // The core verifier also reads IMD()/INTAKE()/TIMEOUT(); answer those from the reviewed constants.
  const { createInterface, IMD_ADDRESS, INTAKE_ADDRESS } = await import('../../dist/core/index.mjs');
  const iface = createInterface();
  chain.hooks.push(({ method, params }) => {
    if (method !== 'eth_call' || params[0].to !== ADDRESS) return undefined;
    const name = iface.parseTransaction({ data: params[0].data }).name;
    if (name === 'IMD') return iface.encodeFunctionResult('IMD()', [IMD_ADDRESS]);
    if (name === 'INTAKE') return iface.encodeFunctionResult('INTAKE()', [INTAKE_ADDRESS]);
    if (name === 'TIMEOUT') return iface.encodeFunctionResult('TIMEOUT()', [T]);
    return undefined;
  });
  const opened = await openReader({ manifest, request: chain.request, confirmations: 0n });
  assert.equal(opened.deployment.status, 'verified');
  assert.equal((await opened.reader.readSnapshot()).currentRound, 1n);
  const wrongChain = await openReader({ manifest, request: async a => a.method === 'eth_chainId' ? '0x5' : chain.request(a) });
  assert.deepEqual([wrongChain.deployment.reason, wrongChain.reader], ['chain-mismatch', null]);
  const other = new FakeChain({ runtime: '0x6000' }); other.advance(12n);
  const bad = await openReader({ manifest: { ...manifest, inceptionBlockHash: other.inception.hash }, request: other.request });
  assert.deepEqual([bad.deployment.reason, bad.reader], ['runtime-mismatch', null]);
  // A reader created from a stale verification still re-checks code at every new pinned block.
  await rejectsCode(reader(other).readSnapshot(), 'runtime-mismatch');
  await rejectsCode(createReader({ request: async a => a.method === 'eth_chainId' ? '0xa' : chain.request(a), deployment: chain.deployment() }).readSnapshot(), 'chain-mismatch');
  assert.deepEqual(writes(chain.calls), []);
});

test('empty deployment: round 1 collecting, no messages, open quotes, empty history', async () => {
  const chain = new FakeChain(); chain.mine(tx => tx.fund(ALICE, 10n ** 18n, 7n));
  const r = reader(chain);
  const all = await r.readAll({ account: ALICE });
  const { snapshot, history, funds } = all;
  assert.equal(snapshot.block.hash, chain.head.hash);
  assert.equal(history.block, snapshot.block); assert.equal(funds.block, snapshot.block);
  assert.deepEqual([snapshot.currentRound, snapshot.lastSuccessfulRound, snapshot.lastVersionRound, snapshot.proofRecoveryAt], [1n, 0n, 0n, 0n]);
  assert.deepEqual(snapshot.messages, []); assert.equal(snapshot.lastSuccess, null);
  assert.deepEqual(snapshot.prices, { open: OPEN_PRICE, continue: CONTINUE_PRICE });
  assert.equal(snapshot.round.requestId, ZERO_HASH); assert.equal(snapshot.round.originalParent, '0x');
  assert.deepEqual(history.entries, []);
  assert.deepEqual([funds.address, funds.balance, funds.allowance], [ALICE, 10n ** 18n, 7n]);
  const d = deriveRound(snapshot, { account: ALICE });
  assert.equal(d.phase, 'collecting'); assert.equal(d.canAdd, true); assert.equal(d.proofNeeded, false);
  assert.equal(d.quotes.add.due, ceil5(OPEN_PRICE)); assert.equal(d.quotes.push.due, OPEN_PRICE);
  assert.equal(d.quotes.retry, null); assert.equal(d.recovery.eligible, false);
  assert.ok(Object.isFrozen(snapshot) && Object.isFrozen(snapshot.prices));
  const alone = await r.readAccount(BOB, { block: snapshot.block });
  assert.deepEqual([alone.balance, alone.allowance, alone.block.hash], [0n, 0n, snapshot.block.hash]);
  // Zero price from Intake means unavailable; quotes become null instead of guessed amounts.
  chain.mine(tx => { tx.s.prices = { open: 0n, cont: CONTINUE_PRICE }; });
  const zero = deriveRound(await r.readSnapshot());
  assert.equal(zero.quotes.add, null);
  assert.deepEqual(writes(chain.calls), []);
});

test('pending round: original authors, paid, token ids; timeout derives failure and retry quote', async () => {
  const chain = new FakeChain();
  chain.mine(tx => fiveAdds(tx));
  const r = reader(chain);
  const s = await r.readSnapshot();
  assert.deepEqual(s.messages.map(m => [m.slot, m.author, m.message, m.paid, m.tokenId]), [
    [1n, ALICE, 'make it blue', ceil5(OPEN_PRICE), 1n], [2n, BOB, 'add a cat!', ceil5(OPEN_PRICE), 2n],
    [3n, CAROL, 'a big title', ceil5(OPEN_PRICE), 3n], [4n, DAVE, 'more cats?', ceil5(OPEN_PRICE), 4n],
    [5n, ERIN, 'and a footer.', ceil5(OPEN_PRICE), 5n]]);
  assert.equal(s.round.pending, true); assert.notEqual(s.round.requestId, ZERO_HASH);
  assert.equal(s.round.contributed, ceil5(OPEN_PRICE) * 5n);
  let d = deriveRound(s, { account: ALICE });
  assert.deepEqual([d.phase, d.canAdd, d.submitted, d.requestedAt, d.timeoutAt], ['pending', false, true, s.round.orderedAt, s.round.orderedAt + T]);
  assert.equal(d.quotes.add, null);
  chain.advance(T);
  const late = await r.readSnapshot();
  d = deriveRound(late);
  assert.deepEqual([late.round.pending, late.round.failed, late.round.failedAt], [false, true, s.round.orderedAt + T]);
  assert.deepEqual([late.failure.status, late.failure.answered], [2n, false]);
  assert.deepEqual([d.phase, d.timedOut, d.canRetry, d.canSkip, d.skipAt], ['failed', true, true, false, s.round.orderedAt + 2n * T]);
  assert.equal(d.quotes.retry.due, OPEN_PRICE);
});

test('failed round: explicit failure, skip only after a day, skipped round never becomes a version', async () => {
  const chain = new FakeChain();
  chain.mine(tx => fiveAdds(tx, true));
  chain.mine(tx => tx.failure(1n, 1n, hashOf('refused')));
  const r = reader(chain);
  let s = await r.readSnapshot();
  assert.equal(s.messages.length, 3);
  assert.deepEqual([s.failure.status, s.failure.reason, s.failure.answered], [1n, hashOf('refused'), true]);
  let d = deriveRound(s);
  assert.deepEqual([d.phase, d.canRetry, d.canSkip, d.failedAt], ['failed', true, false, chain.head.timestamp]);
  chain.advance(T);
  d = deriveRound(await r.readSnapshot());
  assert.equal(d.canSkip, true);
  chain.mine(tx => tx.skip());
  const all = await r.readAll();
  s = all.snapshot;
  assert.deepEqual([s.currentRound, s.lastSuccessfulRound, s.round.count, s.messages.length], [2n, 0n, 0n, 0]);
  assert.deepEqual(all.history.entries, []);
  assert.equal(deriveRound(s).phase, 'collecting');
});

test('retry with a job id: originalParent stays, request time resets', async () => {
  const chain = new FakeChain();
  chain.mine(tx => fiveAdds(tx, true));
  chain.mine(tx => tx.failure(1n, 2n, ZERO_HASH));
  const parent = '0x' + Buffer.from('0e2a1c55-4b8c-4a49-9a5e-2f1f1a3b7c9d').toString('hex');
  chain.mine(tx => tx.retry(parent));
  const s = await reader(chain).readSnapshot();
  assert.deepEqual([s.round.pending, s.round.failedAt, s.round.orderedAt, s.round.originalParent], [true, 0n, chain.head.timestamp, '0x']);
  assert.deepEqual([s.failure.status, s.failure.answered], [0n, false]);
});

test('late success after timeout: accepted state, binding, history, saved CID, completion and card', async () => {
  const chain = new FakeChain();
  chain.mine(tx => fiveAdds(tx));
  chain.advance(T + 5n);
  const r = reader(chain);
  assert.equal(deriveRound(await r.readSnapshot()).phase, 'failed');
  const longUri = 'ipfs://' + 'q'.repeat(200) + '/result.json';
  const resultHash = hashOf('result.json');
  const done = chain.mine(tx => {
    const id = tx.round(1n).requestId;
    tx.completed(hashOf('other'), resultHash, longUri);
    tx.completed(id, resultHash, longUri, { delivered: false });
    tx.completed(id, resultHash, longUri);
    tx.result(1n, resultHash, longUri);
  });
  let all = await r.readAll();
  const s = all.snapshot;
  assert.deepEqual([s.currentRound, s.lastSuccessfulRound, s.lastVersionRound], [2n, 1n, 0n]);
  assert.equal(s.lastSuccess.round, 1n); assert.equal(s.lastSuccess.resultHash, resultHash);
  assert.equal(new TextEncoder().encode(s.lastSuccess.uri).length, 128);
  assert.equal(all.history.entries.length, 1);
  const [entry] = all.history.entries;
  assert.deepEqual([entry.round, entry.cid, entry.resultBlock.hash, entry.versionBlock], [1n, null, done.hash, null]);
  const d = deriveRound(s);
  assert.equal(d.proofNeeded, true); assert.equal(d.quotes.add.due, ceil5(CONTINUE_PRICE));
  assert.equal(d.quotes.push.due, CONTINUE_PRICE); assert.equal(d.quotes.push.requiresProof, true);
  const completion = await r.findCompletion(s.lastSuccess);
  assert.equal(completion.uri, longUri); assert.equal(completion.delivered, true); assert.equal(completion.block.hash, done.hash);
  assert.equal(await r.findCompletion({ ...s.lastSuccess, resultHash: hashOf('forged') }), null);
  await assert.rejects(r.findCompletion({ ...s.lastSuccess, address: '0x' + '99'.repeat(20) }), e => e.code === 'invalid-input');
  let card = await r.readCard(1n);
  assert.deepEqual([card.round, card.slot, card.message, card.cid], [1n, 1n, 'make it blue', null]);
  assert.ok(card.image.startsWith('data:image/svg+xml;base64,'));
  const saved = chain.mine(tx => tx.save(CID));
  all = await r.readAll({ previous: all.history });
  assert.equal(all.snapshot.lastVersionRound, 1n);
  assert.deepEqual([all.history.entries[0].cid, all.history.entries[0].versionBlock.hash], [CID, saved.hash]);
  card = await r.readCard(3n);
  assert.deepEqual([card.cid, card.image], [CID, `ipfs://${CID}/cards/1.png`]);
});

test('proof-recovery eligibility after a nonordering add in a continued round', async () => {
  const chain = new FakeChain();
  chain.mine(tx => fiveAdds(tx, true));
  chain.mine(tx => tx.result(1n, hashOf('r1'), 'ipfs://r1/result.json'));
  const added = chain.mine(tx => tx.add(BOB, 'red please'));
  const r = reader(chain);
  let s = await r.readSnapshot();
  assert.equal(s.proofRecoveryAt, added.timestamp + T);
  let d = deriveRound(s, { account: BOB });
  assert.deepEqual([d.recovery.eligible, d.recovery.canRecover, d.canAdd], [true, false, false]);
  assert.equal(d.quotes.recoverProof.due, CONTINUE_PRICE - ceil5(CONTINUE_PRICE));
  assert.equal(deriveRound(s, { account: ALICE }).recovery.eligible, false);
  chain.advance(T);
  s = await r.readSnapshot();
  assert.equal(deriveRound(s, { account: BOB }).recovery.canRecover, true);
});

test('reorg: history replays from inception; mid-read reorg rejects; lagging RPC cannot roll back', async () => {
  const chain = new FakeChain();
  chain.mine(tx => fiveAdds(tx, true));
  const fork = chain.head.number;
  chain.mine(tx => tx.result(1n, hashOf('a'), 'ipfs://a/result.json'));
  const r = reader(chain);
  const first = await r.readHistory();
  assert.equal(first.entries.length, 1);
  chain.reorg(fork); chain.advance(12n); chain.advance(12n);
  const replay = await r.readHistory({ previous: first });
  assert.deepEqual(replay.entries, []);
  assert.notEqual(replay.block.hash, first.block.hash);
  // Removed logs and a head hash that changes during the read are rejected, never published.
  chain.hooks.push(({ method }) => method === 'eth_getLogs' ? [{ removed: true }] : undefined);
  await rejectsCode(r.readHistory(), 'reorg');
  chain.hooks.length = 0;
  let pinned = 0;
  chain.hooks.push(({ method, params, chain: c }) => {
    if (method === 'eth_getBlockByNumber' && params[0] !== 'latest' && ++pinned === 2) { c.reorg(c.head.number - 1n); c.advance(1n); }
  });
  await rejectsCode(r.readSnapshot(), 'reorg');
  chain.hooks.length = 0;
  const head = await r.readSnapshot();
  const lagging = createReader({ request: async a => a.method === 'eth_getBlockByNumber' && a.params[0] === 'latest' ? chain.request({ method: a.method, params: [`0x${(head.block.number - 1n).toString(16)}`, false] }) : chain.request(a), deployment: chain.deployment(), confirmations: 0n });
  await rejectsCode(lagging.readSnapshot({ notBefore: head.block }), 'stale-block');
});

test('confirmations, log paging and unexplained success are enforced', async () => {
  const chain = new FakeChain();
  chain.mine(tx => fiveAdds(tx, true));
  chain.mine(tx => tx.result(1n, hashOf('p'), 'ipfs://p/result.json'));
  for (let i = 0; i < 6; i++) chain.advance(12n);
  const confirmed = createReader({ request: chain.request, deployment: chain.deployment(), confirmations: 3n, logPageBlocks: 2n });
  chain.hooks.push(({ method, params }) => {
    if (method === 'eth_getLogs' && BigInt(params[0].toBlock) - BigInt(params[0].fromBlock) > 0n) throw new Error('range too large');
  });
  const h = await confirmed.readHistory();
  assert.equal(h.block.number, chain.head.number - 3n);
  assert.equal(h.entries.length, 1);
  chain.hooks.length = 0;
  chain.hooks.push(({ method }) => method === 'eth_getLogs' ? [] : undefined);
  await rejectsCode(reader(chain).readHistory(), 'logs-incomplete');
  const fresh = new FakeChain();
  await rejectsCode(createReader({ request: fresh.request, deployment: fresh.deployment() }).readSnapshot(), 'not-confirmed');
});

test('sync: one block per refresh, account change discards older generation, destroy cancels', async () => {
  const chain = new FakeChain();
  chain.mine(tx => { tx.fund(ALICE, 5n, 1n); tx.fund(BOB, 9n, 2n); });
  const r = reader(chain);
  const updates = [], errors = [];
  let gate = null;
  chain.hooks.push(async ({ method, params }) => {
    if (gate && method === 'eth_call' && params[0].to === '0xd34a99bc0f67ae1bbd63c660e6d0b0dd03e263b7') await gate;
  });
  const sync = createSync({ reader: r, onUpdate: s => updates.push(s), onError: (n, s) => errors.push([n, s]) });
  let release; gate = new Promise(res => { release = res; });
  const forAlice = sync.setAccount(ALICE);
  await new Promise(res => setTimeout(res, 5));
  gate = null;
  const forBob = sync.setAccount(BOB);
  release();
  assert.equal(await forAlice, null);
  const bob = await forBob;
  assert.deepEqual([bob.account, bob.funds.address, bob.funds.balance], [BOB, BOB, 9n]);
  assert.equal(bob.snapshot.block, bob.funds.block); assert.equal(bob.history.block, bob.block);
  assert.equal(updates.length, 1);
  chain.hooks.push(({ method }) => { if (method === 'eth_call') throw new Error('upstream down: <b>secret</b>'); });
  assert.equal(await sync.refresh(), null);
  assert.equal(errors.at(-1)[0].code, 'rpc-invalid'); assert.equal(errors.at(-1)[1].stale, true);
  assert.ok(!errors.at(-1)[0].message.includes('secret'));
  r.destroy();
  await rejectsCode(r.readSnapshot(), 'destroyed');
  assert.equal(toNotice(new Error('x')).code, 'rpc-invalid');
  sync.destroy();
  assert.equal(await sync.refresh(), null);
  assert.deepEqual(writes(chain.calls), []);
});

test('Intake action ids match the contract bytes32 constants (core constants are mis-sized: CHAIN-01)', async () => {
  const { readFileSync } = await import('node:fs');
  const { INTAKE_ACTION_OPEN, INTAKE_ACTION_CONTINUE } = await import('../../dist/chain/index.mjs');
  const { ACTION_OPEN, ACTION_CONTINUE } = await import('../../dist/core/index.mjs');
  const src = readFileSync(new URL('../../src/intake/IIntake.sol', import.meta.url), 'utf8');
  const text = name => src.match(new RegExp(`${name} = "([^"]+)"`))[1];
  const pad = s => '0x' + Buffer.from(s).toString('hex').padEnd(64, '0');
  assert.equal(INTAKE_ACTION_OPEN, pad(text('ACTION_JOB_OPEN')));
  assert.equal(INTAKE_ACTION_CONTINUE, pad(text('ACTION_JOB_CONTINUE')));
  assert.equal(INTAKE_ACTION_OPEN.length, 66); assert.equal(INTAKE_ACTION_CONTINUE.length, 66);
  // Record the upstream defect so a core fix is noticed: remove this pair once core is 32 bytes.
  assert.notEqual(ACTION_OPEN.length, 66); assert.notEqual(ACTION_CONTINUE.length, 66);
  const chain = new FakeChain(); chain.advance(12n);
  const d = deriveRound(await reader(chain).readSnapshot());
  assert.equal(d.quotes.add.action, INTAKE_ACTION_OPEN); assert.equal(d.quotes.push.action, INTAKE_ACTION_OPEN);
});

test('a URI clipped inside a UTF-8 sequence is unavailable text, matched by raw bytes for completion', async () => {
  const chain = new FakeChain();
  chain.mine(tx => fiveAdds(tx, true));
  const longUri = 'ipfs://' + 'x'.repeat(120) + '\u00e9\u00e9/result.json'; // byte 128 splits the first \u00e9
  const resultHash = hashOf('clipped');
  chain.mine(tx => { tx.completed(tx.round(1n).requestId, resultHash, longUri); tx.result(1n, resultHash, longUri); });
  const r = reader(chain);
  const { snapshot, history } = await r.readAll();
  assert.equal(snapshot.lastSuccess.uri, null); assert.equal(history.entries[0].uri, null);
  assert.equal(history.entries[0].resultHash, resultHash);
  const completion = await r.findCompletion(snapshot.lastSuccess);
  assert.equal(completion.uri, longUri);
});

test('a reverting Intake quote is zero (unavailable); a transport failure rejects the snapshot', async () => {
  const chain = new FakeChain();
  chain.mine(tx => { tx.s.prices = { open: null, cont: CONTINUE_PRICE }; });
  const r = reader(chain);
  const s = await r.readSnapshot();
  assert.deepEqual(s.prices, { open: 0n, continue: CONTINUE_PRICE });
  assert.equal(deriveRound(s).quotes.push, null);
  chain.hooks.push(({ method, params }) => {
    if (method === 'eth_call' && params[0].to === '0xa43e6f75ee006411f79ac1c84120606c2330de82') throw new Error('socket hang up');
  });
  await rejectsCode(r.readSnapshot(), 'rpc-invalid');
});
