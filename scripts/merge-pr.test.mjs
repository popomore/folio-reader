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

test('title workflow and merge checks use the same public revision', () => {
  const read = file => readFileSync(new URL('../' + file, import.meta.url), 'utf8');
  const revision = read('.github/workflows/ci-pr-title.yml').match(/github-actions\/pr-title@([a-f0-9]{40})\b/)[1];
  const archive = `https://github.com/popomore/github-actions/archive/${revision}.tar.gz`;
  assert.equal(JSON.parse(read('package.json')).devDependencies['@popomore/merge-tools'], archive);
  const entry = JSON.parse(read('package-lock.json')).packages['node_modules/@popomore/merge-tools'];
  assert.equal(entry.resolved, archive);
  assert.match(entry.integrity, /^sha512-/);
});
