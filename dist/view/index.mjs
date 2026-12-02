import { UI_EVENTS, emitUiEvent } from '../core/events.mjs';
import { formatIMD, validateMessage, roundState } from '../core/index.mjs';

const el = (tag, props = {}, children = []) => {
  const node = document.createElement(tag);
  for (const [key, value] of Object.entries(props)) {
    if (key === 'text') node.textContent = value;
    else if (key === 'class') node.className = value;
    else if (key === 'on') node.addEventListener(value[0], value[1]);
    else if (key === 'hidden') node.hidden = value;
    else if (key === 'value') node.value = value;
    else node.setAttribute(key, value);
  }
  node.append(...children);
  return node;
};
const text = value => document.createTextNode(String(value));
const amount = value => typeof value === 'bigint' && value > 0n ? `${formatIMD(value)} IMD` : 'unavailable';

function emit(root, type, detail = {}) { emitUiEvent(root, type, detail); }

export function createView({ root }) {
  if (!root || typeof root.querySelector !== 'function') throw new TypeError('A DOM root is required');
  let destroyed = false;
  let state = null;
  let localMessage = '';
  let localRetry = '';
  const frame = root.querySelector('[data-changeme-frame]') || el('div', {'data-changeme-frame':'', 'aria-label':'generated website'});
  const frameWrap = root.querySelector('[data-changeme-frame-wrap]') || root;
  const draft = () => root.querySelector('[data-message]');
  const retry = () => root.querySelector('[data-retry-parent]');
  const on = (node, event, fn) => node && node.addEventListener(event, fn);

  function panel() {
    const snap = state?.snapshot;
    const messages = snap?.messages || [];
    const account = state?.account || {};
    const action = state?.action || {};
    const chat = el('section', { class:'chat-panel', 'data-chat-panel':'', 'aria-labelledby':'chat-title', hidden:!state?.view?.chatOpen });
    const head = el('div', {class:'chat-head'}, [el('h2', {id:'chat-title', text:'chat'}), el('button', {type:'button', 'data-action':'close-chat', 'aria-label':'Close chat', text:'×'})]);
    const list = el('div', {class:'messages', 'aria-live':'polite'});
    if (!messages.length) list.append(el('p', {class:'status', text:'No messages yet. Leave the first wish.'}));
    for (const message of messages) list.append(el('div', {class:'bubble'}, [el('span', {class:'sender', text:message.author || 'stranger'}), text(message.message)]));
    const status = action.status && action.status !== 'idle' ? el('div', {class:`status${action.status === 'error' ? ' error':''}`, role:'status', text:action.error?.message || `action: ${action.status}`}) : null;
    const composer = el('div', {class:'composer'});
    const label = el('label', {for:'message', text:'your wish (1–80 ASCII bytes)'});
    const input = el('textarea', {id:'message', 'data-message':'', maxlength:'80', rows:'2', required:'', 'aria-describedby':'message-help'});
    input.value = localMessage || state?.view?.message || '';
    const validity = el('small', {id:'message-help', class:'price', text:'Messages are not trimmed. Allowed: a-z 0-9 space . , ! ? -'});
    const prices = snap?.prices || {};
    const add = el('button', {type:'button', 'data-action':'add', text:`add · ${amount(prices.open ? prices.open / 5n + (prices.open % 5n ? 1n : 0n) : 0n)}`});
    const build = el('button', {type:'button', 'data-action':'build', text:`build now · ${amount(prices.open ? prices.open : 0n)}`});
    const connect = el('button', {type:'button', 'data-action':'connect', text:account.status === 'connected' ? 'disconnect' : 'connect wallet'});
    const actions = el('div', {class:'composer-actions'}, [add, build, connect]);
    composer.append(label, input, validity, actions);
    if (account.status === 'wrong-chain') composer.prepend(el('div', {class:'status', text:'Switch to Ethereum mainnet to write.'}), el('button', {type:'button', 'data-action':'switch', text:'switch network'}));
    if (state?.deployment?.status !== 'verified') composer.prepend(el('div', {class:'status', text:'Read-only until the deployment is verified.'}));
    const round = snap?.round;
    if (round && state?.snapshot?.block) {
      try {
        const phase = roundState(round, state.snapshot.block.timestamp);
        if (phase.phase === 'pending') composer.prepend(el('div', {class:'status', role:'status', text:'build pending — chat is locked while strangers work'}));
        if (phase.phase === 'failed') {
          const parent = el('input', {type:'text', 'data-retry-parent':'', placeholder:'optional job id', 'aria-label':'Optional retry job ID'}); parent.value = localRetry || state.view.retryParent || '';
          const retryButton = el('button', {type:'button', 'data-action':'retry', text:'retry'});
          const skip = el('button', {type:'button', 'data-action':'skip', text:phase.canSkip ? 'skip' : 'skip (after one day)'}); skip.disabled = !phase.canSkip;
          composer.prepend(el('div', {class:'status error', role:'alert', text:'The build failed. Retry with the original or an optional job ID.'}), parent, el('div', {class:'state-actions'}, [retryButton, skip]));
        }
      } catch { /* malformed remote state is represented by the general status */ }
    }
    chat.append(head, list, status || document.createDocumentFragment(), composer);
    return chat;
  }

  function render(next) {
    if (destroyed) return;
    state = next;
    const oldInput = draft(); const oldRetry = retry();
    if (oldInput) localMessage = oldInput.value;
    if (oldRetry) localRetry = oldRetry.value;
    const wrap = root.querySelector('[data-changeme-chat]');
    if (wrap) { wrap.replaceChildren(panel()); }
    const empty = root.querySelector('[data-changeme-frame-empty]');
    const version = root.querySelector('[data-version]');
    const entries = state?.history?.entries || [];
    const selected = state?.view?.selectedRound;
    if (version) version.textContent = selected === null || selected === undefined ? 'version —' : `version ${selected.toString()}`;
    if (empty) empty.hidden = Boolean(entries.length);
    const input = draft(); if (input && oldInput === document.activeElement) { input.focus(); input.selectionStart = oldInput.selectionStart; input.selectionEnd = oldInput.selectionEnd; }
    const r = retry(); if (r && oldRetry === document.activeElement) r.focus();
  }
  function click(event) {
    const target = event.target.closest?.('[data-action]'); if (!target) return;
    const action = target.dataset.action;
    if (action === 'chat') emit(root, UI_EVENTS.CHAT, {open:true});
    else if (action === 'close-chat') emit(root, UI_EVENTS.CHAT, {open:false});
    else if (action === 'connect') emit(root, state?.account?.status === 'connected' ? UI_EVENTS.DISCONNECT : UI_EVENTS.CONNECT);
    else if (action === 'switch') emit(root, UI_EVENTS.SWITCH_CHAIN);
    else if (action === 'previous' || action === 'next') {
      const entries = state?.history?.entries || [];
      if (entries.length) {
        const current = state?.view?.selectedRound ?? entries[entries.length - 1].round;
        const index = entries.findIndex(entry => entry.round === current);
        const next = entries[Math.max(0, Math.min(entries.length - 1, index + (action === 'next' ? 1 : -1)))];
        if (next) emit(root, UI_EVENTS.SELECT_VERSION, {round:next.round});
      }
    }
    else if (action === 'add' || action === 'build') { const value = draft()?.value || ''; localMessage = value; if (!validateMessage(value).valid) { draft()?.setCustomValidity('Use 1–80 allowed ASCII bytes without trimming.'); draft()?.reportValidity?.(); return; } emit(root, UI_EVENTS.ADD, {message:value, push:action === 'build'}); }
    else if (action === 'retry') { localRetry = retry()?.value || ''; emit(root, UI_EVENTS.RETRY, {parent:localRetry}); }
    else if (action === 'skip') emit(root, UI_EVENTS.SKIP);
  }
  root.addEventListener('click', click);
  return { render, destroy() { destroyed = true; root.removeEventListener('click', click); } };
}
