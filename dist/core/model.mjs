import { ACTION_OPEN, ACTION_CONTINUE, IMD_DECIMALS, TIMEOUT_SECONDS, ZERO_HASH } from './constants.mjs';
import { utf8Bytes, bytesToHex, normalizeAddress, assertHex } from './ethereum.mjs';
import { uint } from './values.mjs';

export function validateMessage(text) {
  if (typeof text !== 'string') return { valid: false, bytes: 0, reason: 'type' };
  // The byte whitelist also rejects non-ASCII, line breaks and unpaired surrogates.
  const bytes = new TextEncoder().encode(text).length;
  if (bytes < 1 || bytes > 80) return { valid: false, bytes, reason: 'length' };
  if (/[^a-z0-9 .,!?-]/.test(text)) return { valid: false, bytes, reason: 'characters' };
  return { valid: true, bytes, reason: null };
}
export function retryParentBytes(text = '') {
  if (typeof text !== 'string') throw new TypeError('Expected retry job id text');
  if (text === '') return '0x';
  if (text.length !== 36 || !/^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$/.test(text)) {
    throw new TypeError('Retry job id must be exactly 36 ASCII UUID-shaped bytes');
  }
  return bytesToHex(utf8Bytes(text));
}
export function formatIMD(amount) {
  uint(amount, 'IMD amount');
  const scale = 10n ** BigInt(IMD_DECIMALS);
  const fraction = (amount % scale).toString().padStart(IMD_DECIMALS, '0').replace(/0+$/, '');
  return (amount / scale).toString() + (fraction ? '.' + fraction : '');
}
export function hasSubmitted(messages, address) {
  if (address === null) return false;
  const account = normalizeAddress(address);
  return messages.some(m => normalizeAddress(m.author) === account);
}

// A quote is arithmetic only. It never grants eligibility, proof validity or write permission.
export function actionFor({ kind, lastSuccessfulRound = 0n, originalParent = '0x', retryParent = '' }) {
  uint(lastSuccessfulRound, 'lastSuccessfulRound');
  if (kind === 'add') return lastSuccessfulRound > 0n ? ACTION_CONTINUE : ACTION_OPEN;
  if (kind === 'recoverProof') return ACTION_CONTINUE;
  if (kind === 'retry') {
    const override = retryParentBytes(retryParent);
    const original = assertHex(originalParent);
    if (original !== '0x' && original.length !== 74) throw new TypeError('Invalid original parent length');
    return (override !== '0x' || original !== '0x') ? ACTION_CONTINUE : ACTION_OPEN;
  }
  if (['skip', 'save', 'markTimedOut'].includes(kind)) return null;
  throw new TypeError('Unknown action');
}
export function quoteAction({ kind, price = 0n, contributed = 0n, count = 0n, push = false,
  lastSuccessfulRound = 0n, originalParent = '0x', retryParent = '' }) {
  uint(price, 'price'); uint(contributed, 'contributed'); uint(count, 'count');
  if (typeof push !== 'boolean') throw new TypeError('push must be boolean');
  const action = actionFor({ kind, lastSuccessfulRound, originalParent, retryParent });
  if (action !== null && price === 0n) throw new RangeError('Price unavailable');
  const shortfall = total => price > total ? price - total : 0n;
  let due = 0n, messageDue = 0n, ordersBuild = false, requiresProof = false;
  if (kind === 'add') {
    if (count > 4n) throw new RangeError('Round full');
    messageDue = price / 5n + (price % 5n === 0n ? 0n : 1n);
    ordersBuild = count === 4n || push;
    due = messageDue + (ordersBuild ? shortfall(contributed + messageDue) : 0n);
    requiresProof = ordersBuild && lastSuccessfulRound > 0n;
  } else if (kind === 'retry') {
    due = price; ordersBuild = true;
  } else if (kind === 'recoverProof') {
    due = shortfall(contributed); ordersBuild = true; requiresProof = true;
  }
  return Object.freeze({ kind, action, price: action === null ? 0n : price, messageDue, due, ordersBuild, requiresProof });
}

// roundInfo already computes timeouts at the pinned block; this also works on stored flags.
export function roundState(round, timestamp) {
  uint(timestamp, 'block timestamp');
  const orderedAt = uint(round.orderedAt, 'orderedAt');
  const failedAt = uint(round.failedAt, 'failedAt');
  for (const key of ['pending', 'failed', 'succeeded']) {
    if (typeof round[key] !== 'boolean') throw new TypeError(`Invalid ${key} flag`);
  }
  if (round.succeeded) {
    if (round.pending || round.failed || assertHex(round.resultHash, 32) === ZERO_HASH) throw new TypeError('Inconsistent success');
    return { phase: 'succeeded', timedOut: false, timeoutAt: null, failedAt: null, skipAt: null, canRetry: false, canSkip: false };
  }
  if (round.pending && round.failed) throw new TypeError('Inconsistent round flags');
  const timeoutAt = orderedAt === 0n ? null : orderedAt + TIMEOUT_SECONDS;
  const timedOut = round.pending && timeoutAt !== null && timestamp >= timeoutAt;
  if (round.failed || timedOut) {
    const effectiveFailedAt = timedOut ? timeoutAt : failedAt;
    if (effectiveFailedAt === 0n) throw new TypeError('Missing failure timestamp');
    const skipAt = effectiveFailedAt + TIMEOUT_SECONDS;
    return { phase: 'failed', timedOut, timeoutAt, failedAt: effectiveFailedAt, skipAt, canRetry: true, canSkip: timestamp >= skipAt };
  }
  if (round.pending && orderedAt === 0n) throw new TypeError('Missing order timestamp');
  return { phase: round.pending ? 'pending' : 'collecting', timedOut: false, timeoutAt, failedAt: null, skipAt: null, canRetry: false, canSkip: false };
}
export function recoveryState({ proofRecoveryAt, round, messages, account, timestamp }) {
  const at = uint(proofRecoveryAt, 'proofRecoveryAt');
  const state = roundState(round, timestamp);
  const eligible = state.phase === 'collecting' && at !== 0n && hasSubmitted(messages, account);
  return { availableAt: at === 0n ? null : at, eligible, canRecover: eligible && timestamp >= at };
}

export function createShellState(reason = 'deployment-missing') {
  return {
    apiVersion: 1,
    deployment: { status: 'read-only', reason, manifest: null, verifiedAt: null },
    snapshot: null,
    history: { block: null, entries: [] },
    account: { status: 'disconnected', address: null, chainId: null, balance: null, allowance: null, block: null, error: null },
    proof: { status: 'idle', binding: null, bytes: null, hex: null, jobId: null, sourceUrl: null, error: null },
    action: { status: 'idle', kind: null, quote: null, approvalHash: null, transactionHash: null, error: null },
    view: { chatOpen: false, selectedRound: null, message: '', retryParent: '', notice: null },
  };
}
