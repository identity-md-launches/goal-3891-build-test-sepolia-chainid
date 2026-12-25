#!/usr/bin/env node
// Offline, read-only release gate. Run from any working directory.
import { spawnSync } from 'node:child_process';
import { mkdirSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { resolve } from 'node:path';

const root = resolve(fileURLToPath(new URL('..', import.meta.url)));
const checks = [
  ['forge', ['build', '--offline', '--sizes']],
  ['forge', ['fmt', '--check']],
  ['forge', ['test', '--offline', '--fuzz-runs', '512', '--fuzz-seed', '0x2002']],
  ['forge', ['test', '--offline', '--fuzz-runs', '512', '--fuzz-seed', '0x2003']],
  ['forge', ['snapshot', '--offline', '--check', 'reports/edition.snap', '--match-path', 'test/gas/Gas.t.sol']],
  [process.execPath, ['tools/release/export.mjs', '--check']],
];

const failures = [];
for (const [command, args] of checks) {
  const label = `${command === process.execPath ? 'node' : command} ${args.join(' ')}`;
  console.log(`\n$ ${label}`);
  // The exporter builds in os.tmpdir(). Keep that disposable output in the
  // repository's permitted scratch area when /tmp is unavailable.
  const options = { cwd: root, stdio: 'inherit' };
  if (command === process.execPath) {
    const scratchTmp = resolve(root, 'test/scratch/verify-release-tmp');
    mkdirSync(scratchTmp, { recursive: true });
    options.env = { ...process.env, TMPDIR: scratchTmp };
  }
  const result = spawnSync(command, args, options);
  const code = result.status ?? 1;
  console.log(`=> exit ${code}`);
  if (code !== 0) failures.push(label);
  if (result.error) console.error(result.error.message);
}

if (failures.length) {
  console.error(`Release verification failed (${failures.length}/${checks.length}): ${failures.join('; ')}`);
  process.exitCode = 1;
} else {
  console.log(`Release verification passed (${checks.length}/${checks.length} checks).`);
}
