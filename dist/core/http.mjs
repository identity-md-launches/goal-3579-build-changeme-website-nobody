// Enforce a decoded entity limit while reading, including compressed/chunked responses.
export async function readBoundedBytes(response, maxBytes, signal) {
  if (!Number.isSafeInteger(maxBytes) || maxBytes < 0) throw new TypeError('Invalid response limit');
  const declared = response.headers?.get('content-length');
  if (declared !== null && declared !== undefined && (!/^[0-9]+$/.test(declared) || BigInt(declared) > BigInt(maxBytes))) {
    await response.body?.cancel();
    throw new RangeError('Response exceeds limit or has invalid length');
  }
  if (!response.body?.getReader) throw new TypeError('Readable response body required');
  const reader = response.body.getReader();
  const chunks = [];
  let length = 0;
  const abort = () => { reader.cancel().catch(() => {}); };
  signal?.addEventListener('abort', abort, { once: true });
  try {
    for (;;) {
      signal?.throwIfAborted();
      const { value, done } = await reader.read();
      signal?.throwIfAborted();
      if (done) break;
      if (!(value instanceof Uint8Array)) throw new TypeError('Expected response bytes');
      length += value.length;
      if (length > maxBytes) throw new RangeError('Response exceeds limit');
      chunks.push(value.slice());
    }
    const bytes = new Uint8Array(length);
    let offset = 0;
    for (const chunk of chunks) { bytes.set(chunk, offset); offset += chunk.length; }
    return bytes;
  } catch (error) {
    await reader.cancel().catch(() => {});
    throw error;
  } finally {
    signal?.removeEventListener('abort', abort);
    reader.releaseLock();
  }
}
