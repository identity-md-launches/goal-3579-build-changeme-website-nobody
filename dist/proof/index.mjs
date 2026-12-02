import { CHAIN_ID, IMD_ADDRESS, INTAKE_ADDRESS, MAX_PROOF_BYTES, ZERO_HASH } from '../core/constants.mjs';
import { assertHex, bytesToHex, keccak256, normalizeAddress } from '../core/ethereum.mjs';
import { readBoundedBytes } from '../core/http.mjs';

const UUID = /^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$/;
const CID = '(?:b[a-z2-7]{20,}|Qm[1-9A-HJ-NP-Za-km-z]{44})';
const IPFS_URI = new RegExp(`^ipfs://(${CID})/result\\.json$`);
const GATEWAY_URI = new RegExp(`^https://imd-ipfs\\.xyz/ipfs/(${CID})/result\\.json$`);

function canonicalPath(uri) {
  if (typeof uri !== 'string') throw new TypeError('Missing canonical result URI');
  const m = IPFS_URI.exec(uri) || GATEWAY_URI.exec(uri);
  if (!m) throw new TypeError('Result URI is not a canonical IPFS publication path');
  const cid = m[1];
  return { cid, url: `https://imd-ipfs.xyz/ipfs/${cid}/result.json` };
}

function bindingKey(binding) {
  if (!binding || binding.chainId !== CHAIN_ID) throw new TypeError('Invalid accepted proof binding');
  const address = normalizeAddress(binding.address);
  if (address === '0x' + '00'.repeat(20) || address === IMD_ADDRESS || address === INTAKE_ADDRESS) {
    throw new TypeError('Invalid accepted Changeme address');
  }
  const round = binding.round;
  if (typeof round !== 'bigint' || round <= 0n) throw new TypeError('Invalid accepted round');
  const requestId = assertHex(binding.requestId, 32);
  const resultHash = assertHex(binding.resultHash, 32);
  if (typeof binding.uri !== 'string') throw new TypeError('Missing accepted result URI');
  if (requestId === ZERO_HASH || resultHash === ZERO_HASH) throw new TypeError('Proof requires a nonzero accepted request and result hash');
  return { chainId: CHAIN_ID, address, round, requestId, resultHash, uri: binding.uri };
}

function matchingCompletion(completion, binding) {
  if (!completion || assertHex(completion.requestId, 32) !== binding.requestId ||
      assertHex(completion.resultHash, 32) !== binding.resultHash ||
      BigInt(completion.status) !== 0n || completion.delivered !== true ||
      typeof completion.uri !== 'string') throw new TypeError('No matching successful delivered Intake completion');
  // The callback URI is clipped by Changeme to 128 bytes. Only accept a full URI
  // whose leading bytes are exactly that accepted callback value.
  const clipped = new TextEncoder().encode(binding.uri).length === 128;
  if (clipped && !completion.uri.startsWith(binding.uri)) {
    throw new TypeError('Intake completion does not match the accepted clipped URI');
  }
  if (!clipped && completion.uri !== binding.uri) {
    throw new TypeError('Intake completion URI does not match accepted state');
  }
  return canonicalPath(completion.uri);
}

// A small strict JSON parser lets us inspect every decoded jobId member, including
// escaped and duplicate keys, without ever serializing the proof bytes again.
function extractJobId(bytes) {
  const text = new TextDecoder('utf-8', { fatal: true, ignoreBOM: true }).decode(bytes);
  let i = 0;
  const ws = () => { while (text[i] === ' ' || text[i] === '\t' || text[i] === '\n' || text[i] === '\r') i++; };
  const fail = () => { throw new SyntaxError('Malformed result JSON'); };
  function string() {
    const start = i;
    if (text[i++] !== '"') fail();
    while (i < text.length) {
      const c = text.charCodeAt(i++);
      if (c === 34) {
        try { return JSON.parse(text.slice(start, i)); } catch { fail(); }
      }
      if (c < 32) fail();
      if (c === 92) {
        if (i >= text.length) fail();
        const esc = text[i++];
        if ('"\\/bfnrt'.includes(esc)) continue;
        if (esc !== 'u' || !/^[0-9a-fA-F]{4}$/.test(text.slice(i, i + 4))) fail();
        i += 4;
      }
    }
    fail();
  }
  let found;
  function value(depth) {
    if (depth > 64) fail();
    ws();
    const c = text[i];
    if (c === '"') { string(); return; }
    if (c === '{') {
      i++; ws();
      if (text[i] === '}') { i++; return; }
      for (;;) {
        ws(); const key = string(); ws(); if (text[i++] !== ':') fail();
        ws();
        if (key === 'jobId') {
          if (text[i] !== '"') fail();
          const id = string();
          if (!UUID.test(id) || (found !== undefined && found !== id)) throw new TypeError('Missing, invalid or conflicting jobId');
          found = id;
        } else value(depth + 1);
        ws();
        if (text[i] === '}') { i++; return; }
        if (text[i++] !== ',') fail();
      }
    }
    if (c === '[') {
      i++; ws(); if (text[i] === ']') { i++; return; }
      for (;;) { value(depth + 1); ws(); if (text[i] === ']') { i++; return; } if (text[i++] !== ',') fail(); }
    }
    for (const literal of ['true', 'false', 'null']) if (text.startsWith(literal, i)) { i += literal.length; return; }
    const number = /^-?(?:0|[1-9][0-9]*)(?:\.[0-9]+)?(?:[eE][+-]?[0-9]+)?/.exec(text.slice(i));
    if (number) { i += number[0].length; return; }
    fail();
  }
  ws(); value(0); ws(); if (i !== text.length) fail();
  if (!found) throw new TypeError('Result JSON has no valid jobId');
  return found;
}

const notice = (code, message) => Object.freeze({ code, message: String(message).slice(0, 240) });
function proofFailure(binding, code, error) {
  return { status: 'unavailable', binding, bytes: null, hex: null, jobId: null, sourceUrl: null,
    error: notice(code, error?.message || 'Result proof is unavailable') };
}

export function createProofClient({ fetch: fetchImpl = globalThis.fetch, reader } = {}) {
  if (typeof fetchImpl !== 'function') throw new TypeError('A fetch implementation is required');
  if (!reader || typeof reader.findCompletion !== 'function') throw new TypeError('A completion reader is required');
  let generation = 0;
  let destroyed = false;
  return {
    async load(input, { signal } = {}) {
      const requestGeneration = generation;
      let binding;
      try {
        if (destroyed) throw new Error('Proof client is destroyed');
        binding = bindingKey(input);
        let path;
        try { path = canonicalPath(binding.uri); }
        catch {
          const completion = await reader.findCompletion(binding, { signal });
          if (requestGeneration !== generation || destroyed) throw new Error('Proof request was cleared');
          path = matchingCompletion(completion, binding);
        }
        const response = await fetchImpl(path.url, {
          method: 'GET', mode: 'cors', credentials: 'omit', redirect: 'error', cache: 'no-store', signal,
          headers: { Accept: 'application/json' },
        });
        if (!response || response.status < 200 || response.status >= 300 || response.type === 'opaque' || response.redirected) {
          throw new Error('Canonical publication fetch failed or redirected');
        }
        if (typeof response.url !== 'string' || response.url.length === 0) throw new Error('Publication response URL is missing');
        const final = new URL(response.url);
        if (final.origin !== 'https://imd-ipfs.xyz' || final.pathname !== `/ipfs/${path.cid}/result.json` || final.search || final.hash) {
          throw new Error('Publication response URL is not canonical');
        }
        const bytes = await readBoundedBytes(response, MAX_PROOF_BYTES, signal);
        if (requestGeneration !== generation || destroyed) throw new Error('Proof request was cleared');
        if (keccak256(bytes) !== binding.resultHash) throw new Error('Publication bytes do not match accepted resultHash');
        const jobId = extractJobId(bytes);
        const copy = bytes.slice();
        return { status: 'verified', binding, bytes: copy, hex: bytesToHex(copy),
          jobId, sourceUrl: path.url, error: null };
      } catch (error) {
        if (signal?.aborted) return proofFailure(binding || null, 'proof-aborted', error);
        return proofFailure(binding || null, 'proof-unavailable', error);
      }
    },
    clear() { generation++; },
    destroy() { destroyed = true; generation++; },
  };
}
