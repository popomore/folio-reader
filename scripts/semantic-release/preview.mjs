import { execFileSync } from 'node:child_process';
import { planUnit, git, digest } from '@popomore/github-actions/release/planner';
import { previewCompatibilityPlan, createTag, verifyBranchTip } from '@popomore/github-actions/release/tags';
import { appendFileSync, readFileSync } from 'node:fs';
import { verifyPreviewRun, verifyPreviewUnit } from './verify-preview.mjs';
import { hasPublishedPreview } from './releases.mjs';

const env = process.env, cwd = process.cwd(), sourceSha = env.SOURCE_SHA, repository = env.GITHUB_REPOSITORY;
if (env.GITHUB_ACTIONS !== 'true' || env.GITHUB_EVENT_NAME !== 'push' || env.GITHUB_REF !== 'refs/heads/main'
    || git(cwd, 'rev-parse', 'HEAD') !== sourceSha || !(env.GH_TOKEN || env.GITHUB_TOKEN)) throw new Error('Preview releases require the tested official main push');
await verifyBranchTip({ repository, branch: 'main', sourceSha }, { token: env.GH_TOKEN || env.GITHUB_TOKEN, apiUrl: env.GITHUB_API_URL });
const manifestPath = '.release/units/folio.json', bytes = readFileSync(manifestPath);
const unit = JSON.parse(bytes);
if (unit.auto_on_main === false) process.exit(0);
const timestamp = git(cwd, 'log', '-1', '--format=%ct', sourceSha);
const existing = git(cwd, 'tag', '--list', `v*.${timestamp}-${sourceSha.slice(0, 7)}`).split('\n').filter(Boolean);
let plan;
if (existing.length) {
  if (existing.length !== 1) throw new Error('Ambiguous preview tags for the tested source');
  plan = JSON.parse(git(cwd, 'for-each-ref', '--format=%(contents)', `refs/tags/${existing[0]}`));
  if (plan.tag !== existing[0] || plan.kind !== 'semantic-release-compatibility' || plan.repository !== repository || plan.source_sha !== sourceSha
      || plan.manifest_sha !== digest(bytes) || plan.unit !== 'folio') throw new Error('Existing preview conflicts with the semantic plan');
} else {
  verifyPreviewUnit(unit);
  const semantic = await planUnit({ cwd, manifestPath, sourceSha, repository, preview: true });
  if (!semantic.tag) { console.log('No release-relevant commits'); process.exit(0); }
  if (semantic.manifest_sha !== digest(bytes) ||
      (semantic.type !== undefined && semantic.type !== unit.type)) throw new Error('Preview differs from the tested manifest');
  plan = { ...previewCompatibilityPlan({ ...semantic, type: unit.type }, timestamp), ci_run_id: env.GITHUB_RUN_ID, workflow_sha: env.GITHUB_WORKFLOW_SHA };
}
const auth = { token: env.GH_TOKEN || env.GITHUB_TOKEN, apiUrl: env.GITHUB_API_URL };
const published = () => hasPublishedPreview({ repository, tag: plan.tag, ...auth });
if (existing.length && await published()) process.exit(0);
verifyPreviewRun(plan, env);
execFileSync('scripts/macos-version', [plan.semantic_version.split('-')[0], `${timestamp}-${sourceSha.slice(0, 7)}`], { stdio: 'pipe' });
await createTag(plan, auth);
if (!existing.length && await published()) process.exit(0);
appendFileSync(env.GITHUB_OUTPUT, `tag=${plan.tag}\nplan-sha256=${digest(JSON.stringify(plan))}\n`);
