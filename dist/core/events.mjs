import { deepFreeze } from './values.mjs';

// Events express user intent; the wallet component must still run every preflight check.
export const UI_EVENTS = deepFreeze({
  CONNECT: 'changeme:connect', SWITCH_CHAIN: 'changeme:switch-chain', DISCONNECT: 'changeme:disconnect',
  CONFIRM: 'changeme:confirm-action', CANCEL: 'changeme:cancel-action',
  ADD: 'changeme:add', RETRY: 'changeme:retry', SKIP: 'changeme:skip',
  RECOVER_PROOF: 'changeme:recover-proof', SAVE: 'changeme:save', CLEAR_ALLOWANCE: 'changeme:clear-allowance',
  SELECT_VERSION: 'changeme:select-version', CHAT: 'changeme:chat', REFRESH: 'changeme:refresh',
});
const names = new Set(Object.values(UI_EVENTS));
export function emitUiEvent(target, type, detail = {}) {
  if (!names.has(type)) throw new TypeError('Unknown shell UI event');
  if (!detail || Object.getPrototypeOf(detail) !== Object.prototype) throw new TypeError('Invalid event detail');
  let normalized = {};
  if (type === UI_EVENTS.CONFIRM) {
    if (typeof detail.quoteId !== 'string' || !/^0x[0-9a-f]{64}$/.test(detail.quoteId)) throw new TypeError('Invalid reviewed quote id');
    normalized = { quoteId: detail.quoteId };
  } else if (type === UI_EVENTS.ADD) {
    if (typeof detail.message !== 'string' || typeof detail.push !== 'boolean') throw new TypeError('Invalid add intent');
    normalized = { message: detail.message, push: detail.push };
  } else if (type === UI_EVENTS.RETRY) {
    if (typeof detail.parent !== 'string') throw new TypeError('Invalid retry intent');
    normalized = { parent: detail.parent };
  } else if (type === UI_EVENTS.SELECT_VERSION) {
    if (typeof detail.round !== 'bigint' || detail.round < 1n) throw new TypeError('Invalid version selection');
    normalized = { round: detail.round };
  } else if (type === UI_EVENTS.CHAT) {
    if (typeof detail.open !== 'boolean') throw new TypeError('Invalid chat intent');
    normalized = { open: detail.open };
  }
  return target.dispatchEvent(new CustomEvent(type, { detail: deepFreeze(normalized), bubbles: true, composed: false }));
}
