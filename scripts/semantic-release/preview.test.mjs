import test from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { previewCompatibilityPlan } from '@popomore/github-actions/release/tags';

test('semantic preview versions retain the existing installed-client tag and asset format', () => {
  const plan = previewCompatibilityPlan({ version: '1.1.0-preview.12', tag: 'v1.1.0-preview.12', channel: 'prerelease', source_sha: 'a'.repeat(40) }, '1793840000');
  assert.equal(plan.tag, 'v1.1.0.1793840000-aaaaaaa');
  assert.equal(plan.version, '1.1.0-1793840000.gaaaaaaa');
  assert.equal(plan.semantic_version, '1.1.0-preview.12');
  assert.equal(plan.kind, 'semantic-release-compatibility');
});
test('preview publication rejects PR context before any tag or dispatch write', () => {
  const result = spawnSync(process.execPath, ['scripts/semantic-release/preview.mjs'], {
    env: { ...process.env, GITHUB_ACTIONS: 'true', GITHUB_EVENT_NAME: 'pull_request', GITHUB_REF: 'refs/pull/1/merge' }, encoding: 'utf8' });
  assert.notEqual(result.status, 0); assert.match(result.stderr, /tested official main push/);
});

import { hasPublishedPreview } from './releases.mjs';
test('preview recovery looks up the exact release tag without buffering the release history', async () => {
  const identity = { repository: 'fixture/folio', tag: 'v1.1.0.1793840000-aaaaaaa', token: 'fixture-token' };
  const fetchImpl = async (url, options) => {
    assert.equal(url, 'https://api.github.com/repos/fixture/folio/releases/tags/' + identity.tag);
    assert.equal(options.headers.Authorization, 'Bearer fixture-token');
    return Response.json({ tag_name: identity.tag, draft: false, prerelease: true, immutable: true, body: 'x'.repeat(2 * 1024 * 1024) });
  };
  assert.equal(await hasPublishedPreview(identity, { fetchImpl }), true);
  for (const change of [{ draft: true }, { prerelease: false }, { immutable: false }, { tag_name: 'other' }]) {
    assert.equal(await hasPublishedPreview(identity, { fetchImpl: async () => Response.json({ tag_name: identity.tag, draft: false, prerelease: true, immutable: true, ...change }) }), false);
  }
  assert.equal(await hasPublishedPreview(identity, { fetchImpl: async () => new Response('', { status: 404 }) }), false);
  await assert.rejects(hasPublishedPreview(identity, { fetchImpl: async () => new Response('', { status: 403 }) }), /HTTP 403/);
});

import { execFileSync } from 'node:child_process';
import { mkdtempSync, mkdirSync, rmSync, writeFileSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { tmpdir } from 'node:os';
import { digest } from '@popomore/github-actions/release/planner';
import { verifyPreview } from './verify-preview.mjs';

test('new Folio previews require the explicit assets channel policy', async () => {
  const { verifyPreviewUnit } = await import('./verify-preview.mjs');
  const unit = JSON.parse(readFileSync('.release/units/folio.json'));
  assert.equal(unit.auto_on_release, false);
  verifyPreviewUnit(unit);
  for (const patch of [{ flow: undefined }, { type: 'image' }, { branch: 'release' }, { unit: 'other' },
    { prerelease: undefined }, { preview_tag_compatibility: undefined }, { auto_on_main: 'false' }]) {
    assert.throws(() => verifyPreviewUnit({ ...unit, ...patch }), /preview policy/);
  }
});

test('the called preview must match the exact tested source, channel, manifest and recorded plan', t => {
  const cwd = mkdtempSync(join(tmpdir(), 'folio-channel-'));
  t.after(() => rmSync(cwd, { recursive: true, force: true }));
  const git = (...args) => execFileSync('git', args, { cwd, encoding: 'utf8' }).trim();
  git('init', '-q');
  git('config', 'user.name', 'Test');
  git('config', 'user.email', 'test@example.invalid');
  git('config', 'commit.gpgsign', 'false');
  git('config', 'tag.gpgsign', 'false');
  const manifest = '.release/units/folio.json';
  mkdirSync(join(cwd, '.release/units'), { recursive: true });
  const bytes = readFileSync(manifest);
  writeFileSync(join(cwd, manifest), bytes);
  git('add', manifest);
  git('commit', '-qm', 'fixture');
  const sha = git('rev-parse', 'HEAD');
  const plan = previewCompatibilityPlan({ unit: 'folio', type: 'assets', version: '1.1.0-preview.12', tag: 'v1.1.0-preview.12',
    repository: 'fixture/folio', manifest_sha: digest(bytes), manifest_path: manifest, channel: 'prerelease',
    source_sha: sha, ci_run_id: '42', workflow_sha: sha, notes: 'Line one\nLine two' }, git('log', '-1', '--format=%ct'));
  git('tag', '-a', plan.tag, '-m', JSON.stringify(plan));
  const env = { GITHUB_EVENT_NAME: 'push', GITHUB_REF: 'refs/heads/main', GITHUB_SHA: sha,
    GITHUB_RUN_ID: '42', GITHUB_WORKFLOW_SHA: sha, GITHUB_REPOSITORY: plan.repository, FOLIO_TAG: plan.tag, FOLIO_PLAN_SHA256: digest(JSON.stringify(plan)) };
  assert.deepEqual(verifyPreview(env, cwd), plan);
  assert.deepEqual(verifyPreview({ ...env, GITHUB_RUN_ATTEMPT: '2' }, cwd), plan);
  for (const patch of [{ GITHUB_RUN_ID: '43' }, { GITHUB_RUN_ID: undefined },
    { GITHUB_WORKFLOW_SHA: 'a'.repeat(40) }, { GITHUB_WORKFLOW_SHA: undefined }]) {
    assert.throws(() => verifyPreview({ ...env, ...patch }, cwd), /original CI run/);
  }
  for (const patch of [{ GITHUB_EVENT_NAME: 'workflow_dispatch' }, { GITHUB_REF: 'refs/tags/' + plan.tag },
    { FOLIO_PLAN_SHA256: '0'.repeat(64) }, { GITHUB_REPOSITORY: 'other/repo' }, { GITHUB_SHA: 'a'.repeat(40) }]) {
    assert.throws(() => verifyPreview({ ...env, ...patch }, cwd));
  }
  const mismatch = { ...plan, type: 'image' };
  git('tag', '-fa', plan.tag, '-m', JSON.stringify(mismatch));
  assert.throws(() => verifyPreview({ ...env, FOLIO_PLAN_SHA256: digest(JSON.stringify(mismatch)) }, cwd), /original semantic plan/);
  git('tag', '-fa', plan.tag, '-m', JSON.stringify(plan));
  // Replay the actual tag step with no remote writes or signing tools.
  const fixture = join(cwd, 'api.mjs'), output = join(cwd, 'outputs');
  writeFileSync(fixture, `
    globalThis.fetch = async (url, { method = 'GET' }) => {
      if (method !== 'GET') throw new Error('Unexpected remote write');
      if (url.endsWith('/git/ref/heads/main')) return Response.json({object:{type:'commit',sha:process.env.GITHUB_SHA}});
      if (url.endsWith('/releases/tags/' + process.env.FOLIO_TAG)) {
        if (!process.env.PUBLISHED) return new Response(null, {status:404});
        return Response.json({tag_name:process.env.FOLIO_TAG,draft:false,prerelease:true,immutable:true});
      }
      throw new Error('Unexpected tag operation');
    };
  `);
  const replay = published => spawnSync(process.execPath, ['--import', fixture, join(process.cwd(), 'scripts/semantic-release/preview.mjs')], {
    cwd, encoding: 'utf8', env: { ...env, PATH: process.env.PATH, GITHUB_ACTIONS: 'true', GH_TOKEN: 'fixture',
      SOURCE_SHA: sha, GITHUB_OUTPUT: output, GITHUB_RUN_ID: '43', PUBLISHED: published ? '1' : '' }
  });
  writeFileSync(output, '');
  const pending = replay(false);
  assert.notEqual(pending.status, 0);
  assert.match(pending.stderr, /original CI run/);
  const complete = replay(true);
  assert.equal(complete.status, 0, complete.stderr);
  assert.equal(readFileSync(output, 'utf8'), '');
  writeFileSync(join(cwd, manifest), '{}');
  assert.throws(() => verifyPreview(env, cwd), /original semantic plan/);
});

test('CI directly calls macOS packaging and dispatch stays read-only', () => {
  const workflow = readFileSync('.github/workflows/release-macos.yml', 'utf8');
  const ci = readFileSync('.github/workflows/ci.yml', 'utf8');
  assert.match(ci, /needs: tag[\s\S]*uses: \.\/\.github\/workflows\/release-macos.yml/);
  assert.doesNotMatch(ci, /actions: write|NOTARY_KEY/);
  assert.doesNotMatch(ci, /uses: \.\/\.github\/workflows\/release-macos\.yml[\s\S]*?secrets:/);
  assert.doesNotMatch(workflow, /workflow_call:[\s\S]*?secrets:/);
  assert.doesNotMatch(workflow, /publish-preview/);
  assert.match(workflow, /tags: \['v\*', '!v\*-\*'\]/);
  assert.match(workflow, /release:\n    if: .*github.event_name == 'push'/);
  assert.match(workflow, /inspect:[\s\S]*?contents: write[\s\S]*?stage-macos-release inspect/);
  assert.match(workflow, /Validate signing credentials before compiling/);
  assert.match(workflow, /Remove temporary signing material\n        if: always\(\)/);
  assert.match(workflow, /publish:\n    needs: \[source, inspect, release\][\s\S]*?runs-on: ubuntu-latest[\s\S]*?stage-macos-release inspect/);
  assert.doesNotMatch(readFileSync('scripts/semantic-release/preview.mjs', 'utf8'), /'workflow', 'run'/);
});

test('a main push records a typed Folio plan that the signing checkout can verify', t => {
  const cwd = mkdtempSync(join(tmpdir(), 'folio-preview-'));
  t.after(() => rmSync(cwd, { recursive: true, force: true }));
  const git = (...args) => execFileSync('git', ['-c', 'commit.gpgsign=false', '-c', 'tag.gpgsign=false',
    '-c', 'user.name=Test', '-c', 'user.email=test@example.invalid', ...args], { cwd, encoding: 'utf8' }).trim();
  git('init', '-q', '-b', 'main');
  mkdirSync(join(cwd, '.release/units'), { recursive: true });
  mkdirSync(join(cwd, 'scripts'));
  for (const path of ['.release/units/folio.json', 'scripts/macos-version']) {
    writeFileSync(join(cwd, path), readFileSync(path), { mode: 0o755 });
  }
  git('add', '.');
  git('commit', '-qm', 'chore: seed');
  git('tag', 'v1.0.0');
  writeFileSync(join(cwd, 'scripts/change'), 'fixture');
  git('add', '.');
  git('commit', '-qm', 'fix: improve navigation');
  const sha = git('rev-parse', 'HEAD');
  const fixture = join(cwd, 'api.mjs');
  writeFileSync(fixture, `
    import { writeFileSync } from 'node:fs';
    let annotation, ref;
    globalThis.fetch = async (url, { method = 'GET', body }) => {
      if (method === 'GET' && url.endsWith('/git/ref/heads/main'))
        return Response.json({ object: { type: 'commit', sha: process.env.GITHUB_SHA } });
      if (method === 'GET' && url.includes('/git/ref/tags/'))
        return ref ? Response.json({ object: { type: 'tag', sha: ref.sha } }) : new Response(null, { status: 404 });
      if (method === 'POST' && url.endsWith('/git/tags') && !annotation) {
        annotation = JSON.parse(body);
        writeFileSync('annotation.json', annotation.message);
        return Response.json({ sha: 'f'.repeat(40) });
      }
      if (method === 'POST' && url.endsWith('/git/refs') && !ref) return Response.json(ref = JSON.parse(body));
      if (method === 'GET' && url.endsWith('/git/tags/' + ref.sha))
        return Response.json({ message: annotation.message, object: { type: 'commit', sha: annotation.object } });
      if (method === 'GET' && url.includes('/releases/tags/')) return new Response(null, { status: 404 });
      throw new Error('Unexpected request');
    };
  `);
  const env = { PATH: process.env.PATH, GITHUB_ACTIONS: 'true', GITHUB_EVENT_NAME: 'push', GITHUB_REF: 'refs/heads/main',
    GITHUB_REPOSITORY: 'fixture/folio', GITHUB_SHA: sha, GITHUB_WORKFLOW_SHA: sha, GITHUB_RUN_ID: '42',
    SOURCE_SHA: sha, GH_TOKEN: 'fixture', GITHUB_OUTPUT: join(cwd, 'outputs') };
  execFileSync(process.execPath, ['--import', fixture, join(process.cwd(), 'scripts/semantic-release/preview.mjs')], { cwd, env });
  const plan = JSON.parse(readFileSync(join(cwd, 'annotation.json')));
  assert.equal(plan.type, 'assets');
  assert.equal(plan.semantic_version, '1.0.1-preview.1');
  const outputs = Object.fromEntries(readFileSync(env.GITHUB_OUTPUT, 'utf8').trim().split('\n').map(line => line.split('=')));
  git('tag', '-a', plan.tag, '-m', JSON.stringify(plan));
  assert.deepEqual(verifyPreview({ ...env, FOLIO_TAG: outputs.tag, FOLIO_PLAN_SHA256: outputs['plan-sha256'] }, cwd), plan);
});
