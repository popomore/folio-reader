import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { load } from 'js-yaml';

const { jobs } = load(readFileSync('.github/workflows/ci.yml', 'utf8'));

test('CI runs independent macOS and iOS checks without embedded release jobs', () => {
  assert.ok(jobs.macos);
  assert.ok(jobs.ios);
  assert.ok(jobs.gate);
  assert.equal(jobs.tag, undefined);
  assert.equal(jobs.preview, undefined);
  assert.equal(jobs.testflight, undefined);
  assert.equal(jobs.macos.if, "contains(fromJSON(needs.changes.outputs.ci), 'macos')");
  assert.deepEqual(jobs.ios.needs, ['changes', 'macos']);
  assert.match(jobs.ios.if, /needs\.macos\.result == 'success' \|\| needs\.macos\.result == 'skipped'/);
  assert.match(jobs.ios.if, /contains\(fromJSON\(needs\.changes\.outputs\.ci\), 'ios'\)/);
  assert.equal(jobs.gate.with.macos, '${{ needs.macos.result }}');
  assert.equal(jobs.gate.with.ios, '${{ needs.ios.result }}');
});
