import { Interface, AbiCoder, checkResultErrors, keccak256 as hash, getAddress } from '../vendor/ethereum.mjs';
import { CHANGEME_ABI, INTAKE_ABI, IMD_ABI } from './abi.mjs';
import { canonicalJson, uint } from './values.mjs';

// Intentionally accept bytes or hex, never implicitly hash text or JSON.
export function assertHex(value, bytes) {
  if (typeof value !== 'string' || !/^0x(?:[0-9a-fA-F]{2})*$/.test(value) ||
      (bytes !== undefined && value.length !== 2 + bytes * 2)) throw new TypeError('Invalid data hex');
  return value.toLowerCase();
}
export function hexToBytes(value) {
  const s = assertHex(value).slice(2);
  return Uint8Array.from({ length: s.length / 2 }, (_, i) => Number.parseInt(s.slice(i * 2, i * 2 + 2), 16));
}
export function bytesToHex(value) {
  if (!(value instanceof Uint8Array)) throw new TypeError('Expected Uint8Array');
  return '0x' + Array.from(value, b => b.toString(16).padStart(2, '0')).join('');
}
export function utf8Bytes(text) {
  if (typeof text !== 'string') throw new TypeError('Expected text');
  // Reject lone surrogates instead of silently substituting U+FFFD.
  for (let i = 0; i < text.length; i++) {
    const c = text.charCodeAt(i);
    if (c >= 0xd800 && c <= 0xdbff) {
      const next = text.charCodeAt(++i);
      if (!(next >= 0xdc00 && next <= 0xdfff)) throw new TypeError('Unpaired UTF-16 surrogate');
    } else if (c >= 0xdc00 && c <= 0xdfff) throw new TypeError('Unpaired UTF-16 surrogate');
  }
  return new TextEncoder().encode(text);
}
export function utf8Text(bytes) {
  if (!(bytes instanceof Uint8Array)) throw new TypeError('Expected Uint8Array');
  return new TextDecoder('utf-8', { fatal: true, ignoreBOM: true }).decode(bytes);
}
export function keccak256(bytes) {
  if (typeof bytes === 'string') return hash(assertHex(bytes));
  if (!(bytes instanceof Uint8Array)) throw new TypeError('Expected bytes or hex');
  return hash(bytes);
}
export function hashJson(value) { return keccak256(utf8Bytes(canonicalJson(value))); }
export function functionSelector(signature) { return keccak256(utf8Bytes(signature)).slice(0, 10); }
export function normalizeAddress(value) {
  if (typeof value !== 'string' || !/^0x[0-9a-fA-F]{40}$/.test(value)) throw new TypeError('Invalid address');
  return getAddress(value).toLowerCase();
}
export function parseQuantity(value) {
  if (typeof value !== 'string' || !/^0x(?:0|[1-9a-f][0-9a-f]*)$/.test(value)) throw new TypeError('Invalid RPC quantity');
  return uint(BigInt(value), 'RPC quantity');
}
export function toQuantity(value) { return '0x' + uint(value).toString(16); }

const ABIS = Object.freeze({ changeme: CHANGEME_ABI, intake: INTAKE_ABI, imd: IMD_ABI });
// Return fresh interfaces; callers cannot mutate a shared instance used by another component.
export function createInterface(contract = 'changeme') {
  if (!Object.hasOwn(ABIS, contract)) throw new TypeError('Unknown contract ABI');
  return new Interface(ABIS[contract]);
}
export function encodeCall(contract, signature, args = []) {
  return createInterface(contract).encodeFunctionData(signature, args);
}
function checked(result) {
  const errors = checkResultErrors(result);
  if (errors.length) throw new TypeError('Malformed ABI result');
  return result;
}
export function decodeResult(contract, signature, data) {
  const iface = createInterface(contract);
  const hex = assertHex(data);
  const result = checked(iface.decodeFunctionResult(signature, hex));
  if (iface.encodeFunctionResult(signature, result).toLowerCase() !== hex) throw new TypeError('Noncanonical ABI result');
  return result;
}
export function decodeCall(contract, signature, data) {
  const iface = createInterface(contract);
  const hex = assertHex(data);
  const result = checked(iface.decodeFunctionData(signature, hex));
  if (iface.encodeFunctionData(signature, result).toLowerCase() !== hex) throw new TypeError('Noncanonical ABI calldata');
  return result;
}
export function encodeParameters(types, values) { return AbiCoder.defaultAbiCoder().encode(types, values); }
export function decodeParameters(types, data) {
  const coder = AbiCoder.defaultAbiCoder();
  const hex = assertHex(data);
  const result = checked(coder.decode(types, hex));
  if (coder.encode(types, result).toLowerCase() !== hex) throw new TypeError('Noncanonical ABI data');
  return result;
}
export function eventTopic(contract, signature) { return createInterface(contract).getEvent(signature).topicHash; }
export function decodeLog(contract, log) {
  const iface = createInterface(contract);
  const input = { topics: log.topics.map(t => assertHex(t, 32)), data: assertHex(log.data) };
  const parsed = iface.parseLog(input);
  if (!parsed) throw new TypeError('Unknown event');
  checked(parsed.args);
  const encoded = iface.encodeEventLog(parsed.fragment, parsed.args);
  if (encoded.data.toLowerCase() !== input.data || encoded.topics.length !== input.topics.length ||
      encoded.topics.some((t, i) => t.toLowerCase() !== input.topics[i])) throw new TypeError('Noncanonical event');
  // Address, block, request linkage and canonicality remain the reader's responsibility.
  return parsed;
}
export function decodeError(contract, data) { return createInterface(contract).parseError(assertHex(data)); }
