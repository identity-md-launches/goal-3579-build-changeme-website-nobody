import {
  createShellState, formatIMD, IPFS_ORIGIN, loadDeployment, readBoundedBytes,
  retryParentBytes, UI_EVENTS, utf8Text, validateMessage,
} from './core/index.mjs';
import { createReader, createSync, deriveRound, toNotice } from './chain/index.mjs';
import { createFrame, selectVersion } from './frame/index.mjs';
import { createProofClient } from './proof/index.mjs';
import { createView } from './view/index.mjs';
import { createWallet } from './wallet/index.mjs';

const readMethods = new Set(['eth_chainId', 'eth_getBlockByNumber', 'eth_getCode', 'eth_call', 'eth_getLogs']);

export function createReadRequest(url, fetchImpl, signal) {
  let sequence = 0;
  return async ({ method, params }) => {
    if (!readMethods.has(method)) throw new Error('Unsupported read method.');
    const id = ++sequence;
    const response = await fetchImpl(url, {
      method: 'POST', credentials: 'omit', redirect: 'error', cache: 'no-store',
      signal: AbortSignal.any([signal, AbortSignal.timeout(20000)]),
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ jsonrpc: '2.0', id, method, params }),
    });
    if (!response.ok || response.url !== url || response.redirected) throw new Error('Read RPC unavailable.');
    const reply = JSON.parse(utf8Text(await readBoundedBytes(response, 8 * 1024 * 1024)));
    if (reply?.jsonrpc !== '2.0' || reply.id !== id) throw new Error('Invalid read RPC response.');
    if (reply.error) throw Object.assign(new Error('Read RPC rejected the request.'), { code: reply.error.code });
    if (!Object.hasOwn(reply, 'result')) throw new Error('Missing read RPC result.');
    return reply.result;
  };
}

export function createProofFetch(base, fetchImpl, lifetime) {
  return async (url, options) => {
    const upstream = new URL(url);
    if (upstream.origin !== IPFS_ORIGIN || url !== upstream.origin + upstream.pathname ||
        !/^\/ipfs\/b[a-z2-7]+\/result\.json$/.test(upstream.pathname)) {
      throw new Error('Invalid proof destination.');
    }
    const local = new URL('.' + upstream.pathname, base).href;
    const signals = [AbortSignal.timeout(20000), lifetime, options.signal].filter(Boolean);
    const response = await fetchImpl(local, { ...options, signal: AbortSignal.any(signals) });
    if (response.url !== local || response.redirected || response.headers.get('X-Changeme-Proof-Source') !== url) {
      await response.body?.cancel();
      throw new Error('Proof relay did not attest the canonical publication URL.');
    }
    return {
      status: response.status, type: response.type, redirected: response.redirected,
      url, headers: response.headers, body: response.body,
    };
  };
}

const busyStates = new Set(['preparing', 'approving', 'approval-pending', 'simulating', 'awaiting-signature', 'pending']);
const bindingKey = binding => binding && [binding.address, binding.chainId, binding.round,
  binding.requestId, binding.resultHash, binding.uri].join('|');

export function mountShell(root) {
  const document = root.ownerDocument;
  const window = document.defaultView;
  const base = document.baseURI;
  const fetchImpl = window.fetch.bind(window);
  const life = new AbortController();
  const options = { signal: life.signal };
  const state = createShellState('checking-deployment');
  const view = createView({ root });
  const frame = createFrame({ container: root.querySelector('[data-changeme-frame]') });
  root.querySelector('[data-changeme-frame-empty]')?.remove();
  const stylesheet = document.createElement('link');
  stylesheet.rel = 'stylesheet';
  stylesheet.href = new URL('./frame/frame.css', import.meta.url).href;
  document.head.append(stylesheet);
  const request = createReadRequest(new URL('./rpc', base).href, fetchImpl, life.signal);

  let reader, sync, proofClient, wallet, timer, refreshJob, proofRequest;
  let notice = null;
  let stale = false;
  let frameKey;
  let selectedProvider = '';
  let operation = false;
  let walletGesture = false;
  let walletAccount = state.account;

  const select = selector => root.querySelector(selector);
  const actionButton = name => select(`[data-action="${name}"]`);
  const ready = () => state.deployment.status === 'verified' && state.snapshot && !stale;
  const writable = () => ready() && state.account.status === 'connected' &&
    state.account.block?.hash === state.snapshot.block.hash;
  const review = () => state.action.status === 'review';
  const busy = () => operation || busyStates.has(state.action.status) || state.account.status === 'connecting';
  const canPrepare = () => writable() && !busy() && !review();

  function paragraph(parent, value) {
    const p = document.createElement('p');
    p.className = 'status';
    p.textContent = value;
    parent.append(p);
    return p;
  }

  function button(parent, label, handler, disabled = false) {
    const node = document.createElement('button');
    node.type = 'button';
    node.textContent = label;
    node.disabled = disabled;
    node.addEventListener('click', event => { if (event.isTrusted) handler(); });
    parent.append(node);
    return node;
  }

  function render() {
    if (life.signal.aborted) return;
    const focused = document.activeElement;
    const scrollTop = select('[data-chat-panel]')?.scrollTop ?? 0;
    const focusSelector = ['[data-message]', '[data-retry-parent]', '[data-wallet-choice]', '[data-confirm]']
      .find(selector => focused?.matches(selector));
    const caret = focusSelector && typeof focused.selectionStart === 'number'
      ? [focused.selectionStart, focused.selectionEnd] : null;
    const version = selectVersion(state.history, state.view.selectedRound);
    const reason = state.deployment.status === 'verified' ? version.reason
      : state.deployment.reason === 'checking-deployment' ? 'Checking deployment…' : 'Changeme is read-only.';
    const nextFrameKey = version.selection ? `${version.round}:${version.selection.cid}` : reason;
    if (nextFrameKey !== frameKey) {
      frameKey = nextFrameKey;
      if (version.selection) frame.show(version.selection);
      else frame.clear(reason);
    }
    view.render({ ...state, view: { ...state.view, selectedRound: version.round } });
    select('[data-version]').textContent = version.label;
    actionButton('previous').disabled = version.previousRound === null;
    actionButton('next').disabled = version.nextRound === null;
    actionButton('chat').setAttribute('aria-expanded', String(state.view.chatOpen));
    const panel = select('[data-chat-panel]');
    const composer = select('.composer');
    const message = select('[data-message]');
    const account = state.account;
    const round = state.snapshot && deriveRound(state.snapshot, {
      account: account.status === 'connected' ? account.address : null,
    });
    const amount = due => `${formatIMD(due)} IMD`;
    const authenticated = state.proof.status === 'verified';
    const available = quote => quote?.price > 0n && (!quote.requiresProof || authenticated);
    const eligible = canPrepare();
    for (const [name, quote, label] of [['add', round?.quotes.add, 'add'], ['build', round?.quotes.push, 'build now']]) {
      const control = actionButton(name);
      control.textContent = `${label} · ${quote?.price > 0n ? amount(quote.due) : 'unavailable'}`;
      control.disabled = !eligible || !round?.canAdd || !available(quote);
    }
    message.disabled = !ready() || round?.phase !== 'collecting' || round.submitted || busy() || review();
    actionButton('connect').disabled = busy() || (!ready() && !account.address);
    if (actionButton('switch')) {
      actionButton('switch').disabled = !ready() || busy();
      actionButton('connect').textContent = 'disconnect';
    }
    const parent = select('[data-retry-parent]');
    if (parent) {
      const retry = actionButton('retry');
      const update = () => {
        let valid = true;
        try { retryParentBytes(parent.value); } catch { valid = false; }
        const price = parent.value ? state.snapshot.prices.continue : round.quotes.retry?.price;
        retry.disabled = !eligible || !valid || !(price > 0n);
        retry.textContent = price > 0n ? `retry · ${amount(price)}` : 'retry';
      };
      parent.disabled = !eligible;
      parent.addEventListener('input', update);
      update();
      const skip = actionButton('skip');
      skip.disabled = !eligible || !round.canSkip;
      if (!round.canSkip && round.skipAt !== null) {
        skip.textContent = `skip (in ${round.skipAt - state.snapshot.block.timestamp}s at last block)`;
      }
    }
    message.addEventListener('input', () => message.setCustomValidity(''));

    if (stale) paragraph(panel, 'Chain data is stale. Writes are disabled until refreshed.');
    if (notice) paragraph(panel, notice.message);
    if (account.error) paragraph(panel, account.error.message);
    if (round?.submitted && round.phase === 'collecting') paragraph(panel, 'This wallet already sent a wish in this round.');
    if (round?.timedOut && !round.canSkip) paragraph(panel, 'A late result can still arrive until retry or skip.');
    if (state.proof.status === 'loading') paragraph(panel, 'Checking the latest build proof…');
    if (state.proof.status === 'unavailable') paragraph(panel, 'Latest build proof unavailable. Continuation requires authenticated result bytes.');
    if (account.status === 'connected' && account.balance !== null) {
      paragraph(panel, `Balance ${amount(account.balance)} · allowance ${amount(account.allowance)}`);
    }
    const providers = wallet?.providers() ?? [];
    if (ready() && !account.address && providers.length > 1) {
      const label = document.createElement('label');
      label.textContent = 'Wallet ';
      const picker = document.createElement('select');
      picker.dataset.walletChoice = '';
      for (const [id, name] of [['', 'Choose wallet'], ...providers.map(choice => [choice.id, choice.name])]) {
        const option = document.createElement('option');
        option.value = id;
        option.textContent = name;
        picker.append(option);
      }
      picker.value = selectedProvider;
      picker.disabled = busy();
      picker.addEventListener('change', () => { selectedProvider = picker.value; render(); });
      label.append(picker);
      composer.append(label);
      actionButton('connect').disabled ||= !picker.value;
    }

    const controls = document.createElement('div');
    controls.className = 'state-actions';
    panel.append(controls);
    button(controls, 'refresh', refreshLatest);
    if (round?.recovery.canRecover) {
      button(controls, 'recover build', () => prepare({ kind: 'recoverProof' }), !eligible || !available(round.quotes.recoverProof));
    }
    if (state.snapshot?.lastSuccessfulRound > state.snapshot?.lastVersionRound) {
      button(controls, 'save version', () => prepare({ kind: 'save' }), !eligible);
    }
    if (account.allowance > 0n) {
      button(controls, 'clear allowance', () => prepare({ kind: 'clearAllowance' }), !eligible);
    }
    const { quote, approvalHash, transactionHash, mainGasEstimate } = state.action;
    if (review() && quote) {
      const summary = document.createElement('section');
      summary.setAttribute('aria-label', 'Review wallet action');
      paragraph(summary, `Round ${quote.round} · ${quote.intent.kind} · ${amount(quote.due)} due · ${quote.ordersBuild ? 'orders a build' : 'no build order'}`);
      if (quote.intent.message !== undefined) paragraph(summary, `Wish “${quote.intent.message}”`);
      if (quote.intent.parent) paragraph(summary, `Retry job ${quote.intent.parent}`);
      paragraph(summary, `Balance ${amount(quote.balance)} · allowance ${amount(quote.allowance)} · spender ${quote.address}`).classList.add('bubble');
      paragraph(summary, quote.gasEstimateIncomplete
        ? `Approval estimate ${quote.approvalGasEstimate} gas. Main call estimated after approval.`
        : `Estimated gas units ${quote.gasEstimate}.`);
      paragraph(summary, 'Your wallet shows the network fee. Chain state can change before inclusion.');
      const actions = document.createElement('div');
      actions.className = 'state-actions';
      summary.append(actions);
      button(actions, 'confirm', () => confirm(quote.id), !writable() || busy()).dataset.confirm = '';
      button(actions, 'cancel', cancel);
      composer.before(summary);
    }
    if (mainGasEstimate != null && !review()) paragraph(panel, `Main call estimate ${mainGasEstimate} gas.`);
    const status = document.createElement('div');
    status.className = 'messages';
    if (approvalHash) paragraph(status, `Approval transaction ${approvalHash}`).classList.add('bubble');
    if (transactionHash) paragraph(status, `Action transaction ${transactionHash}`).classList.add('bubble');
    if (status.childElementCount) panel.append(status);

    panel.scrollTop = scrollTop;
    const replacement = focusSelector && state.view.chatOpen && select(focusSelector);
    if (replacement && replacement !== focused && !replacement.disabled) {
      replacement.focus({ preventScroll: true });
      if (caret) replacement.setSelectionRange(...caret);
    }
  }

  function updateProof(binding) {
    if (proofRequest?.key === bindingKey(binding) &&
        ['loading', 'verified'].includes(state.proof.status)) return;
    proofRequest?.controller.abort();
    proofRequest = null;
    state.proof = createShellState().proof;
    if (!binding) return;
    const pending = { key: bindingKey(binding), controller: new AbortController() };
    proofRequest = pending;
    state.proof = { ...state.proof, status: 'loading', binding };
    proofClient.load(binding, { signal: pending.controller.signal }).then(proof => {
      if (proofRequest !== pending || life.signal.aborted) return;
      state.proof = proof;
      render();
    });
  }

  async function open() {
    const deployment = await loadDeployment({
      origin: window.location.origin, fetch: fetchImpl, request,
      signal: AbortSignal.any([life.signal, AbortSignal.timeout(25000)]),
    });
    if (life.signal.aborted) return;
    state.deployment = deployment;
    if (deployment.status !== 'verified') {
      notice = { message: deployment.reason === 'deployment-missing'
        ? 'No deployment has been configured.' : `Deployment unavailable (${deployment.reason}).` };
      render();
      return;
    }
    reader = createReader({ deployment, request, confirmations: 0n });
    proofClient = createProofClient({ reader, fetch: createProofFetch(base, fetchImpl, life.signal) });
    sync = createSync({
      reader,
      onUpdate(update) {
        stale = false;
        notice = null;
        state.snapshot = update.snapshot;
        state.history = update.history;
        state.account = update.funds ? { ...walletAccount, ...update.funds } : walletAccount;
        updateProof(update.snapshot.lastSuccess);
        render();
      },
      onError(error) {
        stale = true;
        notice = error;
        if (review()) wallet.cancel();
        render();
      },
    });
    wallet = createWallet({
      reader, proofClient, target: window,
      getState: () => stale ? null : state,
      onState(update) {
        if (update.account) {
          const account = walletAccount = update.account;
          state.account = account;
          const address = account.status === 'connected' ? account.address : null;
          if (sync.account !== address) void sync.setAccount(address);
        }
        if (update.action) state.action = update.action;
        render();
      },
    });
    await sync.refresh();
  }

  function refresh() {
    if (life.signal.aborted || refreshJob) return refreshJob;
    refreshJob = (sync ? sync.refresh() : open()).catch(error => {
      if (life.signal.aborted) return;
      stale = true;
      notice = toNotice(error);
      render();
    }).finally(() => { refreshJob = null; });
    return refreshJob;
  }

  async function refreshLatest() {
    // A read already in flight may have pinned a block before the user's request.
    if (refreshJob) await refreshJob;
    return refresh();
  }

  async function operate(run, refreshAfter = false) {
    if (busy() || life.signal.aborted) return;
    operation = true;
    notice = null;
    render();
    try {
      await run();
    } catch (error) {
      if (!state.action.error) notice = toNotice(error);
    } finally {
      if (refreshAfter) await refreshLatest();
      operation = false;
      render();
    }
  }

  function prepare(intent) {
    if (canPrepare()) void operate(() => wallet.prepare(intent));
  }

  function confirm(id) {
    if (!writable() || !review() || state.action.quote?.id !== id) return;
    void operate(async () => {
      const result = await wallet.execute(id);
      if (result.status !== 'confirmed') return;
      if (result.kind === 'add' && select('[data-message]').value === result.quote.intent.message) {
        select('[data-message]').value = '';
      }
      if (result.kind === 'retry') {
        const parent = select('[data-retry-parent]');
        if (parent?.value === result.quote.intent.parent) parent.value = '';
      }
    }, true);
  }

  function cancel() {
    if (review() && !busy()) wallet.cancel();
  }

  const handlers = {
    CONNECT() {
      if (!walletGesture) return;
      if (state.account.status === 'wrong-chain') {
        if (!busy()) wallet.disconnect();
        return;
      }
      if (!ready()) return;
      void operate(() => {
        if (selectedProvider) wallet.selectProvider(selectedProvider);
        return wallet.connect();
      }, true);
    },
    SWITCH_CHAIN() { if (walletGesture && ready()) void operate(() => wallet.switchChain(), true); },
    DISCONNECT() { if (walletGesture && !busy()) wallet?.disconnect(); },
    ADD(detail) {
      if (validateMessage(detail?.message).valid && typeof detail.push === 'boolean') {
        prepare({ kind: 'add', message: detail.message, push: detail.push });
      }
    },
    RETRY(detail) { if (typeof detail?.parent === 'string') prepare({ kind: 'retry', parent: detail.parent }); },
    SKIP() { prepare({ kind: 'skip' }); },
    RECOVER_PROOF() { prepare({ kind: 'recoverProof' }); },
    SAVE() { prepare({ kind: 'save' }); },
    CLEAR_ALLOWANCE() { prepare({ kind: 'clearAllowance' }); },
    CANCEL: cancel,
    SELECT_VERSION(detail) {
      if (!state.history.entries.some(entry => entry.round === detail?.round)) return;
      state.view.selectedRound = detail.round;
      render();
    },
    CHAT(detail) {
      if (typeof detail?.open !== 'boolean') return;
      state.view.chatOpen = detail.open;
      render();
      (detail.open ? actionButton('close-chat') : actionButton('chat')).focus();
    },
    REFRESH: refreshLatest,
  };
  root.addEventListener('click', event => {
    walletGesture = event.isTrusted && Boolean(event.target.closest?.('[data-action="connect"], [data-action="switch"]'));
  }, { ...options, capture: true });
  root.addEventListener('click', () => { walletGesture = false; }, options);
  for (const [key, handler] of Object.entries(handlers)) {
    root.addEventListener(UI_EVENTS[key], event => { if (event.target === root) handler(event.detail); }, options);
  }
  window.addEventListener('eip6963:announceProvider', () => queueMicrotask(render), options);
  window.addEventListener('focus', refresh, options);
  document.addEventListener('visibilitychange', () => { if (!document.hidden) refresh(); }, options);
  function destroy() {
    life.abort();
    clearInterval(timer);
    proofRequest?.controller.abort();
    wallet?.destroy();
    sync?.destroy();
    proofClient?.destroy();
    reader?.destroy();
    frame.destroy();
    view.destroy();
    stylesheet.remove();
  }
  window.addEventListener('pagehide', event => { if (!event.persisted) destroy(); }, options);
  window.addEventListener('pageshow', event => { if (event.persisted) refresh(); }, options);
  timer = setInterval(() => { if (!document.hidden && sync) refresh(); }, 12000);
  render();
  void refresh();
  return { destroy };
}

const root = globalThis.document?.querySelector('[data-changeme-shell]');
if (root) mountShell(root);
