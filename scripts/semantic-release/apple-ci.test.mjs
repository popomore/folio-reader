import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { Lexer, Parser, Evaluator, data } from '@actions/expressions';
import { load } from 'js-yaml';

const { jobs } = load(readFileSync('.github/workflows/ci.yml', 'utf8'));
const macStep = jobs.ios.steps.find(step => step.id === 'macos');

function evaluate(source, context, cancelled = false) {
  const { tokens } = new Lexer(source.trim().replace(/^\$\{\{|\}\}$/g, '')).lex();
  const status = { name: 'cancelled', minArgs: 0, maxArgs: 0, call: () => new data.BooleanData(cancelled) };
  const expression = new Parser(tokens, Object.keys(context), [status]).parse();
  return new Evaluator(expression, JSON.parse(JSON.stringify(context), data.reviver), new Map([[status.name, status]])).evaluate().coerceString();
}

function plan({ event = 'push', repository = 'popomore/folio-reader', isPrivate = false,
  enabled = 'true', testflight = 'true', mac = 'true', macEnabled = 'true', release = ['folio'], ci = ['macos', 'ios'] } = {}) {
  const ref = event === 'pull_request' ? 'refs/pull/1/merge' : 'refs/heads/main';
  const github = { event_name: event, ref, repository, event: { repository: { private: isPrivate } } };
  const vars = { FOLIO_TESTFLIGHT_ENABLED: enabled, FOLIO_MACOS_TESTFLIGHT_ENABLED: macEnabled };
  const select = jobs.changes.steps.find(step => step.id === 'testflight-scope');
  const steps = {
    scope: { outputs: { ci: JSON.stringify(ci), release: JSON.stringify(release) } },
    'testflight-scope': { outputs: evaluate(select.if, { github }) === 'true' ? { testflight, 'macos-testflight': mac } : {} },
  };
  const outputs = Object.fromEntries(Object.entries(jobs.changes.outputs).map(([key, value]) =>
    [key, evaluate(value, { github, vars, steps })]));
  const needs = { changes: { outputs }, gate: { result: 'success' } };
  const runs = job => evaluate(job.if, { github, vars, needs }) === 'true';
  const runners = ['macos', 'ios'].filter(id => runs(jobs[id]));
  const shared = runs(macStep);
  assert.equal(shared, runs(jobs.tag) && runs(jobs.testflight));
  needs.tag = runs(jobs.tag) ? { result: 'success', outputs: { tag: 'v1.1.0.123-abcdef0' } } : { result: 'skipped' };
  return { needs, runners, shared, github, vars, runs };
}

test('a dual release checks macOS once on the iOS runner before building iOS', () => {
  const { runners, shared } = plan();
  assert.deepEqual(runners, ['ios']);
  assert.equal(shared, true);
  assert.equal(macStep.run, jobs.macos.steps.find(step => step.name === 'Build and verify macOS').run);
  const device = jobs.ios.steps.findIndex(step => step.run === 'scripts/build-ios device');
  assert.ok(jobs.ios.steps.indexOf(macStep) < device);
});

test('independent checks retain the PR scope and full main coverage outside dual releases', () => {
  for (const options of [{ testflight: 'false', release: [], ci: [] }, { testflight: 'false' }, { release: [] },
    { enabled: 'false' }, { enabled: '' },
    { isPrivate: true }, { repository: 'fork/folio-reader' }, { event: 'workflow_dispatch' }, { event: 'pull_request' }]) {
    const { runners, shared } = plan(options);
    assert.deepEqual(runners, ['macos', 'ios'], JSON.stringify(options));
    assert.equal(shared, false);
  }
  for (const ci of [[], ['ios'], ['macos']]) {
    const { runners, shared } = plan({ event: 'pull_request', ci });
    assert.deepEqual(runners, ci);
    assert.equal(shared, false);
  }
});

test('the gate receives both results even when the standalone macOS job is skipped', () => {
  for (const [mac, ios] of [['success', 'success'], ['failure', 'failure'], ['success', 'failure'], ['', 'failure']]) {
    const { needs } = plan();
    needs.macos = { result: 'skipped' };
    const steps = { macos: { outcome: mac } };
    needs.ios = { result: ios, outputs: { macos: evaluate(jobs.ios.outputs.macos, { steps }) } };
    assert.equal(evaluate(jobs.gate.with.macos, { needs }), mac || 'skipped');
    assert.equal(evaluate(jobs.gate.with.ios, { needs }), ios);
  }
  const { needs } = plan({ event: 'pull_request' });
  needs.macos = { result: 'failure' };
  needs.ios = { result: 'success', outputs: { macos: 'skipped' } };
  assert.equal(evaluate(jobs.gate.with.macos, { needs }), 'failure');
});

test('Mac TestFlight requires the official main gate, a verified tag, an opt-in and Mac changes', () => {
  const mac = jobs['macos-testflight'];
  assert.deepEqual(mac.needs, ['changes', 'gate', 'tag']);
  assert.equal(mac.environment, 'folio-macos-testflight');
  assert.equal(mac.permissions.contents, 'read');
  assert.equal(plan().runs(mac), true);
  assert.equal(plan({ enabled: 'false', testflight: 'false' }).runs(mac), true);
  for (const options of [{ mac: 'false' }, { macEnabled: '' }, { macEnabled: 'false' }, { release: [] },
    { repository: 'fork/folio-reader' }, { event: 'workflow_dispatch' }, { event: 'pull_request' }, { isPrivate: true }]) {
    assert.equal(plan(options).runs(mac), false, JSON.stringify(options));
  }
  const { needs, github, vars, runs } = plan();
  for (const delivery of [jobs.tag, jobs.testflight, jobs.preview, mac]) {
    // An intentionally skipped standalone macOS check must not trigger implicit success().
    assert.equal(runs(delivery), true);
    assert.equal(evaluate(delivery.if, { needs, github, vars }, true), 'false');
  }
  for (const state of ['failure', 'skipped', 'cancelled']) {
    needs.gate.result = state;
    for (const gated of [jobs.testflight, jobs.tag, mac]) assert.equal(runs(gated), false);
  }
  needs.gate.result = 'success';
  needs.tag.outputs.tag = '';
  assert.equal(runs(mac), false);
  needs.tag.outputs.tag = 'v1.1.0.123-abcdef0';
  needs.tag.result = 'failure';
  assert.equal(runs(mac), false);
});
