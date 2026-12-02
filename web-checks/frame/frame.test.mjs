import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import { FRAME_POLICY, LIVE_SITE_URL } from '../../dist/core/constants.mjs';
import {
  createFrame, FRAME_SRC_DIRECTIVE, isCanonicalCid, resolveFrameUrl,
  selectVersion, validateFrameUrl,
} from '../../dist/frame/index.mjs';

function cidFromBytes(hex) {
  const bits = [...Buffer.from(hex, 'hex')].map(byte => byte.toString(2).padStart(8, '0')).join('');
  return 'b' + bits.match(/.{1,5}/g).map(group =>
    'abcdefghijklmnopqrstuvwxyz234567'[parseInt(group.padEnd(5, '0'), 2)]).join('');
}

const cid = cidFromBytes('01701220' + 'ab'.repeat(32));
const secondCid = cidFromBytes('01701e20' + 'cd'.repeat(32));
const saved = { kind: 'saved', round: 3n, cid };
const expected = `https://imd-ipfs.xyz/ipfs/${cid}/`;

test('CID validation matches the four canonical contract encodings', () => {
  for (const [prefix, size] of [['01701220', 32], ['01701340', 64], ['01701e20', 32], ['0170a0e40220', 32]]) {
    assert.equal(isCanonicalCid(cidFromBytes(prefix + 'ab'.repeat(size))), true);
    assert.equal(isCanonicalCid(cidFromBytes(prefix + 'ab'.repeat(size - 1))), false);
    assert.equal(isCanonicalCid(cidFromBytes(prefix + 'ab'.repeat(size + 1))), false);
  }
  for (const invalid of [cid.toUpperCase(), cid + '=', cid + 'a', cid.slice(0, -1) + 'r',
    cidFromBytes('01551220' + 'ab'.repeat(32)),
    cidFromBytes('0170920020' + 'ab'.repeat(32)),
    cidFromBytes('01700020' + 'ab'.repeat(32))]) {
    assert.equal(isCanonicalCid(invalid), false, invalid);
  }
});

test('destination validation checks raw canonical strings', () => {
  assert.equal(resolveFrameUrl(saved), expected);
  assert.equal(resolveFrameUrl({ kind: 'live' }), LIVE_SITE_URL);
  assert.equal(validateFrameUrl(expected), true);
  assert.equal(validateFrameUrl(LIVE_SITE_URL), true);
  assert.equal(FRAME_SRC_DIRECTIVE, 'frame-src https://made-by-chat.imd.site https://imd-ipfs.xyz');

  for (const invalid of [
    expected.replace('https:', 'http:'), expected.slice(6), expected.slice(0, -1),
    expected.replace('imd-ipfs.xyz', 'imd-ipfs.xyz:443'),
    expected.replace('imd-ipfs.xyz', 'user@imd-ipfs.xyz'),
    expected.replace('imd-ipfs.xyz', 'imd-ipfs.xyz.evil.test'),
    expected.replace('imd-ipfs.xyz', 'imd-ipfs.xyz.'),
    expected.replace('imd-ipfs.xyz', 'imd-ipf%73.xyz'),
    expected.replace('imd-ipfs.xyz', 'IMD-IPFS.XYZ'),
    expected.replace('/ipfs/', '/ipfs//'), expected.replace('/ipfs/', '/ipfs/./'),
    expected.replace('/ipfs/', '/discard/../ipfs/'), expected.replace('/ipfs/', '/%69pfs/'),
    expected.replace(cid, '%62' + cid.slice(1)), expected + 'result.json',
    expected + '?', expected + '#', expected + '\n', ' ' + expected,
    LIVE_SITE_URL + 'index.html', LIVE_SITE_URL.replace('.site/', '.site:443/'),
    new URL(expected), null,
  ]) assert.equal(validateFrameUrl(invalid), false, String(invalid));

  for (const selection of [null, { ...saved, cid: null }, { ...saved, cid: expected },
    { ...saved, round: 0n }, { ...saved, round: 3 }, { kind: 'url', url: expected }]) {
    assert.throws(() => resolveFrameUrl(selection), TypeError);
  }
});

test('version ordinals count successes, preserve selected round and never substitute live', () => {
  const entries = [{ round: 3n, cid }, { round: 9n, cid: null }];
  assert.equal(selectVersion({ entries: [] }).label, 'no version yet');
  assert.deepEqual(selectVersion({ entries }), {
    round: 9n, ordinal: 2, count: 2, label: 'version 2 of 2',
    previousRound: 3n, nextRound: null, selection: null,
    reason: 'Historical snapshot unavailable for this round.',
  });
  const refreshed = { entries: [...entries, { round: 17n, cid: secondCid }] };
  assert.deepEqual(selectVersion(refreshed, 3n), {
    round: 3n, ordinal: 1, count: 3, label: 'version 1 of 3',
    previousRound: null, nextRound: 9n, selection: saved, reason: null,
  });
  assert.equal(selectVersion(refreshed, 9n).nextRound, 17n);
  assert.equal(selectVersion(refreshed).round, 17n);
  const missing = selectVersion({ entries: refreshed.entries.slice(1) }, 3n);
  assert.equal(missing.round, 3n);
  assert.equal(missing.selection, null);
  assert.equal(missing.ordinal, null);
  assert.equal(selectVersion({ entries: [{ round: 1n, cid: expected }] }).selection, null);
});

class Element extends EventTarget {
  children = [];
  attributes = new Map();
  textContent = '';
  constructor(tag, document) {
    super();
    this.tag = tag;
    this.ownerDocument = document;
  }
  append(...children) {
    for (const child of children) child.parent = this;
    this.children.push(...children);
  }
  prepend(child) {
    child.parent = this;
    this.children.unshift(child);
  }
  remove() {
    if (this.parent) this.parent.children = this.parent.children.filter(child => child !== this);
    this.parent = null;
  }
  setAttribute(name, value) { this.attributes.set(name, value); }
  removeAttribute(name) { this.attributes.delete(name); }
  set href(value) { this.setAttribute('href', value); }
}

test('DOM contract confines the child and exposes a separate same-tab exit', t => {
  const document = { createElement: tag => new Element(tag, document) };
  const container = document.createElement('main');
  const statuses = [];
  const controller = createFrame({ container, onStatus: status => statuses.push(status) });
  t.after(() => controller.destroy());
  const [region] = container.children;
  const [message, exit] = region.children;
  assert.equal(statuses.at(-1).status, 'empty');
  assert.equal(exit.hidden, true);

  controller.show(saved);
  const [frame] = region.children;
  assert.equal(frame.tag, 'iframe');
  assert.equal(frame.title, 'Generated page, saved version');
  assert.deepEqual(Object.fromEntries(frame.attributes), {
    sandbox: 'allow-scripts', referrerpolicy: 'no-referrer', allow: FRAME_POLICY.allow, src: expected,
  });
  assert.equal(exit.target, '_self');
  assert.equal(exit.attributes.get('href'), expected);
  assert.equal(exit.hidden, false);
  assert.equal(exit.dispatchEvent(new Event('click', { cancelable: true })), false);

  controller.show(saved);
  assert.equal(region.children[0], frame);
  assert.equal(statuses.at(-1).status, 'loading');
  frame.dispatchEvent(new Event('load'));
  assert.equal(statuses.at(-1).status, 'loaded');
  assert.match(message.textContent, /could not be verified/);

  controller.show({ kind: 'live' });
  const [live] = region.children;
  assert.equal(exit.textContent, 'Open moving live alias');
  assert.equal(exit.attributes.get('href'), LIVE_SITE_URL);
  frame.dispatchEvent(new Event('error'));
  assert.equal(statuses.at(-1).status, 'loading');
  live.dispatchEvent(new Event('error'));
  assert.equal(statuses.at(-1).status, 'error');
  assert.equal(exit.hidden, true);
  assert.equal(exit.attributes.has('href'), false);

  controller.show({ ...saved, cid: 'invalid' });
  assert.deepEqual(region.children, [message, exit]);
  assert.equal(statuses.at(-1).status, 'blocked');
  controller.clear('Historical snapshot unavailable.');
  assert.equal(message.textContent, 'Historical snapshot unavailable.');
  controller.destroy();
  controller.show(saved);
  assert.deepEqual(container.children, []);
});

test('the frame stylesheet targets its own container and generated child', () => {
  const css = readFileSync(new URL('../../dist/frame/frame.css', import.meta.url), 'utf8');
  assert.match(css, /\.changeme-frame\s*\{[^}]*block-size: 100%/);
  assert.match(css, /\.changeme-generated-page\s*\{[^}]*flex: 1 1 0/);
});
