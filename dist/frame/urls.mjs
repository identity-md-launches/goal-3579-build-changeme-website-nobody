import { FRAME_ORIGINS, IPFS_ORIGIN, LIVE_SITE_URL } from '../core/constants.mjs';

const alphabet = 'abcdefghijklmnopqrstuvwxyz234567';
const historicalPrefix = IPFS_ORIGIN + '/ipfs/';

// Exact CIDv1 dag-pb prefixes and digest lengths from src/version/CidCodec.sol.
const formats = [
  { prefix: [1, 0x70, 0x12, 32], digestLength: 32 },
  { prefix: [1, 0x70, 0x13, 64], digestLength: 64 },
  { prefix: [1, 0x70, 0x1e, 32], digestLength: 32 },
  { prefix: [1, 0x70, 0xa0, 0xe4, 0x02, 32], digestLength: 32 },
];

export const FRAME_SRC_DIRECTIVE = 'frame-src ' + FRAME_ORIGINS.join(' ');

export function isCanonicalCid(cid) {
  if (typeof cid !== 'string' || ![59, 62, 110].includes(cid.length) || cid[0] !== 'b') {
    return false;
  }

  const bytes = [];
  let buffer = 0;
  let bits = 0;
  for (const character of cid.slice(1)) {
    const digit = alphabet.indexOf(character);
    if (digit < 0) return false;
    buffer = (buffer << 5) | digit;
    bits += 5;
    if (bits >= 8) {
      bits -= 8;
      bytes.push(buffer >> bits);
      buffer &= (1 << bits) - 1;
    }
  }

  return buffer === 0 && formats.some(({ prefix, digestLength }) =>
    bytes.length === prefix.length + digestLength &&
    cid.length === 1 + Math.ceil(bytes.length * 8 / 5) &&
    prefix.every((byte, index) => bytes[index] === byte));
}

export function validateFrameUrl(url) {
  if (url === LIVE_SITE_URL) return true;
  return typeof url === 'string' &&
    url.startsWith(historicalPrefix) && url.endsWith('/') &&
    isCanonicalCid(url.slice(historicalPrefix.length, -1));
}

export function resolveFrameUrl(selection) {
  if (selection?.kind === 'live') return LIVE_SITE_URL;
  if (selection?.kind === 'saved' && typeof selection.round === 'bigint' &&
      selection.round > 0n && isCanonicalCid(selection.cid)) {
    return historicalPrefix + selection.cid + '/';
  }
  throw new TypeError('Invalid generated-page selection');
}
