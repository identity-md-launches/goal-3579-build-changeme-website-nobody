#!/usr/bin/env node
// Read-only release evaluation. Reporting: 0 when evaluated; strict: 1 when blocked; errors: 2.
import { execFileSync } from 'node:child_process';
import { readFileSync, existsSync, readdirSync, lstatSync } from 'node:fs';
import { createHash } from 'node:crypto';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

// Dependency injection is available to isolated regressions, never through CLI flags.
export function evaluate({ root = process.cwd(), run = execFileSync, strict = false } = {}) {

const ROOT = root;
const blockers = [];
const checks = [];

function record(command, outcome) {
    checks.push({ command, outcome });
}

function blocker(text) {
    blockers.push(text);
}

function readJson(relPath) {
    return JSON.parse(readFileSync(path.join(ROOT, relPath), 'utf8'));
}

function sha256Hex(buffer) {
    return createHash('sha256').update(buffer).digest('hex');
}

function git(args) {
    return run('git', args, { cwd: ROOT, encoding: 'utf8' });
}

function walkSolFiles(dir) {
    const out = [];
    for (const entry of readdirSync(dir, { withFileTypes: true })) {
        const full = path.join(dir, entry.name);
        if (entry.isDirectory() && entry.name !== 'scratch') out.push(...walkSolFiles(full));
        else if (entry.name.endsWith('.sol')) out.push(full);
    }
    return out;
}

class Fatal extends Error {}

function main() {
    const headCommit = git(['rev-parse', 'HEAD']).trim();
    record('git rev-parse HEAD', headCommit);

    // --- 1. Final independent review: structure, disposition, independence -----------------
    const findingsPath = 'audit/e4/final/findings.json';
    if (!existsSync(path.join(ROOT, findingsPath))) {
        throw new Fatal(`missing ${findingsPath}: no final independent review to gate on`);
    }
    try {
        run('node', ['tools/check-audit.mjs', findingsPath], { cwd: ROOT, encoding: 'utf8' });
        record(`node tools/check-audit.mjs ${findingsPath}`, 'structure valid');
    } catch (error) {
        throw new Fatal(`tools/check-audit.mjs rejected ${findingsPath}: ${error.stdout || error.message}`);
    }
    const final = readJson(findingsPath);
    const verdictCommit = '29697233492254a0e276a2961e2521652cc43870';
    // This handoff consumes this exact independent verdict. A replacement review needs a
    // reviewed gate update, not mutable booleans in an otherwise unbound report.
    const reviewedEvidence = ['audit/e4/final', 'audit/e4/publication-repair', 'audit/e4/site',
        'audit/final', 'tools/forge-test.sh', 'tools/check-audit.mjs', 'script/Deploy.s.sol'];
    const reviewedTests = ['test', ':!test/release-gate', ':!test/scratch'];
    if (git(['diff', '--name-only', verdictCommit, '--', ...reviewedTests]).trim() ||
        git(['status', '--porcelain', '--untracked-files=all', '--', ...reviewedTests]).trim() ||
        git(['ls-files', '--others', '--', ...reviewedTests]).trim())
        blocker('unreviewed change to contract tests or rule evidence');
    if (git(['diff', '--name-only', verdictCommit, '--', ...reviewedEvidence]).trim())
        blocker('unreviewed change to pinned audit evidence or release execution inputs');


    if (final.independent !== true) blocker('audit/e4/final/findings.json: independent must be true');
    if (!final.reviewer || !String(final.reviewer).trim()) blocker('audit/e4/final/findings.json: reviewer identity missing');
    // E4 records session-level independence in reviewer and REPORT.md, not a separate field.
    const reviewText = readFileSync(path.join(ROOT, 'audit/e4/final/REPORT.md'), 'utf8');
    if (!reviewText.includes(final.sourceHash) || !reviewText.includes(final.reviewedCommit))
        blocker('final REPORT.md contradicts the review source pin');
    if (!/independence/i.test(reviewText)) blocker('final REPORT.md lacks independence evidence');
    for (const field of ['releaseReady', 'predeploymentReady', 'firstPaidRoundVerified']) {
        if (final[field] !== true) blocker(`final review ${field} is not true`);
    }
    // Evidence cannot be silently edited after the independent review lands.
    const evidencePaths = ['audit/e4/final', 'audit/e4/publication-repair', 'audit/e4/site'];
    if (git(['status', '--porcelain', '--untracked-files=all', '--', ...evidencePaths]).trim())
        blocker('unreviewed working-tree audit evidence changes');

    const isAncestor = (() => {
        try {
            run('git', ['merge-base', '--is-ancestor', final.reviewedCommit, headCommit], { cwd: ROOT });
            return true;
        } catch {
            return false;
        }
    })();
    if (!isAncestor) {
        blocker(`reviewed revision ${final.reviewedCommit} is not an ancestor of HEAD (${headCommit}); the review predates or diverges from the release`);
    }
    record('git merge-base --is-ancestor <reviewedCommit> HEAD', isAncestor ? 'reviewed commit is an ancestor of HEAD' : 'not an ancestor');

    const openByStatus = (final.findings || []).filter(f => String(f.status).toLowerCase() !== 'resolved');
    for (const f of openByStatus) {
        blocker(`finding ${f.id} (${f.severity}) is not resolved: status=${f.status}`);
    }
    const declaredUnresolved = openByStatus.map(f => f.id);
    if (final.unresolved !== undefined &&
        JSON.stringify([...final.unresolved].sort()) !== JSON.stringify([...declaredUnresolved].sort()))
        blocker('final unresolved list contradicts finding statuses');
    if (final.deploymentReady !== undefined && final.deploymentReady !== true)
        blocker('final deploymentReady is not true');
    if (declaredUnresolved.length && [final.releaseReady, final.predeploymentReady, final.deploymentReady].includes(true))
        blocker('final readiness contradicts open findings');
    record('final review disposition', `${declaredUnresolved.length} unresolved ID(s): ${declaredUnresolved.join(', ') || 'none'}`);
    for (const req of final.unverifiedRequirements || []) blocker(`unverified requirement: ${req}`);
    // Preserve historical IDs; a later review must explicitly dispose of each one.
    const historical = readJson('audit/final/findings.json');
    for (const f of historical.findings) {
        if (!final.findings.some(current => current.id === f.id)) blocker(`historical finding ${f.id} missing from final review`);
    }

    // --- 2. sourceHash: recompute the documented scheme against HEAD, compare to the review ---
    const scheme = 'changeme-source-v1';
    const sourcePaths = ['src', 'lib', 'foundry.toml', 'remappings.txt', 'tools/solc'];
    if (git(['status', '--porcelain', '--untracked-files=all', '--', ...sourcePaths]).trim() ||
        git(['ls-files', '--others', '--', ...sourcePaths]).trim())
        blocker('unreviewed source changes in index or working tree (including untracked/ignored files)');
    let tree;
    try {
        tree = run('git', ['ls-tree', '-rz', '--full-tree', headCommit, '--', ...sourcePaths], { cwd: ROOT, maxBuffer: 64 * 1024 * 1024 });
    } catch (error) {
        throw new Fatal(`git ls-tree failed: ${error.message}`);
    }
    const entries = [];
    for (const record_ of tree.toString('binary').split('\0')) {
        if (!record_) continue;
        const tabIndex = record_.indexOf('\t');
        const metadata = record_.slice(0, tabIndex);
        const filePath = record_.slice(tabIndex + 1);
        const [mode, kind, objectId] = metadata.split(' ');
        if (kind !== 'blob' || (mode !== '100644' && mode !== '100755')) {
            throw new Fatal(`unsupported source entry ${filePath} (${mode}, ${kind})`);
        }
        entries.push([Buffer.from(filePath, 'binary'), mode, objectId]);
    }
    entries.sort((a, b) => Buffer.compare(a[0], b[0]));
    const digest = createHash('sha256');
    digest.update(Buffer.from(`${scheme}\0`, 'binary'));
    for (const [filePathBuf, mode, objectId] of entries) {
        const content = run('git', ['cat-file', 'blob', objectId], { cwd: ROOT, maxBuffer: 256 * 1024 * 1024 });
        const checkoutPath = path.join(ROOT, filePathBuf.toString());
        const info = lstatSync(checkoutPath);
        if (!info.isFile() || !readFileSync(checkoutPath).equals(content) ||
            ((info.mode & 0o111) ? '100755' : '100644') !== mode)
            blocker(`unreviewed checkout content/mode differs from source blob: ${filePathBuf}`);
        digest.update(Buffer.concat([filePathBuf, Buffer.from('\0'), Buffer.from(mode), Buffer.from('\0'), createHash('sha256').update(content).digest()]));
    }
    const computedSourceHash = digest.digest('hex');
    record('recomputed changeme-source-v1 sourceHash at HEAD', computedSourceHash);
    if (computedSourceHash !== final.sourceHash) {
        blocker(`recomputed sourceHash ${computedSourceHash} at HEAD does not match the reviewed sourceHash ${final.sourceHash}; the reviewed source and the release source differ`);
    }

    // --- 3. Full test suite: nonzero tests, zero failed, zero skipped ------------------------
    let testOutput;
    let testExit = 0;
    try {
        testOutput = run('sh', ['tools/forge-test.sh'], { cwd: ROOT, encoding: 'utf8', maxBuffer: 64 * 1024 * 1024 });
    } catch (error) {
        testOutput = `${error.stdout || ''}${error.stderr || ''}`;
        testExit = typeof error.status === 'number' ? error.status : 1;
    }
    const summaryMatch = testOutput.match(/forge-test: (\d+) passed, (\d+) failed, (\d+) skipped/);
    if (!summaryMatch) {
        throw new Fatal(`could not parse tools/forge-test.sh output into a pass/fail/skip summary (exit ${testExit}): ${testOutput.slice(-2000)}`);
    }
    const [, passedStr, failedStr, skippedStr] = summaryMatch;
    const passed = Number(passedStr);
    const failed = Number(failedStr);
    const skipped = Number(skippedStr);
    record('sh tools/forge-test.sh', `${passed} passed, ${failed} failed, ${skipped} skipped`);
    if (testExit !== 0) blocker(`test runner exited ${testExit}`);
    if (passed === 0) blocker('test suite reported zero passed tests');
    if (failed > 0) blocker(`test suite reported ${failed} failed test(s)`);
    if (skipped > 0) blocker(`test suite reported ${skipped} skipped test(s)`);

    // --- 4. Rule coverage: every RULES.md table cites tests that exist -----------------------
    const testDir = path.join(ROOT, 'test');
    const solSources = walkSolFiles(testDir).map(p => readFileSync(p, 'utf8')).join('\n');
    const rulesMdPaths = [];
    (function collect(dir) {
        for (const entry of readdirSync(dir, { withFileTypes: true })) {
            const full = path.join(dir, entry.name);
            if (entry.isDirectory() && entry.name !== 'scratch') collect(full);
            else if (entry.name === 'RULES.md') rulesMdPaths.push(full);
        }
    })(testDir);
    if (rulesMdPaths.length === 0) {
        blocker('no test/*/RULES.md rule-coverage tables found');
    }
    for (const suite of ['rules-add', 'rules-callbacks', 'rules-hostile', 'rules-recovery']) {
        if (!rulesMdPaths.includes(path.join(testDir, suite, 'RULES.md')))
            blocker(`missing required rule table ${suite}/RULES.md`);
    }
    let ruleRows = 0;
    let ruleTestsCited = 0;
    for (const rulesPath of rulesMdPaths) {
        const text = readFileSync(rulesPath, 'utf8');
        const lines = text.split('\n').filter(l => l.trim().startsWith('|'));
        if (lines.length < 3) blocker(`${path.relative(ROOT, rulesPath)}: empty rule table`);
        for (const line of lines.slice(2)) { // skip header + separator row
            const cells = line.trim().split('|').slice(1, -1).map(c => c.trim());
            if (cells.length < 2) continue;
            const testCell = cells[1];
            const names = [...testCell.matchAll(/`(\w+)`/g)].map(m => m[1]).filter(n => n.startsWith('test'));
            if (names.length === 0) blocker(`${path.relative(ROOT, rulesPath)}: rule has no cited test`);
            if (cells.length >= 3 && !/^Pass\b/i.test(cells[2])) blocker(`${path.relative(ROOT, rulesPath)}: rule is not passing`);
            ruleRows++;
            for (const name of names) {
                ruleTestsCited++;
                const re = new RegExp(`function ${name}\\s*\\(`);
                if (!new RegExp(`\\[PASS\\] [^\\n]* :: ${name}\\(`).test(testOutput)) blocker(`rule test ${name} did not execute successfully`);
                if (!re.test(solSources)) {
                    blocker(`${path.relative(ROOT, rulesPath)}: cites test \`${name}\` which no longer exists under test/`);
                }
            }
        }
    }
    record('RULES.md rule-to-test cross-check', `${rulesMdPaths.length} file(s), ${ruleRows} row(s), ${ruleTestsCited} cited test name(s)`);

    // Outer-site rules have no contract-side test to cite: check for an actual published site.
    const outerSiteCandidate = path.join(ROOT, 'dist', 'index.html');
    if (!existsSync(outerSiteCandidate)) {
        blocker('no outer site found at dist/index.html; outer-site rules (frame, bottom bar, chat panel, empty-state) have no implementation to test (matches FINAL-SITE-01)');
    }

    const acceptance = readJson('audit/e4/site/acceptance.json');
    const pending = (acceptance.cases || []).filter(c => c.status !== 'passed');
    if (!acceptance.cases?.length || acceptance.status !== 'resolved' || pending.length)
        blocker('site acceptance incomplete: FINAL-SITE-01 remains blocked');
    const milestones = {
        site: { artifactExists: existsSync(outerSiteCandidate), pending: pending.map(c => c.id) },
        publication: { firstPaidRoundVerified: final.firstPaidRoundVerified === true,
            unresolved: declaredUnresolved.filter(id => ['LC-08', 'LC-10', 'CONFORMANCE-001', 'E4P-01'].includes(id)) }
    };

    // All thirteen required emitted variants must be present and accepted. HTTP 200 alone
    // is not acceptance; the known hosted-parent rejection remains a release blocker.
    const required = ['open', 'continue', 'recovery', 'empty-retry-before-success',
        'empty-retry-after-success', 'override-before-success-hosted',
        'override-before-success-unhosted', 'override-after-success-hosted',
        'override-after-success-unhosted', 'empty-retry-after-pre-success-overrides',
        'empty-retry-after-post-success-overrides', 'initial-open-before-skip',
        'open-after-skip-before-success'];
    const emitted = readJson('audit/e4/publication-repair/evidence/emitted-bodies.json');
    const evidence = readJson('audit/e4/final/body-rechecks.json');
    if (evidence.url !== 'https://api.imd.fun/requests/check' || emitted.exitCode !== 0)
        blocker('body evidence endpoint or emission status invalid');
    for (const list of [emitted.variants, evidence.checks]) {
        if (!Array.isArray(list) || list.length !== required.length ||
            new Set(list.map(e => e.variant)).size !== required.length ||
            list.some(e => !required.includes(e.variant))) blocker('required body matrix missing, duplicated or unexpected variants');
    }
    for (const name of required) {
        const variant = emitted.variants.find(e => e.variant === name);
        const receipt = evidence.checks.find(e => e.variant === name);
        if (!variant || !receipt) { blocker(`missing required body ${name}`); continue; }
        const base = 'audit/e4/publication-repair/evidence/bodies/';
        if (variant.bodyFile !== `${base}${name}.body.json` || variant.inputFile !== `${base}${name}.input.json`) {
            blocker(`body evidence ${name}: unexpected input/body path`);
            continue;
        }
        const body = readFileSync(path.join(ROOT, variant.bodyFile));
        const input = readFileSync(path.join(ROOT, variant.inputFile));
        const envelope = Buffer.concat([Buffer.from('{"action":' + JSON.stringify(variant.action.split('@')[0]) + ',"input":'), body, Buffer.from('}')]);
        if (!input.equals(envelope) || sha256Hex(body) !== variant.bodySha256 ||
            sha256Hex(input) !== variant.inputSha256 || sha256Hex(input) !== receipt.inputSha256)
            blocker(`body evidence ${name}: input/body hash or envelope mismatch`);
        if (sha256Hex(receipt.responseText) !== receipt.responseSha256)
            blocker(`body evidence ${name}: response hash mismatch`);
        const response = JSON.parse(receipt.responseText);
        if (receipt.httpStatus !== 200 || !Array.isArray(response.blockers) || response.blockers.length)
            blocker(`required body ${name} rejected or lacks acceptance evidence`);
    }
    record('e4 body receipt integrity and acceptance', `${required.length} required variants evaluated`);

    // --- 6. Deployable size and one-contract manifest assumptions ----------------------------
    const artifactPath = 'out/Changeme.sol/Changeme.json';
    if (!existsSync(path.join(ROOT, artifactPath))) {
        throw new Fatal(`missing build artifact ${artifactPath}; forge build must run before this check`);
    }
    const artifact = readJson(artifactPath);
    for (const section of ['bytecode', 'deployedBytecode']) {
        if (!/^0x(?:[0-9a-fA-F]{2})+$/.test(artifact[section]?.object || ''))
            throw new Fatal(`invalid or empty ${section}`);
        if (Object.keys(artifact[section]?.linkReferences || {}).length)
            blocker(`${section} has unresolved library link references`);
    }
    const runtimeBytes = (artifact.deployedBytecode.object.length - 2) / 2;
    const initcodeBytes = (artifact.bytecode.object.length - 2) / 2;
    record('compiled Changeme size', `runtime ${runtimeBytes} B, initcode ${initcodeBytes} B`);
    const EIP170_LIMIT = 24576;
    const EIP3860_LIMIT = 49152;
    if (runtimeBytes > EIP170_LIMIT) blocker(`runtime bytecode ${runtimeBytes} B exceeds the EIP-170 limit of ${EIP170_LIMIT} B`);
    if (initcodeBytes > EIP3860_LIMIT) blocker(`initcode ${initcodeBytes} B exceeds the EIP-3860 limit of ${EIP3860_LIMIT} B`);
    const linkRefs = artifact.deployedBytecode.linkReferences || {};
    if (Object.keys(linkRefs).length > 0) {
        blocker(`deployed bytecode has unresolved library link references: ${JSON.stringify(linkRefs)}; the one-contract manifest assumption does not hold`);
    }
    const ctor = (artifact.abi || []).find(e => e.type === 'constructor');
    if (ctor && ctor.inputs && ctor.inputs.length > 0) {
        blocker(`Changeme constructor takes ${ctor.inputs.length} argument(s); Deploy.s.sol assumes a no-argument constructor`);
    }

    const deployScript = readFileSync(path.join(ROOT, 'script/Deploy.s.sol'), 'utf8');
    const newContractCalls = [...deployScript.matchAll(/new\s+(\w+)\s*\(/g)].map(m => m[1]);
    if (newContractCalls.length !== 1 || newContractCalls[0] !== 'Changeme') {
        blocker(`script/Deploy.s.sol must deploy exactly one contract, Changeme; found: ${JSON.stringify(newContractCalls)}`);
    }

    const docsAbi = readJson('docs/ABI.json');
    if (JSON.stringify(docsAbi) !== JSON.stringify(artifact.abi)) {
        blocker('docs/ABI.json does not match the compiled Changeme ABI; regenerate it from out/Changeme.sol/Changeme.json');
    }
    record('docs/ABI.json vs compiled ABI', JSON.stringify(docsAbi) === JSON.stringify(artifact.abi) ? 'identical' : 'differs');

    return { headCommit, final, computedSourceHash, milestones };
}

try {
    const { headCommit, final, computedSourceHash, milestones } = main();
    const releaseReady = blockers.length === 0;
    const report = {
        releaseReady,
        milestones,
        unresolved: final.findings.filter(f => f.status !== 'resolved').map(f => f.id),
        reviewedRevision: final.reviewedCommit,
        headCommit,
        sourceHash: computedSourceHash,
        reviewedSourceHash: final.sourceHash,
        blockers,
        checks,
    };
    return { report, exitCode: strict && !releaseReady ? 1 : 0 };
} catch (error) {
    const report = {
        releaseReady: false,
        internalError: error.message,
        blockers,
        checks,
    };
    return { report, exitCode: 2 };
}

}

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
    const args = process.argv.slice(2);
    const result = args.some(a => a !== '--strict') || args.length > 1
        ? { exitCode: 2, report: { releaseReady: false, internalError: 'usage: node tools/check-release.mjs [--strict]' } }
        : evaluate({ strict: args.includes('--strict') });
    console.log(JSON.stringify(result.report, null, 2));
    process.exitCode = result.exitCode;
}
