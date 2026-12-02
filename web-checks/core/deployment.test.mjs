import test from 'node:test';
import assert from 'node:assert/strict';
import { BUILD, CHAIN_ID, IMD_ADDRESS, INTAKE_ADDRESS, TIMEOUT_SECONDS, createInterface,
  encodeCall, toQuantity, loadDeployment, verifyDeployment, validateDeploymentManifest, parseBlock,
  createShellState } from '../../dist/core/index.mjs';
import { compileReviewed } from './compile.mjs';

// Synthetic deployment data exists only in tests. It is never a site default.
const ADDRESS = '0x' + '31'.repeat(20);
const LATEST = { number: '0x64', hash: '0x' + '11'.repeat(32), parentHash: '0x' + '10'.repeat(32), timestamp: '0x186a0' };
const START = { number: '0x2a', hash: '0x' + '22'.repeat(32), parentHash: '0x' + '21'.repeat(32), timestamp: '0x10000' };
const manifest = () => ({ schemaVersion: 1, chainId: 1, address: ADDRESS, inceptionBlock: '42', inceptionBlockHash: START.hash,
  abiKeccak256: BUILD.abiKeccak256, runtimeKeccak256: BUILD.runtimeKeccak256, sourceHash: BUILD.sourceHash });
function transport(override = () => undefined) {
  const calls = [];
  const iface = createInterface();
  const request = async ({ method, params }) => {
    calls.push({ method, params });
    const changed = await override({ method, params, calls });
    if (changed !== undefined) return changed;
    switch (method) {
      case 'eth_chainId': return '0x1';
      case 'eth_getBlockByNumber': return params[0] === '0x2a' ? START : LATEST;
      case 'eth_getCode': return params[1] === '0x29' ? '0x' : '0x' + compileReviewed().evm.deployedBytecode.object;
      case 'eth_call': {
        const signature = ['IMD()', 'INTAKE()', 'TIMEOUT()'].find(s => encodeCall('changeme', s) === params[0].data);
        assert.ok(signature, 'only known constant reads');
        const value = signature === 'IMD()' ? IMD_ADDRESS : signature === 'INTAKE()' ? INTAKE_ADDRESS : TIMEOUT_SECONDS;
        return iface.encodeFunctionResult(signature, [value]);
      }
      default: throw Error('Forbidden mock RPC method: ' + method);
    }
  };
  return { request, calls };
}
const origin = 'https://changeme.imd.site';
function response(value, options = {}) {
  return new Response(JSON.stringify(value), { status: 200, headers: { 'content-type': 'application/json' }, ...options });
}

test('no default deployment or fixture can enable writes', async () => {
  assert.equal(BUILD.deployment, null);
  assert.equal(createShellState().deployment.status, 'read-only');
  const rpc = transport();
  for (const bad of [undefined, null, {}, { ...manifest(), address: '0x' + '00'.repeat(20) },
    { ...manifest(), chainId: 5 }, { ...manifest(), chainId: '1' }, { ...manifest(), schemaVersion: 2 },
    { ...manifest(), inceptionBlock: 42 }, { ...manifest(), inceptionBlock: '0' }, { ...manifest(), inceptionBlock: '042' },
    { ...manifest(), inceptionBlock: '-42' }, { ...manifest(), inceptionBlockHash: '0x' + '00'.repeat(32) },
    { ...manifest(), address: IMD_ADDRESS }, { ...manifest(), address: INTAKE_ADDRESS },
    { ...manifest(), sourceHash: 'wrong' }, { ...manifest(), abiKeccak256: '0x' + '01'.repeat(32) },
    { ...manifest(), runtimeKeccak256: '0x' + '01'.repeat(32) }]) {
    assert.throws(() => validateDeploymentManifest(bad));
    const result = await verifyDeployment({ manifest: bad, request: rpc.request });
    assert.equal(result.status, 'read-only');
    assert.equal(result.manifest, null);
    assert.equal(result.reason, 'deployment-invalid');
  }
  assert.equal(rpc.calls.length, 0, 'bad manifests never reach RPC');
});

test('verified deployment pins actual compiled runtime, inception and ABI', async () => {
  const rpc = transport();
  const verified = await verifyDeployment({ manifest: manifest(), request: rpc.request });
  assert.equal(verified.status, 'verified');
  assert.equal(verified.manifest.address, ADDRESS);
  assert.equal(verified.manifest.chainId, CHAIN_ID);
  assert.equal(verified.manifest.inceptionBlock, 42n);
  assert.equal(verified.verifiedAt.number, 100n);
  assert.equal(verified.verifiedAt.timestamp, 100000n);
  assert.equal(verified.reason, null);
  assert.ok(Object.isFrozen(verified.manifest));
  assert.deepEqual(new Set(rpc.calls.map(c => c.method)), new Set(['eth_chainId', 'eth_getBlockByNumber', 'eth_getCode', 'eth_call']));
  assert.ok(rpc.calls.filter(c => c.method === 'eth_call').every(c => c.params[0].to === ADDRESS && c.params[1] === '0x64'));
  assert.deepEqual(rpc.calls.filter(c => c.method === 'eth_getCode').map(c => c.params[1]).sort(), ['0x29', '0x2a', '0x64']);
});

test('wrong chain, missing code, mutated runtime and wrong inception fail closed', async () => {
  const cases = [
    [({ method }) => method === 'eth_chainId' ? '0x5' : undefined, 'chain-mismatch'],
    [({ method }) => method === 'eth_getCode' ? '0x' : undefined, 'runtime-mismatch'],
    [({ method, params }) => method === 'eth_getCode' && params[1] === '0x29' ? '0x01' : undefined, 'runtime-mismatch'],
    [({ method, params }) => method === 'eth_getCode' && params[1] === '0x2a' ? '0x01' : undefined, 'runtime-mismatch'],
    [({ method, params }) => method === 'eth_getCode' && params[1] === '0x64' ?
      '0x00' + compileReviewed().evm.deployedBytecode.object.slice(2) : undefined, 'runtime-mismatch'],
    [({ method, params }) => method === 'eth_getBlockByNumber' && params[0] === '0x2a' ? { ...START, hash: LATEST.hash } : undefined, 'inception-mismatch'],
    [({ method, params }) => method === 'eth_getBlockByNumber' && params[0] === 'latest' ? { ...LATEST, number: '0x20' } : undefined, 'inception-mismatch'],
  ];
  for (const [override, reason] of cases) {
    const result = await verifyDeployment({ manifest: manifest(), request: transport(override).request });
    assert.equal(result.status, 'read-only');
    assert.equal(result.reason, reason);
  }
});

test('canonical block and chain changes during verification are rejected', async () => {
  for (const override of [
    ({ method, params }) => method === 'eth_getBlockByNumber' && params[0] === '0x64' ? { ...LATEST, hash: START.hash } : undefined,
    ({ method, params, calls }) => method === 'eth_getBlockByNumber' && params[0] === '0x2a' && calls.filter(c => c.method === method && c.params[0] === '0x2a').length > 1 ? { ...START, hash: LATEST.hash } : undefined,
  ]) {
    const result = await verifyDeployment({ manifest: manifest(), request: transport(override).request });
    assert.equal(result.reason, 'reorg');
    assert.equal(result.status, 'read-only');
  }
  const rpc = transport(({ method, calls }) => method === 'eth_chainId' && calls.filter(c => c.method === method).length > 1 ? '0x2' : undefined);
  assert.equal((await verifyDeployment({ manifest: manifest(), request: rpc.request })).reason, 'chain-mismatch');
});

test('RPC unavailable, malformed ABI, service mismatch and cancellation stay read-only', async () => {
  assert.equal((await verifyDeployment({ manifest: manifest() })).reason, 'rpc-unavailable');
  for (const override of [
    () => { throw Error('untrusted RPC failure'); },
    ({ method }) => method === 'eth_call' ? '0x' : undefined,
    ({ method }) => method === 'eth_getBlockByNumber' ? { ...LATEST, number: '0x064' } : undefined,
  ]) assert.equal((await verifyDeployment({ manifest: manifest(), request: transport(override).request })).reason, 'rpc-invalid');
  const rpc = transport(({ method, params }) => method === 'eth_call' && params[0].data === encodeCall('changeme', 'TIMEOUT()') ?
    createInterface().encodeFunctionResult('TIMEOUT()', [42n]) : undefined);
  assert.equal((await verifyDeployment({ manifest: manifest(), request: rpc.request })).reason, 'service-mismatch');
  const controller = new AbortController(); controller.abort();
  assert.equal((await verifyDeployment({ manifest: manifest(), request: transport().request, signal: controller.signal })).reason, 'aborted');
  assert.throws(() => parseBlock({ ...LATEST, hash: null }));
  assert.throws(() => parseBlock({ ...LATEST, hash: '0x' + '00'.repeat(32) }));
});

test('same-origin manifest load has no redirects, credentials or automatic wallet calls', async () => {
  const rpc = transport();
  let requested = false;
  const fetch = async (url, options) => {
    requested = true;
    assert.equal(url, origin + '/deployment.json');
    assert.equal(options.credentials, 'omit');
    assert.equal(options.redirect, 'error');
    assert.equal(options.cache, 'no-store');
    return response(manifest());
  };
  const result = await loadDeployment({ origin, fetch, request: rpc.request });
  assert.equal(result.status, 'verified');
  assert.ok(requested);
  for (const invalidOrigin of [undefined, 'http://changeme.imd.site', origin + '/', origin + '/other', 'https://user:pass@changeme.imd.site']) {
    assert.equal((await loadDeployment({ origin: invalidOrigin, fetch: () => { throw Error('must not fetch'); } })).reason, 'origin-invalid');
  }
});

test('missing, redirected, oversized and inconsistent handoffs preserve a read-only shell', async () => {
  const rpc = transport();
  assert.equal((await loadDeployment({ origin, fetch: async () => new Response('', { status: 404 }), request: rpc.request })).reason, 'deployment-missing');
  for (const fetch of [
    async () => new Response('', { status: 500 }),
    async () => response(manifest(), { headers: { 'content-type': 'text/html' } }),
    async () => response(manifest(), { headers: { 'content-type': 'application/json', 'content-length': '20000' } }),
    async () => new Response(' '.repeat(17000), { headers: { 'content-type': 'application/json' } }),
    async () => new Response('{bad', { headers: { 'content-type': 'application/json' } }),
    async () => { const r = response(manifest()); Object.defineProperty(r, 'url', { value: 'https://other.example/deployment.json' }); return r; },
    async () => { const r = response(manifest()); Object.defineProperty(r, 'redirected', { value: true }); return r; },
    async () => { throw Error('offline'); },
  ]) {
    const result = await loadDeployment({ origin, fetch, request: rpc.request });
    assert.equal(result.status, 'read-only');
    assert.equal(result.manifest, null);
  }
  assert.equal(rpc.calls.length, 0, 'invalid handoffs do not cause any RPC calls');
});

test('aborting a stalled RPC returns read-only without waiting for the provider', async () => {
  const controller = new AbortController();
  const pending = verifyDeployment({ manifest: manifest(), request: () => new Promise(() => {}), signal: controller.signal });
  controller.abort();
  assert.equal((await pending).reason, 'aborted');
});
