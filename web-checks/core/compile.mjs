// Test support only: compile the pinned Solidity inputs without a network or Foundry cache.
import { readFileSync, statSync } from 'node:fs';
import { execFileSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { fileURLToPath } from 'node:url';
import assert from 'node:assert/strict';
import { BUILD } from '../../dist/core/build-info.mjs';
export const root = fileURLToPath(new URL('../../', import.meta.url));
export const sha256 = value => createHash('sha256').update(value).digest('hex');
let compiled;
export function compileReviewed() {
  if (compiled) return compiled;
  const sources = Object.fromEntries(Object.entries(BUILD.sources).map(([path, hash]) => {
    const bytes = readFileSync(new URL('../../' + path, import.meta.url));
    assert.equal(sha256(bytes), hash, `reviewed Solidity input changed: ${path}`);
    return [path, { content: bytes.toString('utf8') }];
  }));
  const compiler = root + BUILD.compilerPath;
  assert.equal(sha256(readFileSync(compiler)), BUILD.compilerSha256, 'compiler pin');
  const settings = { ...BUILD.settings, outputSelection: { '*': { '*': ['abi', 'evm.deployedBytecode', 'evm.bytecode', 'evm.methodIdentifiers'] } } };
  const raw = execFileSync(compiler, ['--standard-json'], {
    cwd: root, input: JSON.stringify({ language: 'Solidity', sources, settings }), encoding: 'utf8',
    maxBuffer: 8 * 1024 * 1024, timeout: 60000,
  });
  const result = JSON.parse(raw);
  assert.deepEqual((result.errors || []).filter(e => e.severity === 'error'), [], 'Solidity compile errors');
  compiled = result.contracts['src/Changeme.sol'].Changeme;
  return compiled;
}
export function reviewedSourceHash() {
  const files = execFileSync('git', ['ls-tree', '-rz', '--full-tree', BUILD.trunkCommit, '--', 'src', 'lib', 'foundry.toml', 'remappings.txt', 'tools/solc'], { cwd: root })
    .toString().split('\0').filter(Boolean).map(s => {
      const [header, path] = s.split('\t');
      return { path, mode: header.split(' ')[0] };
    }).sort((a, b) => Buffer.compare(Buffer.from(a.path), Buffer.from(b.path)));
  const hash = createHash('sha256').update('changeme-source-v1\0');
  for (const { path, mode } of files) {
    assert.equal((statSync(root + path).mode & 0o111) ? '100755' : '100644', mode, `mode ${path}`);
    hash.update(Buffer.concat([Buffer.from(path + '\0' + mode + '\0'), createHash('sha256').update(readFileSync(root + path)).digest()]));
  }
  return hash.digest('hex');
}
