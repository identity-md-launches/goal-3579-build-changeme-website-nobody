import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { resolve } from 'node:path';
import { createProofClient } from '../../dist/proof/index.mjs';
import { bytesToHex, keccak256, utf8Bytes } from '../../dist/core/ethereum.mjs';
import { MAX_PROOF_BYTES, ZERO_HASH } from '../../dist/core/constants.mjs';

const fixture = await readFile(resolve('audit/e4/website-evidence/fixtures/83037b2a-result.json'));
const requestId = '0xffe6e2fcb42d088bdfe48941e8c54aea407337ffed5403790985246e99608c5e';
const publishedHash = '0xf8f7052c673c8f73842a601ac4f97252c2b1f9e2afe0b11e1b7779aae1f664e4';
const fullUri = 'ipfs://bafybeidl3kw6benbdlcuivwgkfxblvqq2qk25xxocfet7elunazcsclypa/result.json';
const address = '0x1234567890123456789012345678901234567890';
const binding = (overrides = {}) => ({ chainId: 1n, address, round: 1n, requestId,
  resultHash: publishedHash, uri: fullUri, ...overrides });
const completion = (overrides = {}) => ({ requestId, status: 0n, resultHash: publishedHash,
  uri: fullUri, delivered: true, ...overrides });
const response = (bytes, url, overrides = {}) => {
  const headers = bytes.length <= MAX_PROOF_BYTES ? { 'content-length': String(bytes.length) } : {};
  const out = new Response(bytes, { status: 200, headers });
  Object.defineProperty(out, 'url', { value: url });
  for (const [key, value] of Object.entries(overrides)) Object.defineProperty(out, key, { value });
  return out;
};
function client({ bytes = fixture, evidence = completion(), responseOptions = {}, calls = [] } = {}) {
  return createProofClient({ reader: { async findCompletion(b) { calls.push(b); return evidence; } },
    fetch: async (url, options) => { calls.push({ url, options }); return response(bytes, url, responseOptions); } });
}

test('attaches the authentic 754-byte result bytes unchanged', async () => {
  assert.equal(fixture.length, 754);
  assert.equal(keccak256(fixture), publishedHash);
  const proof = await client().load(binding());
  assert.equal(proof.status, 'verified');
  assert.equal(proof.jobId, '83037b2a-00ec-4f10-9019-d80d9ac76f6d');
  assert.equal(proof.hex, bytesToHex(fixture));
  assert.deepEqual(proof.bytes, new Uint8Array(fixture));
});

test('preserves whitespace bytes and accepts a semantic jobId after hash verification', async () => {
  const raw = utf8Bytes('{\n  "nested": [{"job\\u0049d": "83037b2a-00ec-4f10-9019-d80d9ac76f6d"}]\n}\n');
  const proof = await client({ bytes: raw }).load(binding({ resultHash: keccak256(raw) }));
  assert.equal(proof.status, 'verified');
  assert.equal(proof.hex, bytesToHex(raw));
});

test('does not substitute the differently serialized jobs API result', async () => {
  const api = await readFile(resolve('audit/e4/website-evidence/fixtures/job-result-api.json'));
  const proof = await client({ bytes: api }).load(binding());
  assert.equal(proof.status, 'unavailable');
  assert.match(proof.error.message, /resultHash/);
});

test('clipped callback URI is completed only by matching delivered Intake evidence', async () => {
  const calls = [];
  const longUri = `ipfs://b${'a'.repeat(120)}/result.json`;
  const clipped = longUri.slice(0, 128);
  const proofClient = client({ calls, evidence: completion({ uri: longUri }) });
  const proof = await proofClient.load(binding({ uri: clipped }));
  assert.equal(proof.status, 'verified');
  assert.equal(calls[0].requestId, requestId);
  assert.equal(calls[0].resultHash, publishedHash);
  assert.equal(calls.some(call => call.options?.redirect === 'error' && call.options?.credentials === 'omit'), true);
});

test('refuses missing, undelivered, or differently bound completion evidence', async () => {
  const longUri = `ipfs://b${'a'.repeat(120)}/result.json`;
  const clippedBinding = binding({ uri: longUri.slice(0, 128) });
  for (const evidence of [null, completion({ uri: longUri, delivered: false }), completion({ uri: longUri, resultHash: '0x' + '11'.repeat(32) })]) {
    let fetched = false;
    const c = createProofClient({ reader: { async findCompletion() { return evidence; } },
      fetch: async url => { fetched = true; return response(fixture, url); } });
    const proof = await c.load(clippedBinding);
    assert.equal(proof.status, 'unavailable');
    assert.equal(fetched, false);
  }
});

test('rejects hash mismatch, redirects, noncanonical paths and oversized decoded bodies', async () => {
  const mismatch = await client({ bytes: utf8Bytes('{"jobId":"83037b2a-00ec-4f10-9019-d80d9ac76f6d"}') }).load(binding());
  assert.equal(mismatch.status, 'unavailable');
  const redirected = await client({ responseOptions: { redirected: true } }).load(binding());
  assert.equal(redirected.status, 'unavailable');
  const badPath = await client().load(binding({ uri: 'https://api.imd.fun/jobs/83037b2a-00ec-4f10-9019-d80d9ac76f6d/result' }));
  assert.equal(badPath.status, 'unavailable');
  const huge = new Uint8Array(MAX_PROOF_BYTES + 1).fill(32);
  const tooLarge = await client({ bytes: huge }).load(binding({ resultHash: keccak256(huge) }));
  assert.equal(tooLarge.status, 'unavailable');
  assert.match(tooLarge.error.message, /exceeds limit/);
});

test('rejects conflicting duplicate jobId keys and zero accepted hashes before retrieval', async () => {
  const duplicate = utf8Bytes('{"jobId":"83037b2a-00ec-4f10-9019-d80d9ac76f6d","job\\u0049d":"11111111-1111-1111-1111-111111111111"}');
  const conflict = await client({ bytes: duplicate }).load(binding({ resultHash: keccak256(duplicate) }));
  assert.equal(conflict.status, 'unavailable');
  const zero = await client().load(binding({ resultHash: ZERO_HASH }));
  assert.equal(zero.status, 'unavailable');
});
