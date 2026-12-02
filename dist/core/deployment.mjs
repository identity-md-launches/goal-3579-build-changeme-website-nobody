import { BUILD } from './build-info.mjs';
import { CHANGEME_ABI } from './abi.mjs';
import { CHAIN_ID, IMD_ADDRESS, INTAKE_ADDRESS, TIMEOUT_SECONDS, ZERO_HASH, DEPLOYMENT_PATH } from './constants.mjs';
import { assertHex, normalizeAddress, parseQuantity, toQuantity, keccak256, hashJson, encodeCall, decodeResult, utf8Text } from './ethereum.mjs';
import { deepFreeze } from './values.mjs';
import { readBoundedBytes } from './http.mjs';

function failure(reason) {
  // Avoid propagating RPC response text, attacker-controlled URLs or wallet metadata as markup.
  return deepFreeze({ status: 'read-only', reason, manifest: null, verifiedAt: null });
}
export function parseBlock(block) {
  if (!block || typeof block !== 'object') throw new TypeError('Missing canonical block');
  const parsed = {
    number: parseQuantity(block.number), hash: assertHex(block.hash, 32),
    parentHash: assertHex(block.parentHash, 32), timestamp: parseQuantity(block.timestamp),
  };
  if (parsed.hash === ZERO_HASH) throw new TypeError('Missing canonical block hash');
  return Object.freeze(parsed);
}
export function validateDeploymentManifest(value) {
  if (!value || Object.getPrototypeOf(value) !== Object.prototype ||
      !['schemaVersion', 'chainId', 'address', 'inceptionBlock', 'inceptionBlockHash', 'runtimeKeccak256', 'abiKeccak256', 'sourceHash'].every(k => Object.hasOwn(value, k)) ||
      value.schemaVersion !== 1 || value.chainId !== 1) {
    throw new TypeError('Deployment must be schema 1 on chain 1');
  }
  const address = normalizeAddress(value.address);
  if (address === '0x' + '00'.repeat(20) || address === IMD_ADDRESS || address === INTAKE_ADDRESS) throw new TypeError('Invalid Changeme address');
  if (typeof value.inceptionBlock !== 'string' || !/^[1-9][0-9]*$/.test(value.inceptionBlock)) throw new TypeError('Invalid inception block');
  const inceptionBlock = BigInt(value.inceptionBlock);
  toQuantity(inceptionBlock);
  const inceptionBlockHash = assertHex(value.inceptionBlockHash, 32);
  if (inceptionBlockHash === ZERO_HASH) throw new TypeError('Invalid inception block hash');
  if (assertHex(value.runtimeKeccak256, 32) !== BUILD.runtimeKeccak256 ||
      assertHex(value.abiKeccak256, 32) !== BUILD.abiKeccak256 ||
      value.sourceHash !== BUILD.sourceHash || hashJson(CHANGEME_ABI) !== BUILD.abiKeccak256) {
    throw new TypeError('Deployment build identity differs');
  }
  return deepFreeze({ schemaVersion: 1, chainId: CHAIN_ID, address, inceptionBlock, inceptionBlockHash,
    runtimeKeccak256: BUILD.runtimeKeccak256, abiKeccak256: BUILD.abiKeccak256, sourceHash: BUILD.sourceHash });
}

// A fresh read-only transport must implement the EIP-1193 request argument shape.
// This function never requests accounts, switches chains, signs or submits transactions.
export async function verifyDeployment({ manifest, request, signal } = {}) {
  let deployment;
  try { deployment = validateDeploymentManifest(manifest); }
  catch { return failure('deployment-invalid'); }
  if (typeof request !== 'function') return failure('rpc-unavailable');
  const rpc = async (method, params = []) => {
    signal?.throwIfAborted();
    const pending = Promise.resolve().then(() => request({ method, params }));
    if (!signal) return pending;
    // EIP-1193 has no cancellation parameter; abandon a stalled RPC immediately on abort.
    return new Promise((resolve, reject) => {
      const cleanup = () => signal.removeEventListener('abort', aborted);
      const aborted = () => { cleanup(); reject(signal.reason ?? new DOMException('Aborted', 'AbortError')); };
      signal.addEventListener('abort', aborted, { once: true });
      pending.then(value => { cleanup(); resolve(value); }, error => { cleanup(); reject(error); });
    });
  };
  try {
    if (parseQuantity(await rpc('eth_chainId')) !== CHAIN_ID) return failure('chain-mismatch');
    const block = parseBlock(await rpc('eth_getBlockByNumber', ['latest', false]));
    if (block.number < deployment.inceptionBlock) return failure('inception-mismatch');
    const tag = toQuantity(block.number), start = toQuantity(deployment.inceptionBlock);
    const inception = parseBlock(await rpc('eth_getBlockByNumber', [start, false]));
    if (inception.number !== deployment.inceptionBlock || inception.hash !== deployment.inceptionBlockHash) return failure('inception-mismatch');
    const [code, initialCode, previousCode] = await Promise.all([
      rpc('eth_getCode', [deployment.address, tag]),
      rpc('eth_getCode', [deployment.address, start]),
      rpc('eth_getCode', [deployment.address, toQuantity(deployment.inceptionBlock - 1n)]),
    ]);
    if (assertHex(previousCode) !== '0x' || assertHex(code).length !== 2 + BUILD.runtimeBytes * 2 ||
        keccak256(code) !== BUILD.runtimeKeccak256 || keccak256(initialCode) !== BUILD.runtimeKeccak256) {
      return failure('runtime-mismatch');
    }
    const read = async signature => decodeResult('changeme', signature,
      await rpc('eth_call', [{ to: deployment.address, data: encodeCall('changeme', signature) }, tag]))[0];
    const [imd, intake, timeout] = await Promise.all([read('IMD()'), read('INTAKE()'), read('TIMEOUT()')]);
    if (normalizeAddress(imd) !== IMD_ADDRESS || normalizeAddress(intake) !== INTAKE_ADDRESS || timeout !== TIMEOUT_SECONDS) {
      return failure('service-mismatch');
    }
    const [canonical, canonicalStart, chain] = await Promise.all([
      rpc('eth_getBlockByNumber', [tag, false]), rpc('eth_getBlockByNumber', [start, false]), rpc('eth_chainId'),
    ]);
    if (parseQuantity(chain) !== CHAIN_ID) return failure('chain-mismatch');
    const finalBlock = parseBlock(canonical), finalStart = parseBlock(canonicalStart);
    if (finalBlock.hash !== block.hash || finalBlock.number !== block.number ||
        finalStart.number !== inception.number || finalStart.hash !== inception.hash) return failure('reorg');
    signal?.throwIfAborted();
    return deepFreeze({ status: 'verified', reason: null, manifest: deployment, verifiedAt: block });
  } catch {
    return failure(signal?.aborted ? 'aborted' : 'rpc-invalid');
  }
}

export async function loadDeployment({ origin = globalThis.location?.origin, fetch: fetchImpl = globalThis.fetch, request, signal } = {}) {
  let url;
  try {
    const site = new URL(origin);
    // Live wallet deployments require HTTPS. Local fixtures should inject responses in tests.
    if (site.protocol !== 'https:' || site.origin !== origin || site.username || site.password) return failure('origin-invalid');
    url = new URL(DEPLOYMENT_PATH, site);
  } catch { return failure('origin-invalid'); }
  if (typeof fetchImpl !== 'function') return failure('deployment-unavailable');
  try {
    const response = await fetchImpl(url.href, { method: 'GET', credentials: 'omit', redirect: 'error', cache: 'no-store',
      headers: { Accept: 'application/json' }, signal });
    if (response.status === 404) return failure('deployment-missing');
    if (!response.ok || response.redirected || (response.url && response.url !== url.href)) return failure('deployment-unavailable');
    const type = response.headers.get('content-type')?.split(';')[0].trim().toLowerCase();
    if (type !== 'application/json') return failure('deployment-invalid');
    const bytes = await readBoundedBytes(response, 16384, signal);
    const manifest = JSON.parse(utf8Text(bytes));
    return await verifyDeployment({ manifest, request, signal });
  } catch { return failure(signal?.aborted ? 'aborted' : 'deployment-unavailable'); }
}
