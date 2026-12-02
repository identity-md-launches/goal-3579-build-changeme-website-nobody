#!/usr/bin/env node
import { readFileSync } from 'node:fs';

const isObject = value => value !== null && typeof value === 'object' && !Array.isArray(value);
const isText = value => typeof value === 'string' && value.trim().length > 0;
const isEvidence = value => isText(value) ||
    (Array.isArray(value) && value.length > 0 && value.every(isText));

function validate(report) {
    const errors = [];
    if (!isObject(report)) return ['report must be a JSON object'];

    if (typeof report.reviewedCommit !== 'string' || !/^[0-9a-f]{40}$/.test(report.reviewedCommit)) {
        errors.push('reviewedCommit must be a full lowercase Git SHA-1');
    }
    if (typeof report.sourceHash !== 'string' || !/^[0-9a-f]{64}$/.test(report.sourceHash)) {
        errors.push('sourceHash must be a lowercase SHA-256 digest');
    }
    if (!isText(report.reviewer)) errors.push('reviewer must be nonempty text');
    if (report.independent !== true) errors.push('independent must be true');
    if (!Array.isArray(report.checks) || report.checks.length === 0) {
        errors.push('checks must be a nonempty array');
    } else {
        for (const [index, check] of report.checks.entries()) {
            if (!isText(check) && !(isObject(check) && isText(check.command) && isText(check.outcome))) {
                errors.push(`checks[${index}] must describe a check and its outcome as text or as {command, outcome}`);
            }
        }
    }
    if (!Array.isArray(report.findings)) {
        errors.push('findings must be an array');
        return errors;
    }

    const ids = new Set();
    for (const [index, finding] of report.findings.entries()) {
        const path = `findings[${index}]`;
        if (!isObject(finding)) {
            errors.push(`${path} must be an object`);
            continue;
        }
        for (const field of ['id', 'severity', 'location', 'impact', 'status']) {
            if (!isText(finding[field])) errors.push(`${path}.${field} must be nonempty text`);
        }
        for (const field of ['reproduction', 'evidence']) {
            if (!isEvidence(finding[field])) errors.push(`${path}.${field} must contain nonempty text`);
        }
        if (isText(finding.id)) {
            const id = finding.id.trim();
            if (ids.has(id)) errors.push(`${path}.id duplicates ${id}`);
            ids.add(id);
        }
    }
    return errors;
}

try {
    if (process.argv.length !== 3) throw new Error('usage: node tools/check-audit.mjs REPORT.json');
    const path = process.argv[2];
    const report = JSON.parse(readFileSync(path, 'utf8'));
    const errors = validate(report);
    if (errors.length > 0) throw new Error(errors.join('\n'));
    console.log(`Audit evidence structure valid (${report.checks.length} checks, ${report.findings.length} findings)`);
} catch (error) {
    console.error(`check-audit: ${error.message}`);
    process.exitCode = 1;
}
