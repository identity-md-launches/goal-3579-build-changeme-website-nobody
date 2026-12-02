import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { createHash } from 'node:crypto';
import * as eth from '../../dist/core/ethereum.mjs';
import { CHANGEME_ABI, INTAKE_ABI, IMD_ABI, BUILD, canonicalJson } from '../../dist/core/index.mjs';
import { compileReviewed, reviewedSourceHash, sha256 } from './compile.mjs';

test('Ethereum Keccak vectors distinguish SHA3 and preserve bytes', () => {
  for (const [bytes, expected] of [
    ['0x', 'c5d2460186f7233c927e7db2dcc703c0e500b653ca82273b7bfad8045d85a470'],
    ['0x1337', '2636a8beb2c41b8ccafa9a55a5a5e333892a83b491df3a67d2768946a9f9c6dc'],
    [eth.utf8Bytes('abc'), '4e03657aea45a94fc7d47ba826c8d667c0d1e6e33a64a036ec44f58fa12d6c45'],
    [eth.utf8Bytes('hello'), '1c8aff950685c2ed4bc3174f3472287b56d9517b9c948127319a09a7a36deac8'],
  ]) assert.equal(eth.keccak256(bytes), '0x' + expected);
  // Multi-block/rate-boundary vectors independently cross-checked with Foundry cast.
  for (const [length, expected] of [
    [135, '34367dc248bbd832f4e3e69dfaac2f92638bd0bbd18f2912ba4ef454919cf446'],
    [136, 'a6c4d403279fe3e0af03729caada8374b5ca54d8065329a3ebcaeb4b60aa386e'],
    [137, 'd869f639c7046b4929fc92a4d988a8b22c55fbadb802c0c66ebcd484f1915f39'],
    [32768, '692fb90fa620818f1dcdf71fe024c6b0a9203357881186b8a731d4951401f726'],
  ]) assert.equal(eth.keccak256(new Uint8Array(length).fill(0x61)), '0x' + expected);
  assert.notEqual(eth.keccak256('0x'), '0x' + createHash('sha3-256').update('').digest('hex'));
  assert.notEqual(eth.keccak256(eth.utf8Bytes('{}')), eth.keccak256(eth.utf8Bytes('{}\n')));
  assert.throws(() => eth.keccak256('hello'));
  assert.throws(() => eth.keccak256([1, 2]));
});

test('strict byte, UTF-8, address and RPC quantity utilities', () => {
  assert.equal(eth.bytesToHex(eth.hexToBytes('0x00abFF')), '0x00abff');
  for (const bad of ['0x1', '1234', '0xgg', null]) assert.throws(() => eth.hexToBytes(bad));
  assert.throws(() => eth.assertHex('0x12', 32));
  assert.equal(eth.utf8Text(eth.utf8Bytes('message 🎨\n')), 'message 🎨\n');
  assert.equal(eth.utf8Text(Uint8Array.from([0xef, 0xbb, 0xbf, 0x61])), '\ufeffa');
  for (const bad of ['\ud800', '\udc00', 'a\ud800b']) assert.throws(() => eth.utf8Bytes(bad));
  assert.throws(() => eth.utf8Text(Uint8Array.of(0xff)));
  assert.equal(eth.normalizeAddress('0x52908400098527886E0F7030069857D2E4169EE7'), '0x52908400098527886e0f7030069857d2e4169ee7');
  assert.throws(() => eth.normalizeAddress('0x52908400098527886E0F7030069857D2E4169Ee7'));
  assert.equal(eth.parseQuantity('0x0'), 0n);
  assert.equal(eth.toQuantity((1n << 256n) - 1n), '0x' + 'f'.repeat(64));
  for (const q of ['0x00', '0x01', '1', '0xA', '0x', '-0x1']) assert.throws(() => eth.parseQuantity(q));
  for (const q of [-1n, 1, 1n << 256n]) assert.throws(() => eth.toQuantity(q));
});

test('canonical ABI JSON identity is explicit and immutable', () => {
  assert.equal(eth.hashJson(CHANGEME_ABI), BUILD.abiKeccak256);
  assert.equal(canonicalJson({ z: [2, { b: 1, a: true }], a: null }), '{"a":null,"z":[2,{"a":true,"b":1}]}');
  assert.throws(() => canonicalJson([, 1]));
  assert.throws(() => canonicalJson({ x: undefined }));
  assert.throws(() => canonicalJson({ x: 1n }));
  assert.throws(() => canonicalJson(NaN));
  const cycle = {}; cycle.x = cycle;
  assert.throws(() => canonicalJson(cycle));
  assert.throws(() => { CHANGEME_ABI[0].inputs.push({}); });
});

test('pinned vendor bytes, notices and service ABI subsets match source', () => {
  const vendor = new URL('../../dist/vendor/', import.meta.url);
  const manifest = JSON.parse(readFileSync(new URL('manifest.json', vendor), 'utf8'));
  const bytes = readFileSync(new URL(manifest.bundle, vendor));
  assert.equal(sha256(bytes), manifest.sha256);
  assert.equal(bytes.length, manifest.bytes);
  assert.deepEqual(manifest.packages.map(p => [p.name, p.version]), [['ethers', '6.13.5'], ['@noble/hashes', '1.3.2']]);
  for (const p of manifest.packages) {
    assert.match(readFileSync(new URL(p.licenseFile, vendor), 'utf8'), /Permission is hereby granted/);
    assert.match(p.integrity, /^sha512-/);
  }
  for (const [abi, path] of [[INTAKE_ABI, '../../src/intake/abi/Intake.abi.json'], [IMD_ABI, '../../src/intake/abi/IMD.erc20.abi.json']]) {
    const source = JSON.parse(readFileSync(new URL(path, import.meta.url), 'utf8'));
    for (const entry of abi) assert.ok(source.some(e => canonicalJson(e) === canonicalJson(entry)), `${entry.name} source ABI`);
  }
});

test('offline compile reproduces reviewed ABI, full runtime and recoverProof(bytes)', () => {
  const compiled = compileReviewed();
  assert.equal(reviewedSourceHash(), BUILD.sourceHash);
  // Foundry groups ABI entries differently from raw solc; compare every full entry.
  assert.deepEqual(compiled.abi.map(canonicalJson).sort(), CHANGEME_ABI.map(canonicalJson).sort());
  assert.equal(eth.keccak256('0x' + compiled.evm.deployedBytecode.object), BUILD.runtimeKeccak256);
  assert.equal(compiled.evm.deployedBytecode.object.length / 2, BUILD.runtimeBytes);
  assert.equal(eth.keccak256('0x' + compiled.evm.bytecode.object), BUILD.initcodeKeccak256);
  assert.equal(compiled.evm.bytecode.object.length / 2, BUILD.initcodeBytes);
  assert.deepEqual(compiled.evm.deployedBytecode.linkReferences, {});
  assert.deepEqual(compiled.evm.deployedBytecode.immutableReferences, {});
  assert.equal(compiled.evm.methodIdentifiers['recoverProof(bytes)'], BUILD.recoverProofSelector.slice(2));
  assert.equal(compiled.evm.methodIdentifiers['recoverProof(bytes,uint256)'], undefined);
  assert.equal(eth.functionSelector('recoverProof(bytes)'), '0x2b68492a');
  assert.equal(eth.createInterface().getFunction('recoverProof').inputs.length, 1);
  assert.throws(() => eth.encodeCall('changeme', 'recoverProof(bytes,uint256)', ['0x', 0n]));
});

test('ABI encode/decode uses real compiled calls and dynamic return tuple order', () => {
  const proof = eth.utf8Bytes('{ "nested": {"jobId":"b77ef110-7851-45f1-a253-b9cc9d412ae1"}}\n');
  const hex = eth.bytesToHex(proof);
  const data = eth.encodeCall('changeme', 'add', ['blue please!', true, hex]);
  assert.equal(data.slice(0, 10), '0x4b80e520');
  assert.deepEqual(eth.decodeCall('changeme', 'add', data).toArray(), ['blue please!', true, hex]);
  const recover = eth.encodeCall('changeme', 'recoverProof', [hex]);
  assert.equal(recover.slice(0, 10), BUILD.recoverProofSelector);
  assert.equal(eth.decodeCall('changeme', 'recoverProof', recover)[0], hex);
  const values = [5n, 13n, '0x' + '11'.repeat(32), '0x' + '22'.repeat(32), 100n, 0n, true, false, false, 'ipfs://result'];
  const iface = eth.createInterface();
  const result = eth.decodeResult('changeme', 'roundInfo', iface.encodeFunctionResult('roundInfo', values));
  assert.deepEqual(result.toArray(), values);
  assert.equal(result.contributed, 13n);
  assert.equal(result.uri, 'ipfs://result');
  const address = '0x' + 'a1'.repeat(20);
  assert.equal(eth.encodeCall('imd', 'approve', [address, 123n]), '0x095ea7b3' + '0'.repeat(24) + address.slice(2) + '0'.repeat(62) + '7b');
  const encoded = eth.encodeParameters(['uint256', 'string', 'bytes', 'bool'], [17n, 'a', '0x00ff', false]);
  assert.deepEqual(eth.decodeParameters(['uint256', 'string', 'bytes', 'bool'], encoded).toArray(), [17n, 'a', '0x00ff', false]);
});

test('ABI rejects truncated, noncanonical and mismatched encodings', () => {
  const valid = eth.encodeCall('changeme', 'recoverProof', ['0x0102']);
  for (const data of [valid + '00', valid.slice(0, -2), '0xdeadbeef' + valid.slice(10)]) {
    assert.throws(() => eth.decodeCall('changeme', 'recoverProof', data));
  }
  assert.throws(() => eth.decodeParameters(['bool'], '0x' + '0'.repeat(63) + '2'));
  assert.throws(() => eth.decodeResult('changeme', 'currentRound', eth.encodeParameters(['uint256'], [1n]) + '00'));
  assert.throws(() => eth.decodeResult('changeme', 'currentRound', '0x'));
  assert.throws(() => eth.createInterface('__proto__'));
});

test('events and errors decode through the locally bundled ABI', () => {
  const iface = eth.createInterface();
  const event = iface.encodeEventLog('MessageAdded', [6n, 2n, '0x' + 'a1'.repeat(20), 'hi!', 3n]);
  const parsed = eth.decodeLog('changeme', event);
  assert.equal(parsed.name, 'MessageAdded');
  assert.equal(parsed.args.message, 'hi!');
  assert.equal(parsed.args.round, 6n);
  assert.equal(eth.eventTopic('imd', 'Transfer'), '0xddf252ad1be2c89b69c2b068fc378daa952ba7f163c4a11628f55a4df523b3ef');
  assert.throws(() => eth.decodeLog('changeme', { ...event, topics: [...event.topics, '0x' + '00'.repeat(32)] }));
  assert.throws(() => eth.decodeLog('changeme', { ...event, data: event.data + '00' }));
  const revert = iface.encodeErrorResult('TooEarly', []);
  assert.equal(eth.decodeError('changeme', revert).name, 'TooEarly');
});
