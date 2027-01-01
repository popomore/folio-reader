import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { run, validatePolicy } from '@popomore/merge-tools/merge-pr';
import { policy } from './merge-pr.mjs';

test('Folio requires both Actions checks and reviewed merge pins', () => {
  assert.equal(validatePolicy(policy).repository, 'popomore/folio-reader');
  assert.deepEqual(policy.checks, ['CI gate / gate', 'pr-title'].map(context => ({ context, integration_id: 15368 })));
  assert.throws(() => run(policy, ['33', '--merge'], {}), /requires --expected-head and --expected-base/);
  assert.throws(() => run(policy, ['other/repo', '33'], {}), /Usage/);
});

test('title workflow and merge checks follow first-party pinning rules', () => {
  const read = file => readFileSync(new URL('../' + file, import.meta.url), 'utf8');
  assert.match(read('.github/workflows/ci-pr-title.yml'), /popomore\/github-actions\/pr-title@(?:[a-f0-9]{40}|v(?:0|[1-9]\d*))\b/);
  const archive = JSON.parse(read('package.json')).devDependencies['@popomore/merge-tools'];
  assert.match(archive, /^https:\/\/github\.com\/popomore\/github-actions\/archive\/[a-f0-9]{40}\.tar\.gz$/);
  const entry = JSON.parse(read('package-lock.json')).packages['node_modules/@popomore/merge-tools'];
  assert.equal(entry.resolved, archive);
  assert.match(entry.integrity, /^sha512-/);
});
