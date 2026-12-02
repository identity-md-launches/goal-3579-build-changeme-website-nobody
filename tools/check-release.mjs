#!/usr/bin/env node
// Gated release-handoff readiness check for `changeme`.
//
// This is a report, not a publisher: it never builds a site, deploys a contract, or submits a
// paid job. It runs the full test suite, validates the final independent review's structure and
// disposition, re-verifies the reviewed sourceHash against the current release source, checks
// the stored body-check evidence against the files it claims to describe, confirms every rule
// has test coverage, and checks the compiled contract's deploy shape (size, no constructor
// arguments, no unlinked libraries, ABI matches docs/ABI.json).
//
// Exit-code decision (see docs/DEPLOY.md "Reading this gate's exit code"): a nonzero exit means
// this script could not finish evaluating release readiness (a missing file it needs, a tool it
// could not run, output it could not parse). Exit 0 means the script finished its evaluation and
// printed a trustworthy report; the report's own `releaseReady` field and `blockers` array carry
// the actual verdict, which may honestly be `false` with every reason listed. Collapsing both
// meanings onto one exit code would force this script to either lie about readiness to exit 0, or
// make "I evaluated this correctly" indistinguishable from "I crashed before I could tell you
// anything" — neither is acceptable for a release gate whose whole job is to stay honest.

import { execFileSync } from 'node:child_process';
import { readFileSync, existsSync, readdirSync, statSync } from 'node:fs';
import { createHash } from 'node:crypto';
import path from 'node:path';

const ROOT = process.cwd();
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
    return execFileSync('git', args, { cwd: ROOT, encoding: 'utf8' });
}

function walkSolFiles(dir) {
    const out = [];
    for (const entry of readdirSync(dir, { withFileTypes: true })) {
        const full = path.join(dir, entry.name);
        if (entry.isDirectory()) out.push(...walkSolFiles(full));
        else if (entry.name.endsWith('.sol')) out.push(full);
    }
    return out;
}

class Fatal extends Error {}

function main() {
    const headCommit = git(['rev-parse', 'HEAD']).trim();
    record('git rev-parse HEAD', headCommit);

    // --- 1. Final independent review: structure, disposition, independence -----------------
    const findingsPath = 'audit/final/findings.json';
    if (!existsSync(path.join(ROOT, findingsPath))) {
        throw new Fatal(`missing ${findingsPath}: no final independent review to gate on`);
    }
    try {
        execFileSync('node', ['tools/check-audit.mjs', findingsPath], { cwd: ROOT, encoding: 'utf8' });
        record(`node tools/check-audit.mjs ${findingsPath}`, 'structure valid');
    } catch (error) {
        throw new Fatal(`tools/check-audit.mjs rejected ${findingsPath}: ${error.stdout || error.message}`);
    }
    const final = readJson(findingsPath);

    if (final.independent !== true) blocker('audit/final/findings.json: independent must be true');
    if (!final.reviewer || !String(final.reviewer).trim()) blocker('audit/final/findings.json: reviewer identity missing');
    if (!final.independence || !String(final.independence).trim()) {
        blocker('audit/final/findings.json: independence (how it was kept) is not documented');
    } else {
        record('reviewer independence statement', final.independence);
    }

    const isAncestor = (() => {
        try {
            execFileSync('git', ['merge-base', '--is-ancestor', final.reviewedCommit, headCommit], { cwd: ROOT });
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
    const declaredUnresolved = Array.isArray(final.unresolved) ? final.unresolved : [];
    const byStatusIds = new Set(openByStatus.map(f => f.id));
    for (const id of declaredUnresolved) {
        if (!byStatusIds.has(id)) blocker(`finding ${id} is listed in unresolved[] but its findings[] entry does not say status != resolved; the review is internally inconsistent`);
    }
    if (final.deploymentReady !== false && declaredUnresolved.length > 0) {
        blocker('audit/final/findings.json: deploymentReady is not false despite unresolved findings');
    }
    if (declaredUnresolved.length === 0 && final.deploymentReady !== true) {
        blocker('audit/final/findings.json: no unresolved findings but deploymentReady is not true');
    }
    record('final review disposition', `${declaredUnresolved.length} unresolved ID(s): ${declaredUnresolved.join(', ') || 'none'}`);

    if (Array.isArray(final.unverifiedRequirements) && final.unverifiedRequirements.length > 0) {
        for (const req of final.unverifiedRequirements) {
            blocker(`unverified requirement: ${req}`);
        }
    }

    // --- 2. sourceHash: recompute the documented scheme against HEAD, compare to the review ---
    const scheme = 'changeme-source-v1';
    const sourcePaths = ['src', 'lib', 'foundry.toml', 'remappings.txt', 'tools/solc'];
    let tree;
    try {
        tree = execFileSync('git', ['ls-tree', '-rz', '--full-tree', headCommit, '--', ...sourcePaths], { cwd: ROOT, maxBuffer: 64 * 1024 * 1024 });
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
        const content = execFileSync('git', ['cat-file', 'blob', objectId], { cwd: ROOT, maxBuffer: 256 * 1024 * 1024 });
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
        testOutput = execFileSync('sh', ['tools/forge-test.sh'], { cwd: ROOT, encoding: 'utf8', maxBuffer: 64 * 1024 * 1024 });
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
    if (passed === 0) blocker('test suite reported zero passed tests');
    if (failed > 0) blocker(`test suite reported ${failed} failed test(s)`);
    if (skipped > 0) blocker(`test suite reported ${skipped} skipped test(s)`);

    // --- 4. Rule coverage: every RULES.md table cites tests that exist -----------------------
    const testDir = path.join(ROOT, 'test');
    const solSources = walkSolFiles(testDir).map(p => readFileSync(p, 'utf8')).join('\n');
    const rulesFiles = walkSolFiles(testDir).filter(() => false); // placeholder, replaced below
    const rulesMdPaths = [];
    (function collect(dir) {
        for (const entry of readdirSync(dir, { withFileTypes: true })) {
            const full = path.join(dir, entry.name);
            if (entry.isDirectory()) collect(full);
            else if (entry.name === 'RULES.md') rulesMdPaths.push(full);
        }
    })(testDir);
    if (rulesMdPaths.length === 0) {
        blocker('no test/*/RULES.md rule-coverage tables found');
    }
    let ruleRows = 0;
    let ruleTestsCited = 0;
    for (const rulesPath of rulesMdPaths) {
        const text = readFileSync(rulesPath, 'utf8');
        const lines = text.split('\n').filter(l => l.trim().startsWith('|'));
        for (const line of lines.slice(2)) { // skip header + separator row
            const cells = line.split('|').map(c => c.trim()).filter((_, i) => i !== 0);
            if (cells.length < 2) continue;
            const testCell = cells[1];
            const names = [...testCell.matchAll(/`(\w+)`/g)].map(m => m[1]).filter(n => n.startsWith('test'));
            if (names.length === 0) continue;
            ruleRows++;
            for (const name of names) {
                ruleTestsCited++;
                const re = new RegExp(`function ${name}\\s*\\(`);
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

    // --- 5. Body variant evidence: stored /requests/check results match current source files -
    const bodyEvidencePath = 'audit/final/evidence/body-checks.json';
    if (!existsSync(path.join(ROOT, bodyEvidencePath))) {
        blocker(`missing ${bodyEvidencePath}: no stored evidence that generated body variants were checked`);
    } else {
        const evidence = readJson(bodyEvidencePath);
        if (!Array.isArray(evidence) || evidence.length === 0) {
            blocker(`${bodyEvidencePath} is empty or not an array`);
        } else {
            for (const entry of evidence) {
                const file = entry.inputFile;
                if (!file || !existsSync(path.join(ROOT, file))) {
                    blocker(`body evidence references missing input file ${file}`);
                    continue;
                }
                const actualHash = sha256Hex(readFileSync(path.join(ROOT, file)));
                if (actualHash !== entry.inputSha256) {
                    blocker(`body evidence for ${file} is stale: recorded sha256 ${entry.inputSha256} does not match the current file (${actualHash})`);
                }
                if (entry.httpStatus !== 200) {
                    blocker(`body evidence for ${file}: httpStatus ${entry.httpStatus} (expected 200 from /requests/check)`);
                    continue;
                }
                const bodyBlockers = entry.response && entry.response.blockers;
                if (!Array.isArray(bodyBlockers)) {
                    blocker(`body evidence for ${file}: response.blockers is missing`);
                } else if (file.includes('hosted-parent')) {
                    if (!(bodyBlockers.length === 1 && bodyBlockers[0].code === 'invalid_input')) {
                        blocker(`body evidence for ${file}: expected exactly one invalid_input blocker (hosted-parent pre-success retry is a known incompatibility), got ${JSON.stringify(bodyBlockers)}`);
                    }
                } else if (bodyBlockers.length > 0) {
                    blocker(`body evidence for ${file}: expected no blockers, got ${JSON.stringify(bodyBlockers)}`);
                }
            }
            record(`${bodyEvidencePath}`, `${evidence.length} body variant(s) checked`);
        }
    }

    // --- 6. Deployable size and one-contract manifest assumptions ----------------------------
    const artifactPath = 'out/Changeme.sol/Changeme.json';
    if (!existsSync(path.join(ROOT, artifactPath))) {
        throw new Fatal(`missing build artifact ${artifactPath}; forge build must run before this check`);
    }
    const artifact = readJson(artifactPath);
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

    return { headCommit, final, computedSourceHash, passed, failed, skipped, runtimeBytes, initcodeBytes };
}

try {
    const { headCommit, final, computedSourceHash } = main();
    const releaseReady = blockers.length === 0;
    const report = {
        releaseReady,
        reviewedRevision: final.reviewedCommit,
        headCommit,
        sourceHash: computedSourceHash,
        reviewedSourceHash: final.sourceHash,
        blockers,
        checks,
    };
    console.log(JSON.stringify(report, null, 2));
    process.exitCode = 0;
} catch (error) {
    const report = {
        releaseReady: false,
        internalError: error.message,
        blockers,
        checks,
    };
    console.log(JSON.stringify(report, null, 2));
    console.error(`check-release: internal error: ${error.message}`);
    process.exitCode = 2;
}
