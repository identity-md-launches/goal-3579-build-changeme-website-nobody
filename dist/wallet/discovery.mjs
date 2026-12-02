// Discovery never requests accounts. Metadata is display text, not authenticated identity.
export function discoverProviders(target = globalThis.window) {
  const entries = new Map();
  let next = 0;
  function add(provider, name) {
    if (!provider || typeof provider.request !== 'function') return;
    if (!entries.has(provider)) entries.set(provider, Object.freeze({
      id: String(++next), name: typeof name === 'string' ? name.slice(0, 100) : 'Injected wallet', provider,
    }));
  }
  const announce = event => add(event.detail?.provider, event.detail?.info?.name);
  target?.addEventListener('eip6963:announceProvider', announce);
  target?.dispatchEvent(new Event('eip6963:requestProvider'));
  function list() {
    // Mobile in-wallet browsers and Coinbase extension use the same EIP-1193 path.
    const injected = target?.ethereum;
    for (const p of injected?.providers ?? []) add(p, p.isCoinbaseWallet ? 'Coinbase Wallet' : 'Injected wallet');
    if (!injected?.providers?.length) add(injected, injected?.isCoinbaseWallet ? 'Coinbase Wallet' : 'Injected wallet');
    add(target?.coinbaseWalletExtension, 'Coinbase Wallet');
    return [...entries.values()];
  }
  return { list, destroy() { target?.removeEventListener('eip6963:announceProvider', announce); entries.clear(); } };
}
