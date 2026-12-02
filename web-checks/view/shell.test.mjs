import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { fileURLToPath } from 'node:url';
import path from 'node:path';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../..');
const read = name => readFile(path.join(root, name), 'utf8');

test('outer shell has the required local entry point and confined frame policy', async () => {
  const html = await read('dist/index.html');
  assert.match(html, /src="\.\/app\.mjs"/);
  assert.match(html, /frame-src https:\/\/made-by-chat\.imd\.site https:\/\/imd-ipfs\.xyz/);
  assert.match(html, /base-uri 'none'/);
  assert.match(html, /data-changeme-frame/);
  assert.match(html, /data-changeme-chat/);
});

test('view module uses the shared intent API and safe text rendering', async () => {
  const source = await read('dist/view/index.mjs');
  assert.match(source, /createView/);
  assert.match(source, /emitUiEvent/);
  assert.match(source, /validateMessage/);
  assert.match(source, /textContent/);
  assert.doesNotMatch(source, /innerHTML/);
  assert.match(source, /retry/);
  assert.match(source, /skip/);
  assert.match(source, /build now/);
});

test('shell styling preserves the fivewords accent and keyboard focus', async () => {
  const css = await read('dist/assets/shell.css');
  assert.match(css, /#BFE3FF/);
  assert.match(css, /:focus-visible/);
  assert.match(css, /prefers-reduced-motion/); // checked below as a required accessibility hook
});
