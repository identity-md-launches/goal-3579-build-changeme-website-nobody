import { FRAME_POLICY } from '../core/constants.mjs';
import { resolveFrameUrl } from './urls.mjs';

export { FRAME_SRC_DIRECTIVE, isCanonicalCid, resolveFrameUrl, validateFrameUrl } from './urls.mjs';
export { selectVersion } from './history.mjs';

const LOAD_DEADLINE = 15000;

export function createFrame({ container, onStatus = () => {} }) {
  const document = container.ownerDocument;
  const region = document.createElement('div');
  region.className = 'changeme-frame';
  const message = document.createElement('p');
  message.setAttribute('role', 'status');
  const exit = document.createElement('a');
  exit.target = '_self';
  exit.referrerPolicy = FRAME_POLICY.referrerPolicy;
  exit.rel = 'noreferrer';
  exit.hidden = true;
  const guardExit = (event) => {
    if (!event.isTrusted || event.button !== 0 ||
        event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) {
      event.preventDefault();
    }
  };
  exit.addEventListener('click', guardExit);
  exit.addEventListener('auxclick', guardExit);
  region.append(message, exit);
  container.append(region);

  let active = null;
  let timer;
  let current;
  let destroyed = false;

  function report(status, url, reason) {
    current = { status, url, reason };
    message.textContent = reason ?? '';
    onStatus({ ...current });
  }

  function reset() {
    clearTimeout(timer);
    active?.remove();
    active = null;
    exit.hidden = true;
    exit.removeAttribute('href');
  }

  function clear(reason = 'No successful version yet.') {
    if (destroyed) return;
    reset();
    report('empty', null, reason);
  }

  function show(selection) {
    if (destroyed) return;
    let url;
    try {
      url = resolveFrameUrl(selection);
    } catch {
      reset();
      report('blocked', null, 'The generated-page destination is invalid.');
      return;
    }
    if (active && current.url === url) return;

    reset();
    const frame = document.createElement('iframe');
    const live = selection.kind === 'live';
    frame.title = live ? 'Generated page, moving live alias' : 'Generated page, saved version';
    frame.className = 'changeme-generated-page';
    frame.setAttribute('sandbox', FRAME_POLICY.sandbox);
    frame.setAttribute('referrerpolicy', FRAME_POLICY.referrerPolicy);
    frame.setAttribute('allow', FRAME_POLICY.allow);
    frame.setAttribute('src', url);
    active = frame;
    const fail = (reason) => {
      if (active !== frame) return;
      reset();
      report('error', url, reason);
    };
    frame.addEventListener('error', () => fail('The generated page could not be loaded.'));
    frame.addEventListener('load', () => {
      if (active !== frame) return;
      clearTimeout(timer);
      report('loaded', url, 'Frame load ended. Availability and final URL could not be verified.');
    }, { once: true });

    exit.href = url;
    exit.textContent = live ? 'Open moving live alias' : 'Open saved publication';
    exit.hidden = false;
    const loadingReason = live ? 'Loading moving live alias…' : 'Loading saved publication…';
    timer = setTimeout(() => fail('The generated page did not respond in time.'), LOAD_DEADLINE);
    region.prepend(frame);
    report('loading', url, loadingReason);
  }

  function destroy() {
    if (destroyed) return;
    destroyed = true;
    reset();
    region.remove();
  }

  clear();
  return { show, clear, destroy };
}
