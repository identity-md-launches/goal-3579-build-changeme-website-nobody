#!/usr/bin/env node
// Synthetic fixtures live only in test/scratch. Real audit evidence is never edited.
import assert from 'node:assert/strict';
import { mkdirSync, mkdtempSync, readFileSync, writeFileSync, cpSync, rmSync } from 'node:fs';
import { createHash } from 'node:crypto';
import { spawnSync } from 'node:child_process';
import path from 'node:path';
import { evaluate } from '../../tools/check-release.mjs';

const root = process.cwd();
const sha = b => createHash('sha256').update(b).digest('hex');
const historical = JSON.parse(readFileSync('audit/final/findings.json'));
const finalPath = 'audit/e4/final/findings.json';
const bodyPath = 'audit/e4/final/body-rechecks.json';
mkdirSync('test/scratch', { recursive: true });
const scratch = mkdtempSync('test/scratch/release-gate-');
const fixture = path.resolve(scratch);
const put = (name, value) => {
    mkdirSync(path.dirname(path.join(fixture, name)), { recursive: true });
    writeFileSync(path.join(fixture, name), typeof value === 'string' ? value : JSON.stringify(value));
};
const get = name => JSON.parse(readFileSync(path.join(fixture, name)));
const update = (name, fn) => { const value = get(name); fn(value); put(name, value); };
const blob = Buffer.from('// synthetic reviewed source\n');
const sourceHash = createHash('sha256').update('changeme-source-v1\0')
    .update(Buffer.concat([Buffer.from('src/Example.sol\0' + '100644\0'), createHash('sha256').update(blob).digest()])).digest('hex');
let behavior;
function reset() {
    rmSync(fixture, { recursive: true, force: true });
    mkdirSync(fixture, { recursive: true });
    behavior = {};
    put('src/Example.sol', blob.toString());
    put(finalPath, { reviewedCommit: 'a'.repeat(40), sourceHash, reviewer: 'Synthetic independent reviewer', independent: true,
        releaseReady: true, predeploymentReady: true, firstPaidRoundVerified: true,
        findings: historical.findings.map(f => ({ ...f, status: 'resolved' })) });
    put('audit/e4/final/REPORT.md', `Synthetic independence statement ${sourceHash} ${'a'.repeat(40)}`);
    put('audit/final/findings.json', historical);
    put('audit/e4/site/acceptance.json', { status: 'resolved', cases: [{ id: 'SITE-fixture', status: 'passed' }] });
    cpSync('audit/e4/publication-repair/evidence', path.join(fixture, 'audit/e4/publication-repair/evidence'), { recursive: true });
    const receipts = JSON.parse(readFileSync(bodyPath));
    for (const r of receipts.checks) {
        const response = JSON.parse(r.responseText); response.blockers = [];
        r.responseText = JSON.stringify(response); r.responseSha256 = sha(r.responseText);
    }
    put(bodyPath, receipts);
    put('test/rules/RULES.md', '| Rule | Test | Result |\n| --- | --- | --- |\n| example | `test_Example` | Pass. |\n');
    for (const suite of ['rules-add', 'rules-callbacks', 'rules-hostile', 'rules-recovery'])
        put(`test/${suite}/RULES.md`, '| Rule | Test |\n| --- | --- |\n| example | `test_Example` |\n');
    put('test/rules/Example.t.sol', 'function test_Example() public {}');
    put('dist/index.html', '<!doctype html><title>Synthetic only</title>');
    put('out/Changeme.sol/Changeme.json', { abi: [], bytecode: { object: '0x01' }, deployedBytecode: { object: '0x02' } });
    put('docs/ABI.json', []);
    put('script/Deploy.s.sol', 'new Changeme();');
}
function run(command, args) {
    if (command === 'node') {
        if (behavior.auditFailure) throw new Error('synthetic audit validation failure');
        return '';
    }
    if (command === 'sh') {
        const stdout = behavior.output ?? '[PASS] test/rules/Example.t.sol:Example :: test_Example()\nforge-test: 1 passed, 0 failed, 0 skipped';
        if (behavior.testExit) throw Object.assign(new Error('synthetic runner failure'), { stdout, status: behavior.testExit });
        return stdout;
    }
    assert.equal(command, 'git');
    switch (args[0]) {
        case 'rev-parse': return 'b'.repeat(40);
        case 'merge-base': if (behavior.diverged) throw new Error('diverged'); return '';
        case 'status': return behavior.dirty && args.includes(behavior.dirty) ? ' M synthetic' : '';
        case 'diff': return behavior.changedTests && args.includes('test') ? 'test/changed' : behavior.changedEvidence ? 'audit/e4/final/findings.json' : '';
        case 'ls-files': return behavior.untracked ? 'src/Extra.sol' : '';
        case 'ls-tree': return Buffer.from(`100644 blob ${'c'.repeat(40)}\tsrc/Example.sol\0`);
        case 'cat-file': return blob;
        default: throw new Error(`unexpected git operation ${args[0]}`);
    }
}
let count = 0;
function test(name, mutate, expected, needle) {
    reset(); mutate();
    const result = evaluate({ root: fixture, run, strict: true });
    assert.equal(result.exitCode, expected, `${name}: ${JSON.stringify(result.report)}`);
    assert.equal(result.report.releaseReady, expected === 0, name);
    if (needle) assert.match(JSON.stringify(result.report), needle, name);
    count++; console.log(`PASS ${name}`);
}
try {
    test('complete synthetic evidence is ready', () => {}, 0);
    test('every severity blocks while open', () => update(finalPath, f => { f.findings[0].status = 'open'; f.findings[0].severity = 'Informational'; }), 1, /not resolved/);
    test('contradictory unresolved list', () => update(finalPath, f => { f.unresolved = ['missing']; }), 1, /contradicts/);
    test('missing historical finding', () => update(finalPath, f => { f.findings.pop(); }), 1, /historical finding/);
    test('false final verdict', () => update(finalPath, f => { f.releaseReady = false; }), 1, /releaseReady is not true/);
    test('missing final verdict', () => update(finalPath, f => { delete f.predeploymentReady; }), 1, /predeploymentReady/);
    test('unverified paid milestone', () => update(finalPath, f => { f.firstPaidRoundVerified = false; }), 1, /firstPaidRoundVerified/);
    test('unverified requirement', () => update(finalPath, f => { f.unverifiedRequirements = ['required evidence']; }), 1, /unverified requirement/);
    test('source mismatch', () => update(finalPath, f => { f.sourceHash = '0'.repeat(64); }), 1, /does not match/);
    test('checkout byte mismatch', () => put('src/Example.sol', 'changed'), 1, /checkout content/);
    test('index or tracked source change', () => { behavior.dirty = 'src'; }, 1, /unreviewed source/);
    test('untracked or ignored source', () => { behavior.untracked = true; }, 1, /unreviewed source/);
    test('unreviewed evidence edit', () => { behavior.changedEvidence = true; }, 1, /pinned audit evidence/);
    test('dirty evidence', () => { behavior.dirty = 'audit/e4/final'; }, 1, /working-tree audit/);
    test('unreviewed test changes', () => { behavior.changedTests = true; }, 1, /contract tests/);
    test('missing required rule table', () => rmSync(path.join(fixture, 'test/rules-add/RULES.md')), 1, /missing required rule table/);
    test('empty required rule table', () => put('test/rules-add/RULES.md', ''), 1, /empty rule table/);
    test('skipped rule row', () => put('test/rules/RULES.md', '| Rule | Test | Result |\n|---|---|---|\n| x | `test_Example` | Skipped |'), 1, /not passing/);
    test('divergent review', () => { behavior.diverged = true; }, 1, /not an ancestor/);
    test('missing review', () => rmSync(path.join(fixture, finalPath)), 2, /missing/);
    test('malformed review', () => put(finalPath, '{'), 2, /internalError/);
    test('audit checker failure', () => { behavior.auditFailure = true; }, 2, /rejected/);
    test('failed tests', () => { behavior.output = 'forge-test: 1 passed, 1 failed, 0 skipped'; }, 1, /failed test/);
    test('skipped tests', () => { behavior.output = 'forge-test: 1 passed, 0 failed, 1 skipped'; }, 1, /skipped test/);
    test('runner failure despite passing summary', () => { behavior.testExit = 9; }, 1, /runner exited 9/);
    test('zero tests', () => { behavior.output = 'forge-test: 0 passed, 0 failed, 0 skipped'; }, 1, /zero passed/);
    test('unparseable runner output', () => { behavior.output = 'no results'; }, 2, /could not parse/);
    test('rule test exists but never ran', () => { behavior.output = 'forge-test: 1 passed, 0 failed, 0 skipped'; }, 1, /did not execute/);
    test('rule test missing', () => put('test/rules/Example.t.sol', ''), 1, /no longer exists/);
    test('failed rule row', () => put('test/rules/RULES.md', '| Rule | Test | Result |\n|---|---|---|\n| x | `test_Example` | Failed |'), 1, /not passing/);
    test('uncited rule row', () => put('test/rules/RULES.md', '| Rule | Test | Result |\n|---|---|---|\n| x | none | Pass |'), 1, /no cited test/);
    test('site spec cannot replace dist', () => rmSync(path.join(fixture, 'dist/index.html')), 1, /no outer site/);
    test('pending site case', () => update('audit/e4/site/acceptance.json', a => { a.cases[0].status = 'pending'; }), 1, /site acceptance incomplete/);
    test('missing body evidence', () => rmSync(path.join(fixture, bodyPath)), 2, /internalError/);
    test('missing required variant', () => update(bodyPath, e => { e.checks.pop(); }), 1, /missing required body/);
    test('duplicate variant', () => update(bodyPath, e => { e.checks[1] = e.checks[0]; }), 1, /duplicated/);
    test('unexpected body path', () => update('audit/e4/publication-repair/evidence/emitted-bodies.json', e => { e.variants[0].bodyFile = '../outside'; }), 1, /unexpected input\/body path/);
    test('stale input hash', () => update(bodyPath, e => { e.checks[0].inputSha256 = 'bad'; }), 1, /hash or envelope mismatch/);
    test('stale response hash', () => update(bodyPath, e => { e.checks[0].responseSha256 = 'bad'; }), 1, /response hash mismatch/);
    test('HTTP failure', () => update(bodyPath, e => { e.checks[0].httpStatus = 500; }), 1, /lacks acceptance/);
    test('known hosted rejection still blocks', () => update(bodyPath, e => {
        const r = e.checks.find(c => c.variant === 'override-before-success-hosted');
        r.responseText = JSON.stringify({ blockers: [{ code: 'invalid_input' }] }); r.responseSha256 = sha(r.responseText);
    }), 1, /required body override-before-success-hosted rejected/);
    test('missing blockers is not acceptance', () => update(bodyPath, e => {
        e.checks[0].responseText = '{}'; e.checks[0].responseSha256 = sha('{}');
    }), 1, /lacks acceptance/);
    test('ABI mismatch', () => put('docs/ABI.json', [{ type: 'obsolete' }]), 1, /does not match the compiled/);
    test('oversize runtime', () => update('out/Changeme.sol/Changeme.json', a => { a.deployedBytecode.object = '0x' + '00'.repeat(24577); }), 1, /EIP-170/);
    test('invalid artifact', () => update('out/Changeme.sol/Changeme.json', a => { a.bytecode.object = ''; }), 2, /invalid or empty/);
    reset(); update(finalPath, f => { f.releaseReady = false; });
    assert.equal(evaluate({ root: fixture, run }).exitCode, 0);
    assert.equal(evaluate({ root: fixture, run }).report.releaseReady, false);
    console.log('PASS reporting mode completes with releaseReady:false'); count++;

    rmSync(fixture, { recursive: true, force: true });
    // Integration: the real checkout must honestly remain blocked under the e4 verdict.
    for (const strict of [false, true]) {
        const execution = spawnSync(process.execPath, ['tools/check-release.mjs', ...(strict ? ['--strict'] : [])],
            { cwd: root, encoding: 'utf8', maxBuffer: 16 * 1024 * 1024 });
        assert.equal(execution.status, strict ? 1 : 0, execution.stdout + execution.stderr);
        const report = JSON.parse(execution.stdout);
        assert.equal(report.releaseReady, false);
        assert.equal(report.internalError, undefined);
        assert.equal(report.sourceHash, '45455d738dc3859a230c64b8218889f4f61a00acecfd9c53172021b140f4b7b7');
        assert.ok(report.unresolved.includes('FINAL-SITE-01'));
        assert.ok(report.unresolved.includes('E4P-02'));
        assert.ok(report.blockers.some(b => b.includes('override-before-success-hosted rejected')));
        assert.equal(report.milestones.site.pending.length, 18);
        assert.ok(report.checks.some(c => c.command === 'docs/ABI.json vs compiled ABI' && c.outcome === 'identical'));
        console.log(`PASS real ${strict ? 'strict exit 1' : 'report exit 0'} remains blocked`); count++;
    }
    console.log(`release-gate: ${count} checks passed; report completion is not deployment permission`);
} finally {
    rmSync(fixture, { recursive: true, force: true });
}
