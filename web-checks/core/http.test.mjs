import test from 'node:test';
import assert from 'node:assert/strict';
import { readBoundedBytes, bytesToHex } from '../../dist/core/index.mjs';

function stream(chunks, onCancel = () => {}) {
  return new ReadableStream({ start(c) { for (const part of chunks) c.enqueue(Uint8Array.from(part)); c.close(); }, cancel: onCancel });
}
test('streamed response limits apply to bytes and ignore a falsely small header', async () => {
  const r = new Response(stream([[0, 1], [2, 255]]));
  assert.equal(bytesToHex(await readBoundedBytes(r, 4)), '0x000102ff');
  await assert.rejects(readBoundedBytes(new Response(stream([[1, 2], [3, 4]]), { headers: { 'content-length': '1' } }), 3), RangeError);
  assert.equal((await readBoundedBytes(new Response(''), 0)).length, 0);
});
test('oversized declarations and bodies cancel the reader', async () => {
  let cancelled = false;
  const body = new ReadableStream({ pull(c) { c.enqueue(Uint8Array.of(1, 2, 3, 4)); }, cancel() { cancelled = true; } });
  await assert.rejects(readBoundedBytes(new Response(body), 3), RangeError);
  assert.equal(cancelled, true);
  for (const contentLength of ['100', '-1', 'invalid']) {
    await assert.rejects(readBoundedBytes(new Response('a', { headers: { 'content-length': contentLength } }), 3), RangeError);
  }
  await assert.rejects(readBoundedBytes(new Response('a'), -1), TypeError);
  await assert.rejects(readBoundedBytes({ body: null, headers: new Headers() }, 3), TypeError);
});
test('aborting a pending body read cancels immediately and preserves the abort', async () => {
  const controller = new AbortController();
  let cancelled = false;
  const body = new ReadableStream({ cancel() { cancelled = true; } });
  const pending = readBoundedBytes(new Response(body), 10, controller.signal);
  controller.abort(new Error('test abort'));
  await assert.rejects(pending, /test abort/);
  assert.equal(cancelled, true);
});
