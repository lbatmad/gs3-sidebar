import { test } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, mkdirSync, writeFileSync, readFileSync, readdirSync, rmSync, realpathSync, symlinkSync, existsSync } from 'node:fs';
import { join } from 'node:path';
import { spawnSync } from 'node:child_process';

const root = mkdtempSync(join(realpathSync('/tmp'), 'g3t-'));
const moduleUrl = new URL('./profile-test-fixtures.mjs', import.meta.url).href;
function run(env) {
  return spawnSync(process.execPath, ['--input-type=module', '-e', `import { createFixtures } from ${JSON.stringify(moduleUrl)}; const f = createFixtures(); console.log(JSON.stringify(f)); f.cleanup();`], { encoding: 'utf8', env });
}
test('default and supplied roots own children and preserve siblings', () => {
  try {
    writeFileSync(join(root, 'sibling'), 'unchanged');
    for (const supplied of [false, true]) {
      const env = { ...process.env, TMPDIR: root };
      delete env.GS3_PROFILE_SOCKET_DIR;
      if (supplied) env.GS3_PROFILE_SOCKET_DIR = root;
      const result = run(env);
      assert.equal(result.status, 0); assert.equal(result.stderr, '');
      const data = JSON.parse(result.stdout);
      const expectedRoot = supplied ? root : realpathSync('/tmp');
      assert.equal(data.socketBase.startsWith(expectedRoot + '/'), true);
      assert.equal(data.scratch.startsWith(expectedRoot + '/'), true);
      assert.equal(existsSync(data.scratch), false);
      assert.equal(readFileSync(join(root, 'sibling'), 'utf8'), 'unchanged');
      assert.deepEqual(readdirSync(root), ['sibling']);
    }
  } finally { rmSync(root, { recursive: true, force: true }); }
});
test('canonical aliases and UTF-8 socket boundary', () => {
  const base = mkdtempSync(join(realpathSync('/tmp'), 'g3b-'));
  try {
    const real = join(base, 'real'); mkdirSync(real);
    const alias = join(base, 'alias'); symlinkSync(real, alias);
    writeFileSync(join(real, 'sibling'), 'unchanged');
    const a = run({ ...process.env, GS3_PROFILE_SOCKET_DIR: alias });
    assert.equal(a.status, 0); assert.equal(a.stderr, '');
    assert.equal(JSON.parse(a.stdout).socketBase.startsWith(real + '/'), true);
    assert.deepEqual(readdirSync(real), ['sibling']);
    const suffix = `/g3-XXXXXX/gs3-profile-${process.getuid()}-native.sock`;
    const remaining = 103 - Buffer.byteLength(base + '/' + suffix);
    const boundary = join(base, 'é'.repeat(Math.floor(remaining / 2)) + 'x'.repeat(remaining % 2));
    mkdirSync(boundary); writeFileSync(join(boundary, 'sibling'), 'unchanged');
    const ok = run({ ...process.env, GS3_PROFILE_SOCKET_DIR: boundary });
    assert.equal(ok.status, 0); assert.equal(ok.stderr, '');
    const long = join(base, 'é'.repeat(Math.floor(remaining / 2)) + 'x'.repeat(remaining % 2 + 1));
    mkdirSync(long); writeFileSync(join(long, 'sibling'), 'unchanged');
    const rejected = run({ ...process.env, GS3_PROFILE_SOCKET_DIR: long });
    assert.equal(rejected.status, 1); assert.equal(rejected.stdout, '');
    assert.match(rejected.stderr, /socket path.*104.*shorter/i);
    assert.deepEqual(readdirSync(long), ['sibling']);
    assert.equal(readFileSync(join(long, 'sibling'), 'utf8'), 'unchanged');
  } finally { rmSync(base, { recursive: true, force: true }); }
});
test('too long socket root is rejected without touching it', () => {
  const base = mkdtempSync(join(realpathSync('/tmp'), 'g3l-'));
  try {
    const long = join(base, 'x'.repeat(85)); mkdirSync(long);
    writeFileSync(join(long, 'sibling'), 'unchanged');
    const env = { ...process.env, TMPDIR: long };
    delete env.GS3_PROFILE_SOCKET_DIR;
    const defaultResult = run(env);
    assert.equal(defaultResult.status, 0); assert.equal(defaultResult.stderr, '');
    const data = JSON.parse(defaultResult.stdout);
    assert.equal(data.scratch.startsWith(realpathSync('/tmp') + '/'), true);
    assert.equal(data.socketBase, data.scratch);
    assert.equal(existsSync(data.scratch), false);
    assert.deepEqual(readdirSync(long), ['sibling']);
    assert.equal(readFileSync(join(long, 'sibling'), 'utf8'), 'unchanged');
    const result = run({ ...env, GS3_PROFILE_SOCKET_DIR: long });
    assert.equal(result.status, 1); assert.equal(result.stdout, '');
    assert.match(result.stderr, /socket path.*104.*shorter/i);
    assert.deepEqual(readdirSync(long), ['sibling']);
    assert.equal(readFileSync(join(long, 'sibling'), 'utf8'), 'unchanged');
  } finally { rmSync(base, { recursive: true, force: true }); }
});
