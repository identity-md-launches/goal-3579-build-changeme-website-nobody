// Changeme read-only chain adapter (SITE-API v1, "Read: dist/chain/index.mjs").
// Importing this module performs no I/O, timer, account request, signing or transaction.
// Every read pins one confirmed canonical block, reads all state at that explicit number tag
// and rechecks the block hash before publishing. RPC is a trusted read transport only.
import {
  BUILD, CHAIN_ID, IMD_ADDRESS, INTAKE_ADDRESS, ZERO_HASH, TIMEOUT_SECONDS,
  assertHex, normalizeAddress, parseQuantity, toQuantity, keccak256, encodeCall, decodeResult, eventTopic,
  decodeLog, decodeParameters, hexToBytes, utf8Bytes, utf8Text, bytesToHex, deepFreeze, uint, parseBlock, validateDeploymentManifest,
  verifyDeployment, validateMessage, roundState, recoveryState, quoteAction, hasSubmitted,
} from '../core/index.mjs';

export const CHAIN_READ_VERSION = 1;
export const DEFAULT_CONFIRMATIONS = 2n;
export const DEFAULT_LOG_PAGE_BLOCKS = 5000n;
const MAX_URI_BYTES = 128;
// Intake action ids as the contract encodes them (IntakeConfig: bytes32 "job.open@job-1", right-padded).
// site-core's ACTION_OPEN/ACTION_CONTINUE constants are 33/34 bytes (finding CHAIN-01), so they are not used.
const action32 = text => { const hex = bytesToHex(utf8Bytes(text)).slice(2); return '0x' + hex.padEnd(64, '0'); };
export const INTAKE_ACTION_OPEN = action32('job.open@job-1');
export const INTAKE_ACTION_CONTINUE = action32('job.continue@job-1');
const ACTION_OPEN = INTAKE_ACTION_OPEN, ACTION_CONTINUE = INTAKE_ACTION_CONTINUE;
const STATUS_RESULT = 0n;
// roundInfo's string is decoded as bytes: a URI clipped at 128 bytes can end inside a UTF-8
// sequence. Such a URI is exposed as null (unavailable) and matched by raw bytes, never guessed.
const ROUND_TYPES = ['uint256', 'uint256', 'bytes32', 'bytes32', 'uint256', 'uint256', 'bool', 'bool', 'bool', 'bytes'];
const textOrNull = hex => { try { return utf8Text(hexToBytes(hex)); } catch { return null; } };
const rawEvent = (log, topic, topicCount, types) => {
  if (!Array.isArray(log.topics) || log.topics.length !== topicCount || log.topics[0] !== topic) fail('invalid-log');
  try { return decodeParameters(types, assertHex(log.data)); } catch { fail('invalid-log'); }
};

export class ChainReadError extends Error {
  constructor(code, message = code) { super(message); this.name = 'ChainReadError'; this.code = code; }
}
const fail = (code, message) => { throw new ChainReadError(code, message); };

/** Bounded UI notice for any reader failure. Never echoes RPC response text. */
export function toNotice(error) {
  const code = error instanceof ChainReadError ? error.code : (error?.name === 'AbortError' ? 'aborted' : 'rpc-invalid');
  const text = {
    'aborted': 'Chain read cancelled.', 'destroyed': 'Chain reader closed.', 'reorg': 'The chain reorganized; reading again.',
    'chain-mismatch': 'The RPC is not Ethereum mainnet.', 'runtime-mismatch': 'The contract code differs from the reviewed build.',
    'not-confirmed': 'The deployment has not reached the confirmation depth yet.', 'stale-block': 'The RPC is behind the last shown block.',
    'invalid-state': 'The contract returned an inconsistent state.', 'invalid-log': 'The RPC returned an invalid log.',
    'logs-incomplete': 'The RPC logs do not explain the contract state.', 'deployment-unverified': 'The deployment is not verified.',
    'invalid-input': 'Invalid read request.',
  }[code] ?? 'The chain read failed.';
  return Object.freeze({ code, message: text });
}

const TOPICS = Object.freeze({
  BuildResult: eventTopic('changeme', 'BuildResult'),
  VersionSaved: eventTopic('changeme', 'VersionSaved'),
  MessageAdded: eventTopic('changeme', 'MessageAdded'),
  CardMinted: eventTopic('changeme', 'CardMinted'),
  Completed: eventTopic('intake', 'Completed'),
});
const word = value => '0x' + uint(value).toString(16).padStart(64, '0');

/** Revalidate a VerifiedDeployment object; returns its frozen manifest and verification block. */
export function assertVerifiedDeployment(deployment) {
  if (!deployment || deployment.status !== 'verified' || deployment.reason !== null || !deployment.manifest || !deployment.verifiedAt) {
    fail('deployment-unverified');
  }
  const m = deployment.manifest;
  let manifest, verifiedAt;
  try {
    if (m.chainId !== CHAIN_ID || typeof m.inceptionBlock !== 'bigint') throw new TypeError('chain');
    manifest = validateDeploymentManifest({ schemaVersion: 1, chainId: 1, address: m.address,
      inceptionBlock: m.inceptionBlock.toString(), inceptionBlockHash: m.inceptionBlockHash,
      runtimeKeccak256: m.runtimeKeccak256, abiKeccak256: m.abiKeccak256, sourceHash: m.sourceHash });
    const v = deployment.verifiedAt;
    verifiedAt = parseBlock({ number: toQuantity(v.number), hash: v.hash, parentHash: v.parentHash, timestamp: toQuantity(v.timestamp) });
    if (verifiedAt.number < manifest.inceptionBlock) throw new TypeError('block');
  } catch { fail('deployment-unverified'); }
  return { manifest, verifiedAt };
}

/**
 * Verify chain 1, the supplied deployment record, exact runtime and service constants (core
 * verifyDeployment), then create the live reader. Anything else stays read-only with reader null.
 */
export async function openReader({ manifest, request, signal, ...options } = {}) {
  const deployment = await verifyDeployment({ manifest, request, signal });
  if (deployment.status !== 'verified') return { deployment, reader: null };
  return { deployment, reader: createReader({ request, deployment, ...options }) };
}

export function createReader({ request, deployment, confirmations = DEFAULT_CONFIRMATIONS, logPageBlocks = DEFAULT_LOG_PAGE_BLOCKS } = {}) {
  if (typeof request !== 'function') fail('invalid-input', 'request must be an EIP-1193 request function');
  const { manifest } = assertVerifiedDeployment(deployment);
  uint(confirmations, 'confirmations'); uint(logPageBlocks, 'logPageBlocks');
  if (logPageBlocks === 0n) fail('invalid-input', 'logPageBlocks must be positive');
  const address = manifest.address, inception = manifest.inceptionBlock;
  const life = new AbortController();
  let codeVerifiedAt = null;

  const rpc = (method, params, signal) => {
    if (life.signal.aborted) return Promise.reject(new ChainReadError('destroyed'));
    if (signal?.aborted) return Promise.reject(new ChainReadError('aborted'));
    const pending = Promise.resolve().then(() => request({ method, params }));
    return new Promise((resolve, reject) => {
      const cleanup = () => { life.signal.removeEventListener('abort', onDestroy); signal?.removeEventListener('abort', onAbort); };
      const onDestroy = () => { cleanup(); reject(new ChainReadError('destroyed')); };
      const onAbort = () => { cleanup(); reject(new ChainReadError('aborted')); };
      life.signal.addEventListener('abort', onDestroy, { once: true });
      signal?.addEventListener('abort', onAbort, { once: true });
      pending.then(v => { cleanup(); resolve(v); }, e => { cleanup(); reject(e); });
    });
  };
  const guard = async (signal, body) => {
    try { return await body(); } catch (error) {
      if (life.signal.aborted) throw new ChainReadError('destroyed');
      if (signal?.aborted) throw new ChainReadError('aborted');
      if (error instanceof ChainReadError) throw error;
      throw new ChainReadError('rpc-invalid', 'Chain read failed');
    }
  };
  const getBlock = async (number, signal) => {
    const block = parseBlock(await rpc('eth_getBlockByNumber', [toQuantity(number), false], signal));
    if (block.number !== number) fail('rpc-invalid', 'Wrong block number');
    return block;
  };
  const checkChain = async signal => {
    if (parseQuantity(await rpc('eth_chainId', [], signal)) !== CHAIN_ID) fail('chain-mismatch');
  };
  /** Pin the newest block with the configured confirmations, never below inception. */
  const pin = async (signal, notBefore = null) => {
    await checkChain(signal);
    const latest = parseBlock(await rpc('eth_getBlockByNumber', ['latest', false], signal));
    if (latest.number < confirmations || latest.number - confirmations < inception) fail('not-confirmed');
    const block = await getBlock(latest.number - confirmations, signal);
    if (notBefore && block.number < notBefore.number) {
      // A lagging node must not roll the page back; a reorged-out block may be replaced.
      const again = await getBlock(notBefore.number, signal).catch(() => null);
      if (again && again.hash === notBefore.hash) fail('stale-block');
    }
    if (codeVerifiedAt === null || codeVerifiedAt !== block.hash) {
      const code = assertHex(await rpc('eth_getCode', [address, toQuantity(block.number)], signal));
      if (code.length !== 2 + BUILD.runtimeBytes * 2 || keccak256(code) !== BUILD.runtimeKeccak256) fail('runtime-mismatch');
      codeVerifiedAt = block.hash;
    }
    return block;
  };
  const recheck = async (block, signal) => {
    await checkChain(signal);
    const again = await getBlock(block.number, signal);
    if (again.hash !== block.hash) fail('reorg');
  };
  const useBlock = block => {
    try {
      const b = parseBlock({ number: toQuantity(block.number), hash: block.hash, parentHash: block.parentHash, timestamp: toQuantity(block.timestamp) });
      if (b.number < inception) throw new TypeError('before inception');
      return b;
    } catch { fail('invalid-input', 'Invalid block'); }
  };
  const call = async (contract, to, signature, args, block, signal) =>
    decodeResult(contract, signature, await rpc('eth_call', [{ to, data: encodeCall(contract, signature, args) }, toQuantity(block.number)], signal));
  const view = (signature, args, block, signal) => call('changeme', address, signature, args, block, signal);

  /** Page eth_getLogs over [from, to]; halves a page the RPC refuses. Sorted, validated, deduplicated. */
  const logs = async ({ target, topics, from, to, signal }) => {
    const out = new Map(), headers = new Map();
    const fetchRange = async (a, b, depth = 0) => {
      let raw;
      try {
        raw = await rpc('eth_getLogs', [{ address: target, fromBlock: toQuantity(a), toBlock: toQuantity(b), topics }], signal);
      } catch (error) {
        if (error instanceof ChainReadError || a === b || depth > 24) throw error;
        const mid = a + (b - a) / 2n;
        await fetchRange(a, mid, depth + 1); await fetchRange(mid + 1n, b, depth + 1);
        return;
      }
      if (!Array.isArray(raw)) fail('invalid-log');
      for (const log of raw) {
        if (!log || log.removed === true) fail('reorg');
        let number, blockHash, txHash, index;
        try {
          number = parseQuantity(log.blockNumber); index = parseQuantity(log.logIndex);
          blockHash = assertHex(log.blockHash, 32); txHash = assertHex(log.transactionHash, 32);
          if (normalizeAddress(log.address) !== target) throw new TypeError('address');
        } catch { fail('invalid-log'); }
        if (number < a || number > b || number < inception) fail('invalid-log');
        const key = `${blockHash}:${txHash}:${index}`;
        if (out.has(key)) continue;
        out.set(key, { log, number, blockHash, txHash, index });
      }
    };
    for (let a = from; a <= to; a += logPageBlocks) {
      const b = a + logPageBlocks - 1n > to ? to : a + logPageBlocks - 1n;
      await fetchRange(a, b);
    }
    const sorted = [...out.values()].sort((x, y) => (x.number === y.number ? (x.index < y.index ? -1 : 1) : (x.number < y.number ? -1 : 1)));
    for (const entry of sorted) {
      if (!headers.has(entry.number)) headers.set(entry.number, await getBlock(entry.number, signal));
      const header = headers.get(entry.number);
      if (header.hash !== entry.blockHash) fail('reorg');
      entry.block = header;
    }
    return sorted;
  };

  const readRound = async (round, block, signal) => {
    const [raw, parent] = await Promise.all([
      rpc('eth_call', [{ to: address, data: encodeCall('changeme', 'roundInfo(uint256)', [round]) }, toQuantity(block.number)], signal),
      view('originalParent(uint256)', [round], block, signal)]);
    const r = decodeParameters(ROUND_TYPES, raw), uriHex = assertHex(r[9]);
    const info = {
      round, count: r[0], contributed: r[1], requestId: assertHex(r[2], 32), resultHash: assertHex(r[3], 32),
      orderedAt: r[4], failedAt: r[5], pending: r[6], failed: r[7], succeeded: r[8], uri: textOrNull(uriHex),
      originalParent: assertHex(parent[0]),
    };
    Object.defineProperty(info, 'uriHex', { value: uriHex, enumerable: false });
    if (info.count > 5n || (uriHex.length - 2) / 2 > MAX_URI_BYTES ||
        (info.originalParent !== '0x' && info.originalParent.length !== 74)) fail('invalid-state');
    try { roundState(info, block.timestamp); } catch { fail('invalid-state'); }
    return info;
  };
  const bindingOf = async (round, block, signal) => {
    const info = await readRound(round, block, signal);
    if (!info.succeeded || info.resultHash === ZERO_HASH || info.requestId === ZERO_HASH) fail('invalid-state');
    const [linked] = await view('requestRound(bytes32)', [info.requestId], block, signal);
    if (linked !== round) fail('invalid-state');
    const binding = { chainId: CHAIN_ID, address, round, requestId: info.requestId, resultHash: info.resultHash, uri: info.uri };
    Object.defineProperty(binding, 'uriHex', { value: info.uriHex, enumerable: false });
    return binding;
  };
  const price = async (action, block, signal) => {
    try { return (await call('intake', INTAKE_ADDRESS, 'priceOf(bytes32,address)', [action, IMD_ADDRESS], block, signal))[0]; }
    catch (error) {
      if (error instanceof ChainReadError || life.signal.aborted || signal?.aborted) throw error;
      // Only an execution revert of priceOf is "unavailable" (zero); transport or decode errors reject.
      if (error?.code === 3 || error?.code === -32015 || /revert/i.test(String(error?.message ?? ''))) return 0n;
      throw error;
    }
  };

  const snapshotAt = async (block, signal) => {
    const [[current], [lastSuccessfulRound], [lastVersionRound], [proofRecoveryAt]] = await Promise.all([
      view('currentRound()', [], block, signal), view('lastSuccessfulRound()', [], block, signal),
      view('lastVersionRound()', [], block, signal), view('proofRecoveryAt()', [], block, signal)]);
    if (current === 0n || lastSuccessfulRound >= current || lastVersionRound > lastSuccessfulRound) fail('invalid-state');
    const [round, failureRaw, open, cont, lastSuccess] = await Promise.all([
      readRound(current, block, signal), view('roundFailure(uint256)', [current], block, signal),
      price(ACTION_OPEN, block, signal), price(ACTION_CONTINUE, block, signal),
      lastSuccessfulRound === 0n ? null : bindingOf(lastSuccessfulRound, block, signal)]);
    if (round.succeeded) fail('invalid-state');
    const failure = { status: failureRaw[0], reason: assertHex(failureRaw[1], 32), answered: failureRaw[2] };
    const slots = [];
    for (let slot = 1n; slot <= round.count; slot++) slots.push(view('messageAt(uint256,uint256)', [current, slot], block, signal));
    const authors = new Set();
    const messages = (await Promise.all(slots)).map(([author, message], i) => {
      const a = normalizeAddress(author);
      if (!validateMessage(message).valid || authors.has(a)) fail('invalid-state');
      authors.add(a);
      return { round: current, slot: BigInt(i + 1), author: a, message, paid: null, tokenId: null };
    });
    if (messages.length) await reconcileMessages(current, messages, block, signal);
    return { chainId: CHAIN_ID, address, block, currentRound: current, lastSuccessfulRound, lastVersionRound, round, failure,
      messages, proofRecoveryAt, prices: { open, continue: cont }, lastSuccess };
  };
  /** Paid amount and token id from MessageAdded/CardMinted; author/message must agree with messageAt. */
  const reconcileMessages = async (round, messages, block, signal) => {
    const [added, minted] = await Promise.all([
      logs({ target: address, topics: [TOPICS.MessageAdded, word(round)], from: inception, to: block.number, signal }),
      logs({ target: address, topics: [TOPICS.CardMinted, null, null, word(round)], from: inception, to: block.number, signal })]);
    for (const { log } of added) {
      const e = decodeLog('changeme', log).args, m = messages[Number(e.slot) - 1];
      if (e.round !== round || !m || normalizeAddress(e.author) !== m.author || e.message !== m.message || m.paid !== null) fail('logs-incomplete');
      m.paid = e.paid;
    }
    for (const { log } of minted) {
      const e = decodeLog('changeme', log).args, m = messages[Number(e.slot) - 1];
      if (e.round !== round || !m || normalizeAddress(e.to) !== m.author || e.message !== m.message || m.tokenId !== null) fail('logs-incomplete');
      m.tokenId = e.tokenId;
    }
  };

  const historyAt = async (block, previous, signal) => {
    let from = inception, entries = new Map();
    if (previous?.block && Array.isArray(previous.entries) && previous.block.number <= block.number &&
        previous.entries.every(e => e.address === address && e.chainId === CHAIN_ID)) {
      const prior = await getBlock(previous.block.number, signal).catch(() => null);
      const canonical = prior && prior.hash === previous.block.hash &&
        (await Promise.all(previous.entries.flatMap(e => [e.resultBlock, e.versionBlock].filter(Boolean))
          .map(async b => (await getBlock(b.number, signal)).hash === b.hash))).every(Boolean);
      if (canonical) { // Incremental refresh; any reorg below the prior head replays from inception.
        from = previous.block.number + 1n;
        for (const e of previous.entries) entries.set(e.round, { ...e });
      }
    }
    const found = from > block.number ? [] :
      await logs({ target: address, topics: [[TOPICS.BuildResult, TOPICS.VersionSaved]], from, to: block.number, signal });
    const saved = [];
    for (const item of found) {
      if (item.log.topics?.[0] === TOPICS.BuildResult) {
        const [resultHash, uriBytes] = rawEvent(item.log, TOPICS.BuildResult, 3, ['bytes32', 'bytes']);
        const round = BigInt(item.log.topics[1]), requestId = assertHex(item.log.topics[2], 32);
        if (entries.has(round)) fail('logs-incomplete');
        const binding = await bindingOf(round, block, signal);
        if (binding.requestId !== requestId || binding.resultHash !== resultHash || binding.uriHex !== assertHex(uriBytes)) fail('logs-incomplete');
        entries.set(round, { ...binding, cid: null, resultBlock: item.block, versionBlock: null });
      } else {
        const parsed = decodeLog('changeme', item.log);
        if (parsed.name !== 'VersionSaved') fail('invalid-log');
        saved.push({ round: parsed.args.round, cid: parsed.args.cid, block: item.block });
      }
    }
    for (const s of saved) {
      const entry = entries.get(s.round);
      const [stored] = await view('versionCid(uint256)', [s.round], block, signal);
      if (!entry || entry.cid !== null || stored !== s.cid || !/^b[a-z2-7]+$/.test(s.cid)) fail('logs-incomplete');
      entry.cid = s.cid; entry.versionBlock = s.block;
    }
    const [[lsr], [lvr]] = await Promise.all([view('lastSuccessfulRound()', [], block, signal), view('lastVersionRound()', [], block, signal)]);
    for (const round of entries.keys()) if (round > lsr) fail('logs-incomplete');
    if (lsr !== 0n && !entries.has(lsr)) fail('logs-incomplete');
    if (lvr !== 0n && entries.get(lvr)?.cid == null) fail('logs-incomplete');
    const list = [...entries.values()].sort((a, b) => (a.round < b.round ? -1 : 1));
    return { block, entries: list };
  };

  const accountAt = async (account, block, signal) => {
    const [[balance], [allowance]] = await Promise.all([
      call('imd', IMD_ADDRESS, 'balanceOf(address)', [account], block, signal),
      call('imd', IMD_ADDRESS, 'allowance(address,address)', [account, address], block, signal)]);
    return { address: account, balance, allowance, block };
  };
  const account = value => { try { return normalizeAddress(value); } catch { fail('invalid-input', 'Invalid account'); } };

  const reader = {
    deployment: manifest,
    async readSnapshot({ signal, notBefore } = {}) {
      return guard(signal, async () => {
        const block = await pin(signal, notBefore);
        const snapshot = await snapshotAt(block, signal);
        await recheck(block, signal);
        return deepFreeze(snapshot);
      });
    },
    async readHistory({ signal, previous, notBefore } = {}) {
      return guard(signal, async () => {
        const block = await pin(signal, notBefore);
        const history = await historyAt(block, previous, signal);
        await recheck(block, signal);
        return deepFreeze(history);
      });
    },
    async readAccount(address, { block, signal } = {}) {
      const who = account(address);
      return guard(signal, async () => {
        const at = block ? useBlock(block) : await pin(signal);
        const funds = await accountAt(who, at, signal);
        await recheck(at, signal);
        return deepFreeze(funds);
      });
    },
    /** Snapshot, history and (optional) account funds at one pinned block: never mixed. */
    async readAll({ signal, previous, account: who = null, notBefore } = {}) {
      const holder = who === null ? null : account(who);
      return guard(signal, async () => {
        const block = await pin(signal, notBefore);
        const [snapshot, history, funds] = await Promise.all([snapshotAt(block, signal), historyAt(block, previous, signal),
          holder === null ? null : accountAt(holder, block, signal)]);
        await recheck(block, signal);
        return deepFreeze({ block, snapshot, history, funds });
      });
    },
    async findCompletion(binding, { signal } = {}) {
      let requestId, prefix;
      try {
        if (binding.chainId !== CHAIN_ID || normalizeAddress(binding.address) !== address) throw new TypeError('binding');
        uint(binding.round); requestId = assertHex(binding.requestId, 32); assertHex(binding.resultHash, 32);
        if (binding.uri !== null) bytesToHex(utf8Bytes(binding.uri));
        if (requestId === ZERO_HASH || binding.resultHash === ZERO_HASH) throw new TypeError('binding');
      } catch { fail('invalid-input', 'Invalid proof binding'); }
      return guard(signal, async () => {
        const block = await pin(signal);
        const accepted = await bindingOf(binding.round, block, signal);
        prefix = accepted.uriHex;
        if (accepted.requestId !== requestId || accepted.resultHash !== binding.resultHash || accepted.uri !== binding.uri) {
          await recheck(block, signal);
          return null;
        }
        const found = await logs({ target: INTAKE_ADDRESS, topics: [TOPICS.Completed, requestId], from: inception, to: block.number, signal });
        let result = null;
        for (const item of found) {
          if (item.log.topics?.[1] !== requestId) continue;
          const [status, resultHash, uriBytes, delivered] = rawEvent(item.log, TOPICS.Completed, 2, ['uint8', 'bytes32', 'bytes', 'bool']);
          if (status !== STATUS_RESULT || delivered !== true || resultHash !== binding.resultHash) continue;
          const full = assertHex(uriBytes), uri = textOrNull(full); // the full URI must be valid text
          const clipped = (full.length - 2) / 2 > MAX_URI_BYTES ? full.slice(0, 2 + MAX_URI_BYTES * 2) : full;
          if (uri === null || clipped !== prefix) continue;
          result = { requestId, status, resultHash, uri, delivered: true, block: item.block };
          break;
        }
        await recheck(block, signal);
        return result && deepFreeze(result);
      });
    },
    /** Card metadata at a pinned block; image must follow the saved CID rule of its round. */
    async readCard(tokenId, { signal } = {}) {
      uint(tokenId, 'tokenId');
      return guard(signal, async () => {
        const block = await pin(signal);
        const [[round, slot, message], [uri]] = await Promise.all([view('cardOf(uint256)', [tokenId], block, signal), view('tokenURI(uint256)', [tokenId], block, signal)]);
        const [cid] = await view('versionCid(uint256)', [round], block, signal);
        const prefix = 'data:application/json;base64,';
        if (!uri.startsWith(prefix)) fail('invalid-state');
        let metadata;
        try { metadata = JSON.parse(utf8Text(Uint8Array.from(atob(uri.slice(prefix.length)), c => c.charCodeAt(0)))); } catch { fail('invalid-state'); }
        const image = metadata?.image;
        const expected = cid === '' ? null : `ipfs://${cid}/cards/${round}.png`;
        if (typeof image !== 'string' || (expected ? image !== expected : !image.startsWith('data:image/svg+xml;base64,'))) fail('invalid-state');
        await recheck(block, signal);
        return deepFreeze({ tokenId, round, slot, message, cid: cid === '' ? null : cid, image, metadata, block });
      });
    },
    destroy() { life.abort(); },
  };
  return Object.freeze(reader);
}

/**
 * Pure derivation from one coherent snapshot (and optional account funds at the same block).
 * Arithmetic and eligibility hints only; the wallet still re-reads and simulates before writing.
 */
export function deriveRound(snapshot, { account = null } = {}) {
  const t = snapshot.block.timestamp, r = snapshot.round;
  const state = roundState(r, t);
  const who = account === null ? null : normalizeAddress(account);
  const submitted = who !== null && hasSubmitted(snapshot.messages, who);
  const recovery = recoveryState({ proofRecoveryAt: snapshot.proofRecoveryAt, round: r, messages: snapshot.messages, account: who, timestamp: t });
  const lsr = snapshot.lastSuccessfulRound;
  const base = { lastSuccessfulRound: lsr, contributed: r.contributed, count: r.count, originalParent: r.originalParent };
  // Retry with the stored parent; a typed job id override is the wallet's (it always continues).
  const actionOf = kind => kind === 'add' ? (lsr > 0n ? ACTION_CONTINUE : ACTION_OPEN) : kind === 'recoverProof' ? ACTION_CONTINUE :
    (r.originalParent !== '0x' ? ACTION_CONTINUE : ACTION_OPEN);
  const quote = (kind, extra = {}) => {
    const action = actionOf(kind);
    try {
      const q = quoteAction({ ...base, kind, price: action === ACTION_OPEN ? snapshot.prices.open : snapshot.prices.continue, ...extra });
      return { ...q, action }; // the contract's bytes32 id, not core's mis-sized constant (CHAIN-01)
    } catch { return null; }
  };
  const collecting = state.phase === 'collecting' && r.count < 5n;
  // roundInfo already reports a silent timeout as failed at orderedAt + TIMEOUT; recognise it.
  const timedOut = state.timedOut || (r.failed && !snapshot.failure.answered && r.orderedAt !== 0n && r.failedAt === r.orderedAt + TIMEOUT_SECONDS);
  return deepFreeze({
    round: snapshot.currentRound, phase: state.phase, timedOut,
    requestedAt: r.orderedAt === 0n ? null : r.orderedAt, timeoutAt: state.timeoutAt, failedAt: state.failedAt,
    skipAt: state.skipAt, canRetry: state.canRetry, canSkip: state.canSkip,
    canAdd: collecting && !submitted, submitted, recovery,
    proofNeeded: lsr > 0n, lastSuccess: snapshot.lastSuccess,
    quotes: {
      add: collecting ? quote('add', { push: false }) : null,
      push: collecting ? quote('add', { push: true }) : null,
      retry: state.canRetry ? quote('retry') : null,
      recoverProof: recovery.eligible ? quote('recoverProof') : null,
    },
    timeoutSeconds: TIMEOUT_SECONDS,
  });
}

/**
 * Generation-guarded refresher. Each refresh pins one block for snapshot, history and account;
 * an older response, or one for a replaced account, is discarded and never mixed in.
 * No timer: callers trigger refresh on new blocks, receipts and wallet events.
 */
export function createSync({ reader, onUpdate = () => {}, onError = () => {} } = {}) {
  let generation = 0, controller = null, account = null, current = null, destroyed = false;
  const sync = {
    get state() { return current; },
    get account() { return account; },
    async refresh() {
      if (destroyed) return null;
      const gen = ++generation;
      controller?.abort();
      const own = controller = new AbortController();
      const forAccount = account;
      try {
        const result = await reader.readAll({ signal: own.signal, previous: current?.history, account: forAccount, notBefore: current?.block });
        if (gen !== generation || destroyed || forAccount !== account) return null;
        current = Object.freeze({ ...result, account: forAccount, stale: false });
        onUpdate(current);
        return current;
      } catch (error) {
        if (gen !== generation || destroyed) return null;
        if (current) current = Object.freeze({ ...current, stale: true });
        onError(toNotice(error), current);
        return null;
      }
    },
    setAccount(address) {
      const next = address == null ? null : normalizeAddress(address);
      if (next === account) return Promise.resolve(current);
      account = next;
      if (current) current = Object.freeze({ ...current, funds: null, account: next, stale: true });
      return sync.refresh();
    },
    destroy() { destroyed = true; controller?.abort(); },
  };
  return sync;
}
