import test from 'node:test';
import assert from 'node:assert/strict';
import { validateMessage, retryParentBytes, hexToBytes, utf8Text, quoteAction, actionFor, formatIMD,
  roundState, recoveryState, hasSubmitted, TIMEOUT_SECONDS, ACTION_OPEN, ACTION_CONTINUE, ZERO_HASH,
  createShellState, IMD_ADDRESS, UI_EVENTS, emitUiEvent, CHANGEME_ABI } from '../../dist/core/index.mjs';
const ADDRESS = '0x' + 'ab'.repeat(20);
const OTHER = '0x' + 'cd'.repeat(20);
const ID = 'b77ef110-7851-45f1-a253-b9cc9d412ae1';
const round = extras => ({ count: 1n, contributed: 1n, requestId: ZERO_HASH, resultHash: ZERO_HASH,
  orderedAt: 0n, failedAt: 0n, pending: false, failed: false, succeeded: false, uri: '', ...extras });

test('messages preserve whitespace and enforce exactly the contract byte whitelist', () => {
  for (const text of ['a', ' ', ' hello, world. 1!?- ', 'a'.repeat(80), 'z9.,!?-']) {
    assert.deepEqual(validateMessage(text), { valid: true, bytes: text.length, reason: null });
  }
  for (const text of ['', 'a'.repeat(81), 'A', 'a\n', 'a\r', 'a\t', '<b>', 'é', '🙂', '\ud800', null]) {
    assert.equal(validateMessage(text).valid, false, JSON.stringify(text));
  }
});

test('retry ID bytes are exact, temporary, case-preserving and never guessed', () => {
  assert.equal(retryParentBytes(), '0x');
  assert.equal(utf8Text(hexToBytes(retryParentBytes(ID.toUpperCase()))), ID.toUpperCase());
  for (const text of [' ' + ID, ID + ' ', ID + '\n', ID.slice(1), 'g' + ID.slice(1), 0]) assert.throws(() => retryParentBytes(text));
});

test('live price dues use integer ceil, contributions, push and fifth-slot rules', () => {
  const base = { kind: 'add', price: 11n, contributed: 6n, count: 2n };
  assert.deepEqual(quoteAction(base), { kind: 'add', action: ACTION_OPEN, price: 11n, messageDue: 3n, due: 3n, ordersBuild: false, requiresProof: false });
  assert.equal(quoteAction({ ...base, push: true }).due, 5n);
  assert.equal(quoteAction({ ...base, count: 4n }).due, 5n);
  assert.equal(quoteAction({ ...base, count: 4n, contributed: 12n }).due, 3n);
  assert.equal(quoteAction({ ...base, contributed: 12n, push: true }).due, 3n);
  assert.equal(quoteAction({ ...base, price: 10n }).messageDue, 2n);
  assert.equal(quoteAction({ ...base, price: 1n, push: true }).due, 1n);
  const continuation = quoteAction({ ...base, lastSuccessfulRound: 8n, push: true });
  assert.equal(continuation.action, ACTION_CONTINUE);
  assert.equal(continuation.requiresProof, true);
  assert.equal(quoteAction({ ...base, lastSuccessfulRound: 8n }).requiresProof, false);
  assert.throws(() => quoteAction({ ...base, count: 5n }));
  assert.throws(() => quoteAction({ ...base, price: 0n }));
  assert.throws(() => quoteAction({ ...base, price: 11 }));
  assert.throws(() => quoteAction({ ...base, contributed: -1n }));
  assert.throws(() => quoteAction({ ...base, push: 'true' }));
});

test('retry and recovery payment selection matches original parent semantics', () => {
  assert.equal(quoteAction({ kind: 'retry', price: 11n, contributed: 100n }).due, 11n);
  assert.equal(actionFor({ kind: 'retry', retryParent: ID }), ACTION_CONTINUE);
  assert.equal(actionFor({ kind: 'retry', originalParent: retryParentBytes(ID) }), ACTION_CONTINUE);
  assert.equal(actionFor({ kind: 'retry', originalParent: '0x' }), ACTION_OPEN);
  assert.equal(quoteAction({ kind: 'recoverProof', price: 11n, contributed: 6n }).due, 5n);
  assert.equal(quoteAction({ kind: 'recoverProof', price: 11n, contributed: 12n }).due, 0n);
  assert.equal(quoteAction({ kind: 'recoverProof', price: 11n }).requiresProof, true);
  for (const kind of ['skip', 'save', 'markTimedOut']) {
    assert.equal(quoteAction({ kind }).due, 0n);
    assert.equal(actionFor({ kind }), null);
  }
  assert.throws(() => actionFor({ kind: 'transfer' }));
  assert.throws(() => actionFor({ kind: 'retry', originalParent: '0x01' }));
});

test('large fees remain exact and decimal formatting never rounds', () => {
  assert.equal(formatIMD(0n), '0');
  assert.equal(formatIMD(1n), '0.000000000000000001');
  assert.equal(formatIMD(100000000000000000n), '0.1');
  assert.equal(formatIMD(123450000000000000000n), '123.45');
  const large = (1n << 256n) - 1n;
  assert.equal(quoteAction({ kind: 'add', price: large, push: true }).due, large);
  assert.equal(quoteAction({ kind: 'add', price: large, count: 4n, contributed: large }).due, large / 5n);
  assert.throws(() => formatIMD(-1n));
});

test('initial collecting, pending, timeout, explicit failure and skip boundaries', () => {
  assert.equal(roundState(round(), 100n).phase, 'collecting');
  const pending = round({ pending: true, requestId: '0x' + '11'.repeat(32), orderedAt: 100n });
  assert.equal(roundState(pending, 100n + TIMEOUT_SECONDS - 1n).phase, 'pending');
  const timeout = roundState(pending, 100n + TIMEOUT_SECONDS);
  assert.equal(timeout.phase, 'failed');
  assert.equal(timeout.failedAt, 100n + TIMEOUT_SECONDS);
  assert.equal(timeout.canRetry, true);
  assert.equal(timeout.canSkip, false);
  assert.equal(roundState(pending, 100n + 2n * TIMEOUT_SECONDS).canSkip, true);
  const explicit = round({ failed: true, orderedAt: 50n, failedAt: 150n });
  assert.equal(roundState(explicit, 150n + TIMEOUT_SECONDS - 1n).canSkip, false);
  assert.equal(roundState(explicit, 150n + TIMEOUT_SECONDS).canSkip, true);
  const effective = round({ failed: true, orderedAt: 100n, failedAt: 100n + TIMEOUT_SECONDS });
  assert.equal(roundState(effective, 100n + 2n * TIMEOUT_SECONDS).canSkip, true);
});

test('late success overrides timeout, zero success hash and contradictory flags fail', () => {
  const success = round({ succeeded: true, orderedAt: 100n, resultHash: '0x' + '22'.repeat(32) });
  assert.equal(roundState(success, 100n + 2n * TIMEOUT_SECONDS).phase, 'succeeded');
  for (const bad of [round({ succeeded: true }), round({ failed: true, pending: true }),
    round({ pending: true }), round({ failed: true }), { ...success, pending: true }]) {
    assert.throws(() => roundState(bad, 200000n));
  }
});

test('contributor identity and delayed recovery eligibility use original message authors', () => {
  const messages = [{ round: 6n, slot: 1n, author: ADDRESS, message: 'hi' }];
  assert.equal(hasSubmitted(messages, ADDRESS.toUpperCase().replace('0X', '0x')), true);
  assert.equal(hasSubmitted(messages, OTHER), false);
  assert.equal(hasSubmitted(messages, null), false);
  const base = { proofRecoveryAt: 500n, round: round(), messages, account: ADDRESS, timestamp: 499n };
  assert.equal(recoveryState(base).canRecover, false);
  assert.equal(recoveryState({ ...base, timestamp: 500n }).canRecover, true);
  assert.equal(recoveryState({ ...base, timestamp: 500n, account: OTHER }).canRecover, false);
  assert.equal(recoveryState({ ...base, proofRecoveryAt: 0n }).eligible, false);
  assert.equal(recoveryState({ ...base, round: round({ pending: true, orderedAt: 100n }) }).eligible, false);
});

test('shell state starts read-only with no fabricated round, history, proof or account', () => {
  const a = createShellState(), b = createShellState();
  assert.equal(a.deployment.status, 'read-only');
  assert.equal(a.snapshot, null);
  assert.deepEqual(a.history.entries, []);
  assert.equal(a.proof.bytes, null);
  assert.equal(a.account.address, null);
  assert.equal(a.action.quote, null);
  a.history.entries.push({});
  assert.equal(b.history.entries.length, 0);
});

test('UI events carry bounded intent fields and never authorize wallet calls', () => {
  const target = new EventTarget();
  const seen = [];
  for (const type of Object.values(UI_EVENTS)) target.addEventListener(type, e => seen.push(e));
  emitUiEvent(target, UI_EVENTS.ADD, { message: 'blue', push: true, to: IMD_ADDRESS });
  assert.deepEqual(seen[0].detail, { message: 'blue', push: true });
  assert.equal(seen[0].bubbles, true);
  assert.equal(seen[0].composed, false);
  assert.ok(Object.isFrozen(seen[0].detail));
  emitUiEvent(target, UI_EVENTS.SELECT_VERSION, { round: 6n });
  emitUiEvent(target, UI_EVENTS.CONFIRM, { quoteId: '0x' + '12'.repeat(32) });
  emitUiEvent(target, UI_EVENTS.CONNECT);
  assert.equal(seen.length, 4);
  for (const [type, detail] of [['wallet:send', {}], [UI_EVENTS.ADD, { message: 'a', push: 1 }],
    [UI_EVENTS.RETRY, { parent: null }], [UI_EVENTS.SELECT_VERSION, { round: 0n }],
    [UI_EVENTS.CHAT, { open: 'true' }], [UI_EVENTS.CONFIRM, { quoteId: 'latest' }]]) {
    assert.throws(() => emitUiEvent(target, type, detail));
  }
});
