import { execFileSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { readFileSync } from 'node:fs';
import { pathToFileURL } from 'node:url';

const digest = input => createHash('sha256').update(input).digest('hex');

export function verifyPreviewUnit(unit) {
  if (unit.flow !== 'channels' || unit.unit !== 'folio' || unit.type !== 'assets' ||
      unit.branch !== 'main' || unit.auto_on_main !== true || unit.tag_prefix !== 'v' ||
      unit.prerelease !== 'preview' || unit.preview_tag_compatibility !== 'timestamp') {
    throw new Error('Unexpected Folio preview policy');
  }
}

export function verifyPreviewRun(plan, env) {
  // Re-running a job keeps its run ID. A new push of the same commit does not.
  if (!/^[1-9]\d*$/.test(env.GITHUB_RUN_ID ?? '') || plan.ci_run_id !== env.GITHUB_RUN_ID ||
      !/^[a-f0-9]{40}$/.test(env.GITHUB_SHA ?? '') || plan.source_sha !== env.GITHUB_SHA ||
      plan.workflow_sha !== env.GITHUB_SHA || plan.workflow_sha !== env.GITHUB_WORKFLOW_SHA) {
    throw new Error('Preview delivery requires the original CI run and workflow revision');
  }
}

export function verifyPreview(env, cwd = process.cwd()) {
  const { FOLIO_TAG: tag, FOLIO_PLAN_SHA256: expected, GITHUB_SHA: sha } = env;
  if (env.GITHUB_EVENT_NAME !== 'push' || env.GITHUB_REF !== 'refs/heads/main' ||
      !/^[0-9a-f]{40}$/.test(sha) || !/^[0-9a-f]{64}$/.test(expected)) {
    throw new Error('Preview delivery requires the tested main push and its plan digest');
  }
  const git = (...args) => execFileSync('git', args, { cwd, encoding: 'utf8' }).trim();
  const match = /^v(\d+\.\d+\.\d+)\.([1-9]\d{0,11})-([0-9a-f]{7})$/.exec(tag);
  if (!match || match[3] !== sha.slice(0, 7) || git('rev-parse', 'HEAD') !== sha ||
      git('show', '-s', '--format=%ct', sha) !== match[2]) throw new Error('Preview tag differs from the tested commit');
  const ref = 'refs/tags/' + tag;
  if (git('cat-file', '-t', ref) !== 'tag' || git('rev-parse', ref + '^{commit}') !== sha) {
    throw new Error('Expected the immutable annotated preview tag');
  }
  const plan = JSON.parse(git('for-each-ref', '--format=%(contents)', ref));
  verifyPreviewRun(plan, env);
  const manifest = '.release/units/folio.json';
  const bytes = readFileSync(cwd + '/' + manifest);
  const unit = JSON.parse(bytes);
  // Historical annotated previews predate the channel and type fields.
  if (unit.flow !== undefined) verifyPreviewUnit(unit);
  const historical = unit.flow === undefined && plan.type === undefined;
  const semantic = /^(\d+\.\d+\.\d+)-preview\.[1-9]\d*$/.exec(plan.semantic_version);
  if (digest(JSON.stringify(plan)) !== expected || plan.kind !== 'semantic-release-compatibility' ||
      unit.type !== 'assets' || (!historical && plan.type !== unit.type) ||
      plan.repository !== env.GITHUB_REPOSITORY || plan.unit !== 'folio' ||
      plan.manifest_path !== manifest || plan.manifest_sha !== digest(bytes) || unit.auto_on_main !== true ||
      plan.channel !== 'timestamp' || plan.tag !== tag || plan.version !== match[1] + '-' + match[2] + '.g' + match[3] ||
      plan.semantic_tag !== 'v' + plan.semantic_version || semantic?.[1] !== match[1]) throw new Error('Preview differs from the original semantic plan');
  return plan;
}
if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) verifyPreview(process.env);
