// JSON values shared by the static shell. No wallet, RPC, DOM or network side effects.
export function deepFreeze(value) {
  const seen = new WeakSet();
  function freeze(node) {
    if (!node || typeof node !== 'object' || seen.has(node)) return node;
    if (ArrayBuffer.isView(node)) throw new TypeError('Byte arrays must be copied, not frozen');
    seen.add(node);
    for (const child of Object.values(node)) freeze(child);
    return Object.freeze(node);
  }
  return freeze(value);
}

// ABI identity convention: recursively sorted object keys; array order is significant.
export function canonicalJson(value) {
  const active = new Set();
  function visit(v) {
    if (v === null || typeof v === 'string' || typeof v === 'boolean') return JSON.stringify(v);
    if (typeof v === 'number' && Number.isSafeInteger(v)) return JSON.stringify(v);
    if (!v || typeof v !== 'object' || active.has(v)) throw new TypeError('Not an acyclic JSON value');
    const proto = Object.getPrototypeOf(v);
    if (!Array.isArray(v) && proto !== Object.prototype && proto !== null) throw new TypeError('Not a plain JSON object');
    active.add(v);
    let encoded;
    if (Array.isArray(v)) {
      if (Object.keys(v).length !== v.length) throw new TypeError('Sparse or extended JSON array');
      encoded = '[' + Array.from({ length: v.length }, (_, i) => {
        if (!Object.hasOwn(v, i)) throw new TypeError('Sparse JSON array');
        return visit(v[i]);
      }).join(',') + ']';
    } else {
      encoded = '{' + Object.keys(v).sort().map(k => JSON.stringify(k) + ':' + visit(v[k])).join(',') + '}';
    }
    active.delete(v);
    return encoded;
  }
  return visit(value);
}

export function uint(value, label = 'uint256') {
  if (typeof value !== 'bigint' || value < 0n || value >= (1n << 256n)) throw new TypeError(`${label} must be a uint256 bigint`);
  return value;
}
