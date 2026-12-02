#!/bin/sh
set -eu

tool_dir=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
cd "$tool_dir/.."

for option do
    case "$option" in
        --use|--use=*|--skip|--skip=*)
            printf 'forge-test: option %s conflicts with the pinned test runner\n' "$option" >&2
            exit 2
            ;;
    esac
done

exec node --input-type=module - "$tool_dir/solc/solc-linux-amd64-v0.8.28" "$@" <<'JS'
import { spawn } from 'node:child_process';
import { once } from 'node:events';

const [compiler, ...options] = process.argv.slice(2);
const forge = spawn('forge', ['test', '--offline', '--use', compiler, '--json', ...options], {
    stdio: ['inherit', 'pipe', 'inherit'],
});
const chunks = [];
forge.stdout.on('data', chunk => chunks.push(chunk));

let exitCode;
try {
    [exitCode] = await once(forge, 'close');
} catch (error) {
    console.error(`forge-test: ${error.message}`);
    process.exit(1);
}
const raw = Buffer.concat(chunks).toString('utf8');
const isObject = value => value !== null && typeof value === 'object' && !Array.isArray(value);
let passed = 0;
let failed = 0;
let skipped = 0;
try {
    const suites = JSON.parse(raw);
    if (!isObject(suites)) throw new Error('expected a JSON object of test suites');
    for (const [suiteName, suite] of Object.entries(suites)) {
        if (!isObject(suite?.test_results)) throw new Error(`invalid suite: ${suiteName}`);
        for (const [test, result] of Object.entries(suite.test_results)) {
            const status = result?.status;
            const label = `${suiteName} :: ${test}`;
            switch (status) {
                case 'Success':
                    console.log(`[PASS] ${label}`);
                    passed++;
                    break;
                case 'Failure':
                case 'Skipped':
                    console.error(`[${status}] ${label}${result.reason ? ` — ${result.reason}` : ''}`);
                    if (status === 'Failure') failed++;
                    else skipped++;
                    break;
                default:
                    throw new Error(`unrecognized result status for ${label}: ${status}`);
            }
        }
    }
    console.log(`forge-test: ${passed} passed, ${failed} failed, ${skipped} skipped`);
    if (passed + failed + skipped === 0 || failed || skipped) process.exitCode = 1;
} catch (error) {
    if (raw.trim()) process.stderr.write(raw.endsWith('\n') ? raw : `${raw}\n`);
    console.error(`forge-test: no usable test results (${error.message})`);
    process.exitCode = 1;
}
if (exitCode !== 0) process.exitCode = exitCode ?? 1;
JS
