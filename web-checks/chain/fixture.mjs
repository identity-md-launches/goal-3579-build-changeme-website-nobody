// Test support only: a deterministic in-memory mainnet RPC that mirrors the Changeme views
// (src/Changeme.sol roundInfo/roundFailure/proofRecoveryAt timeout rules) at explicit block tags.
// Synthetic addresses, hashes and prices live here, never in dist.
import { BUILD, IMD_ADDRESS, INTAKE_ADDRESS, ZERO_HASH, TIMEOUT_SECONDS,
  createInterface, keccak256, utf8Bytes, bytesToHex, encodeParameters, eventTopic, toQuantity, parseQuantity, normalizeAddress } from '../../dist/core/index.mjs';
import { INTAKE_ACTION_OPEN as ACTION_OPEN, INTAKE_ACTION_CONTINUE as ACTION_CONTINUE } from '../../dist/chain/index.mjs';
import { compileReviewed } from '../core/compile.mjs';

export const ADDRESS = '0x' + '31'.repeat(20);
export const INCEPTION = 42n;
export const ALICE = '0x' + 'a1'.repeat(20), BOB = '0x' + 'b2'.repeat(20), CAROL = '0x' + 'c3'.repeat(20),
  DAVE = '0x' + 'd4'.repeat(20), ERIN = '0x' + 'e5'.repeat(20);
export const OPEN_PRICE = 1000000000000000001n, CONTINUE_PRICE = 2000000000000000003n;
const changeme = createInterface('changeme'), intake = createInterface('intake'), imd = createInterface('imd');
const blank = () => ({ messages: [], authors: [], contributed: 0n, requestId: ZERO_HASH, resultHash: ZERO_HASH, orderedAt: 0n,
  failedAt: 0n, pending: false, failed: false, succeeded: false, uri: '0x', answered: false, failStatus: 0n, failReason: ZERO_HASH,
  proofRecoveryAt: 0n, originalParent: '0x' });
// Raw byte clip like Changeme._cut: may end inside a UTF-8 sequence.
const cut = uri => bytesToHex(utf8Bytes(uri).slice(0, 128));
export const hashOf = text => keccak256(utf8Bytes(text));
export const verified = (verifiedAt) => ({ status: 'verified', reason: null, verifiedAt, manifest: {
  schemaVersion: 1, chainId: 1n, address: ADDRESS, inceptionBlock: INCEPTION, inceptionBlockHash: null,
  runtimeKeccak256: BUILD.runtimeKeccak256, abiKeccak256: BUILD.abiKeccak256, sourceHash: BUILD.sourceHash } });

export class FakeChain {
  constructor({ runtime = '0x' + compileReviewed().evm.deployedBytecode.object, prices = { open: OPEN_PRICE, cont: CONTINUE_PRICE } } = {}) {
    this.runtime = runtime; this.fork = 0; this.blocks = []; this.calls = []; this.hooks = []; this.nonce = 0;
    for (let n = 0n; n < INCEPTION; n++) this.push({ state: null, logs: [], timestamp: 1_700_000_000n + n * 12n });
    this.push({ state: { current: 1n, lsr: 0n, lastVersionRound: 0n, rounds: {}, cids: {}, requestRound: {}, cards: {}, minted: 0n,
      prices, balances: {}, allowances: {} }, logs: [], timestamp: 1_700_000_000n + INCEPTION * 12n });
  }
  push({ state, logs, timestamp }) {
    const number = BigInt(this.blocks.length);
    const hash = hashOf(`fork${this.fork}:${number}`);
    const parentHash = number === 0n ? hashOf('genesis-parent') : this.blocks[Number(number) - 1].hash;
    this.blocks.push({ number, hash, parentHash, timestamp, state, logs });
  }
  get head() { return this.blocks.at(-1); }
  get inception() { return this.blocks[Number(INCEPTION)]; }
  deployment() { const d = verified(this.header(this.head)); d.manifest.inceptionBlockHash = this.inception.hash; return d; }
  header(b) { return { number: b.number, hash: b.hash, parentHash: b.parentHash, timestamp: b.timestamp }; }
  /** Mine one block; `fn(tx)` mutates a copy of the state through contract-like operations. */
  mine(fn = () => {}, { advance = 12n } = {}) {
    const state = structuredClone(this.head.state), logs = [], timestamp = this.head.timestamp + advance;
    const number = BigInt(this.blocks.length);
    const emit = (target, iface, name, values) => {
      const { data, topics } = name === 'BuildResult' ? { data: encodeParameters(['bytes32', 'bytes'], [values[2], values[3]]),
        topics: [eventTopic('changeme', 'BuildResult'), '0x' + values[0].toString(16).padStart(64, '0'), values[1]] }
        : iface.encodeEventLog(iface.getEvent(name), values);
      logs.push({ address: target, data, topics, logIndex: toQuantity(BigInt(logs.length)), removed: false,
        transactionHash: hashOf(`tx${this.fork}:${number}:${logs.length}`) });
    };
    fn(new Tx(this, state, timestamp, emit));
    this.push({ state, logs, timestamp });
    return this.head;
  }
  advance(seconds) { return this.mine(() => {}, { advance: seconds }); }
  /** Drop blocks after `number` and continue on a new fork with different hashes. */
  reorg(number) { this.blocks.length = Number(number) + 1; this.fork++; }
  block(tag) {
    if (tag === 'latest') return this.head;
    const b = this.blocks[Number(parseQuantity(tag))];
    if (!b) throw new Error('unknown block');
    return b;
  }
  request = async ({ method, params }) => {
    this.calls.push({ method, params });
    for (const hook of this.hooks) { const out = await hook({ method, params, chain: this }); if (out !== undefined) return out; }
    switch (method) {
      case 'eth_chainId': return '0x1';
      case 'eth_getBlockByNumber': {
        const b = this.block(params[0]);
        return { number: toQuantity(b.number), hash: b.hash, parentHash: b.parentHash, timestamp: toQuantity(b.timestamp) };
      }
      case 'eth_getCode': {
        const b = this.block(params[1]);
        return normalizeAddress(params[0]) === ADDRESS && b.state ? this.runtime : '0x';
      }
      case 'eth_call': return this.call(params[0], this.block(params[1]));
      case 'eth_getLogs': return this.logs(params[0]);
      default: throw new Error('Forbidden mock RPC method: ' + method);
    }
  };
  logs({ address, fromBlock, toBlock, topics = [] }) {
    const from = parseQuantity(fromBlock), to = parseQuantity(toBlock), out = [];
    if (to >= BigInt(this.blocks.length)) throw new Error('range beyond head');
    for (let n = from; n <= to; n++) {
      const b = this.blocks[Number(n)];
      for (const log of b.logs) {
        if (normalizeAddress(log.address) !== normalizeAddress(address)) continue;
        const ok = topics.every((t, i) => t === null || (Array.isArray(t) ? t.includes(log.topics[i]) : log.topics[i] === t));
        if (ok) out.push({ ...log, blockNumber: toQuantity(n), blockHash: b.hash });
      }
    }
    return out;
  }
  call({ to, data }, block) {
    const s = block.state, t = block.timestamp, target = normalizeAddress(to);
    if (target === INTAKE_ADDRESS) {
      const tx = intake.parseTransaction({ data });
      const [action] = tx.args;
      const price = action === ACTION_OPEN ? s.prices.open : action === ACTION_CONTINUE ? s.prices.cont : 0n;
      if (price === null) throw Object.assign(new Error('execution reverted'), { code: 3 });
      return intake.encodeFunctionResult(tx.fragment, [price]);
    }
    if (target === IMD_ADDRESS) {
      const tx = imd.parseTransaction({ data });
      const key = tx.args.map(a => a.toLowerCase()).join(':');
      const value = tx.name === 'balanceOf' ? (s.balances[key] ?? 0n) : (s.allowances[key] ?? 0n);
      return imd.encodeFunctionResult(tx.fragment, [value]);
    }
    if (target !== ADDRESS || !s) return '0x';
    const tx = changeme.parseTransaction({ data });
    const r = n => s.rounds[n] ?? blank();
    const timedOut = x => x.pending && t >= x.orderedAt + TIMEOUT_SECONDS;
    const ret = values => changeme.encodeFunctionResult(tx.fragment, values);
    const revert = () => { throw Object.assign(new Error('execution reverted'), { code: 3 }); };
    switch (tx.name) {
      case 'currentRound': return ret([s.current]);
      case 'lastSuccessfulRound': return ret([s.lsr]);
      case 'lastVersionRound': return ret([s.lastVersionRound]);
      case 'proofRecoveryAt': { const x = r(s.current); return ret([x.requestId === ZERO_HASH ? x.proofRecoveryAt : 0n]); }
      case 'originalParent': return ret([r(tx.args[0]).originalParent]);
      case 'requestRound': return ret([s.requestRound[tx.args[0]] ?? 0n]);
      case 'versionCid': return ret([s.cids[tx.args[0]] ?? '']);
      case 'roundInfo': {
        const x = r(tx.args[0]), out = timedOut(x);
        return encodeParameters(['uint256', 'uint256', 'bytes32', 'bytes32', 'uint256', 'uint256', 'bool', 'bool', 'bool', 'bytes'],
          [BigInt(x.messages.length), x.contributed, x.requestId, x.resultHash, x.orderedAt,
            out ? x.orderedAt + TIMEOUT_SECONDS : x.failedAt, x.pending && !out, x.failed || out, x.succeeded, x.uri]);
      }
      case 'roundFailure': {
        const x = r(tx.args[0]);
        return ret(timedOut(x) ? [2n, ZERO_HASH, false] : [x.failStatus, x.failReason, x.answered]);
      }
      case 'messageAt': {
        const x = r(tx.args[0]), slot = tx.args[1];
        if (slot === 0n || slot > BigInt(x.messages.length)) revert();
        return ret([x.authors[Number(slot) - 1], x.messages[Number(slot) - 1]]);
      }
      case 'cardOf': { const c = s.cards[tx.args[0]] ?? revert(); return ret([c.round, c.slot, c.message]); }
      case 'tokenURI': {
        const id = tx.args[0], c = s.cards[id] ?? revert(), cid = s.cids[c.round];
        const image = cid ? `ipfs://${cid}/cards/${c.round}.png` : 'data:image/svg+xml;base64,' + btoa(`<svg>${c.message}</svg>`);
        const json = `{"name":"changeme #${id}","description":"A message for version ${c.round} of changeme, the page by strangers.","image":"${image}","attributes":[{"trait_type":"round","value":${c.round}},{"trait_type":"slot","value":${c.slot}},{"trait_type":"message","value":"${c.message}"}]}`;
        return ret(['data:application/json;base64,' + btoa(json)]);
      }
      default: throw new Error('unexpected view ' + tx.name);
    }
  }
}

class Tx {
  constructor(chain, state, timestamp, emit) { Object.assign(this, { chain, s: state, t: timestamp, emit }); }
  round(n = this.s.current) { return (this.s.rounds[n] ??= blank()); }
  add(author, message, push = false) {
    const s = this.s, n = s.current, r = this.round(n), slot = BigInt(r.messages.length + 1);
    if (r.pending || r.failed || slot > 5n || r.authors.includes(author)) throw new Error('add reverts');
    const price = s.lsr ? s.prices.cont : s.prices.open, due = price / 5n + (price % 5n ? 1n : 0n);
    r.contributed += due; r.messages.push(message); r.authors.push(author);
    const tokenId = ++s.minted;
    s.cards[tokenId] = { round: n, slot, message };
    this.emit(ADDRESS, changeme, 'CardMinted', [tokenId, author, n, slot, message]);
    this.emit(ADDRESS, changeme, 'MessageAdded', [n, slot, author, message, due]);
    if (slot === 5n || push) this.order(n, s.lsr ? '0x' + '61'.repeat(36) : '0x');
    else if (s.lsr) r.proofRecoveryAt = this.t + TIMEOUT_SECONDS;
    return tokenId;
  }
  order(n, parent = '0x', retry = false) {
    const r = this.round(n), id = hashOf(`request:${n}:${this.chain.nonce++}`);
    const price = this.s.lsr ? this.s.prices.cont : this.s.prices.open;
    Object.assign(r, { requestId: id, orderedAt: this.t, pending: true, failed: false, answered: false });
    if (retry) Object.assign(r, { failedAt: 0n, failStatus: 0n, failReason: ZERO_HASH, uri: '0x' });
    else if (parent !== '0x') r.originalParent = parent;
    this.s.requestRound[id] = n;
    this.emit(ADDRESS, changeme, 'BuildOrdered', [n, id, price, parent]);
    return id;
  }
  fail(r, status, reason) {
    if (!r.failed) r.failedAt = r.pending && this.t >= r.orderedAt + TIMEOUT_SECONDS ? r.orderedAt + TIMEOUT_SECONDS : this.t;
    Object.assign(r, { pending: false, failed: true, failStatus: status, failReason: reason });
  }
  result(n, resultHash, uri) {
    const r = this.round(n);
    if (r.answered) return;
    r.answered = true; r.resultHash = resultHash; r.uri = cut(uri);
    if (resultHash === ZERO_HASH) { this.fail(r, 2n, ZERO_HASH); this.emit(ADDRESS, changeme, 'BuildFailed', [n, r.requestId, 2n, ZERO_HASH, r.failedAt]); return; }
    Object.assign(r, { pending: false, failed: false, succeeded: true, failedAt: 0n, failStatus: 0n });
    this.s.lsr = n; this.s.current = n + 1n;
    this.emit(ADDRESS, changeme, 'BuildResult', [n, r.requestId, resultHash, r.uri]);
  }
  completed(requestId, resultHash, uri, { status = 0n, delivered = true } = {}) {
    this.emit(INTAKE_ADDRESS, intake, 'Completed', [requestId, status, resultHash, uri, delivered]);
  }
  failure(n, status, reason) {
    const r = this.round(n);
    if (r.answered) return;
    r.answered = true; this.fail(r, status, reason);
    this.emit(ADDRESS, changeme, 'BuildFailed', [n, r.requestId, status, reason, r.failedAt]);
  }
  timeout(r) { if (r.pending && this.t >= r.orderedAt + TIMEOUT_SECONDS) { this.fail(r, 2n, ZERO_HASH); return true; } return false; }
  skip() {
    const n = this.s.current, r = this.round(n); this.timeout(r);
    if (!r.failed || this.t < r.failedAt + TIMEOUT_SECONDS) throw new Error('skip reverts');
    r.failed = false; r.requestId = ZERO_HASH; this.s.current = n + 1n;
    this.emit(ADDRESS, changeme, 'BuildSkipped', [n]);
  }
  retry(parent = '0x') {
    const n = this.s.current, r = this.round(n); this.timeout(r);
    if (!r.failed) throw new Error('retry reverts');
    return this.order(n, parent === '0x' ? r.originalParent : parent, true);
  }
  save(cid) {
    const n = this.s.lsr;
    if (n && n > this.s.lastVersionRound) {
      this.s.cids[n] = cid; this.s.lastVersionRound = n;
      this.emit(ADDRESS, changeme, 'VersionSaved', [n, cid]);
    }
    this.emit(ADDRESS, changeme, 'Saved', [n, this.s.cids[n] === cid]);
  }
  fund(account, balance, allowance) {
    this.s.balances[account.toLowerCase()] = balance;
    this.s.allowances[`${account.toLowerCase()}:${ADDRESS}`] = allowance;
  }
}
