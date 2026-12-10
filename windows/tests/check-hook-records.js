// Pipes sample hook payloads into rick.exe --hook and checks the records.
// usage: node check-hook-records.js <rick.exe> <stateDir>
const { spawnSync } = require('child_process');
const fs = require('fs');
const path = require('path');
const crypto = require('crypto');
const assert = require('assert');

const exe = process.argv[2];
const state = process.argv[3];
fs.rmSync(state, { recursive: true, force: true });
fs.mkdirSync(state, { recursive: true });
const env = Object.assign({}, process.env, { RUBIN_STATE_DIR: state });

let failures = 0;
function check(name, fn) {
  try { fn(); console.log('ok   ' + name); }
  catch (e) { failures++; console.log('FAIL ' + name + ': ' + e.message); }
}

function run(args, input, extraEnv) {
  const t0 = Date.now();
  const r = spawnSync(exe, args, { input, env: Object.assign({}, env, extraEnv || {}), windowsHide: true });
  return { code: r.status, stdout: r.stdout.toString(), stderr: r.stderr.toString(), ms: Date.now() - t0 };
}

const PROMPT = 'PRIVATE PROMPT do-not-store';
function hook(event, extra, provider, extraEnv) {
  const payload = Object.assign({
    session_id: 'sess-1', cwd: 'C:\\Users\\someone\\secret-dir\\my-project',
    prompt: PROMPT, transcript_path: 'C:\\Users\\someone\\.claude\\t.jsonl',
    tool_input: { command: 'SECRET-COMMAND' }, hook_event_name: event,
  }, extra || {});
  const args = ['--hook', event];
  if (provider) args.push(provider);
  const r = run(args, JSON.stringify(payload), extraEnv);
  check(event + ' silent exit 0 (' + r.ms + ' ms)', () => {
    assert.strictEqual(r.code, 0); assert.strictEqual(r.stdout, ''); assert.strictEqual(r.stderr, '');
  });
  return r;
}

const key = crypto.createHash('sha256').update('claude:sess-1').digest('hex').slice(0, 24);
const file = path.join(state, 'sessions', key + '.json');
const read = () => JSON.parse(fs.readFileSync(file, 'utf8'));
const agent = (id) => crypto.createHash('sha256').update(id).digest('hex').slice(0, 12);
const sleep = (ms) => Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, ms);

hook('SessionStart', { source: 'startup' });
check('SessionStart record', () => {
  const d = read();
  assert.strictEqual(d.id, key);
  assert.strictEqual(d.project, 'my-project');
  assert.strictEqual(d.phase, 'idle');
  assert.strictEqual(d.detail, 'Connected');
  assert.strictEqual(d.event, 'SessionStart');
  assert.strictEqual(d.provider, 'claude');
  assert.strictEqual(d.fails, 0);
  assert.strictEqual(d.helpers, 0);
  assert.deepStrictEqual(d.agents, []);
  assert.strictEqual(d.timeline.length, 1);
  assert.strictEqual(d.timeline[0][1], 'idle');
});
// Where it runs: the nearest ancestor with a window, as an exe name only, or
// nothing at all (a CI runner has no windows).
const HOST = /^[A-Za-z0-9][A-Za-z0-9 ._()+-]{0,59}\.exe$/i;
check('host is an exe name or absent (' + read().host + ')', () => {
  const d = read();
  if (d.host !== undefined) { assert.ok(HOST.test(d.host), d.host); assert.ok(!/[\\/:]/.test(d.host)); }
});
sleep(5);
hook('UserPromptSubmit');
check('UserPromptSubmit -> working', () => { const d = read(); assert.strictEqual(d.phase, 'working'); assert.strictEqual(d.event, 'UserPromptSubmit'); assert.strictEqual(d.timeline.length, 2); });
sleep(5);
hook('PreToolUse', { tool_name: 'Bash' });
check('PreToolUse keeps working, no new timeline entry', () => { const d = read(); assert.strictEqual(d.phase, 'working'); assert.strictEqual(d.event, 'PreToolUse'); assert.strictEqual(d.timeline.length, 2); });
sleep(5);
hook('SubagentStart', { agent_id: 'agent-a', agent_type: 'Explore' });
hook('SubagentStart', { agent_id: 'agent-b', agent_type: 'Plan' });
hook('SubagentStart', { agent_id: 'agent-a', agent_type: 'Explore' });  // resume: no double count
check('two distinct helpers, phase/event untouched', () => {
  const d = read();
  assert.strictEqual(d.helpers, 2);
  assert.deepStrictEqual(d.agents, [agent('agent-a'), agent('agent-b')]);
  assert.strictEqual(d.phase, 'working');
  assert.strictEqual(d.event, 'PreToolUse');
  assert.strictEqual(d.detail, 'Working');
});
hook('SubagentStart', { agent_type: 'Explore' });  // no agent_id: ignored
check('SubagentStart without agent_id ignored', () => { assert.strictEqual(read().helpers, 2); });
sleep(5);
hook('SubagentStop', { agent_id: 'agent-a', agent_type: 'Explore' });
check('SubagentStop removes one', () => { const d = read(); assert.strictEqual(d.helpers, 1); assert.deepStrictEqual(d.agents, [agent('agent-b')]); });
sleep(5);
hook('PostToolUseFailure', { tool_name: 'Bash', error: 'boom' });
let failedAt;
check('PostToolUseFailure counts', () => { const d = read(); assert.strictEqual(d.fails, 1); failedAt = d.failedAt; assert.ok(failedAt > 1.7e9); assert.strictEqual(d.recoveredAt, undefined); assert.strictEqual(d.helpers, 1); });
sleep(5);
hook('PostToolUse', { tool_name: 'Bash' });
check('PostToolUse recovers', () => { const d = read(); assert.strictEqual(d.fails, 0); assert.strictEqual(d.failedAt, failedAt); assert.ok(d.recoveredAt > failedAt); });
sleep(5);
hook('PermissionRequest', { tool_name: 'Bash' });
check('PermissionRequest -> waiting', () => { const d = read(); assert.strictEqual(d.phase, 'waiting'); assert.strictEqual(d.detail, 'Permission requested'); });
sleep(5);
hook('Notification', { notification_type: 'permission_prompt', message: 'Claude needs your permission' });
check('Notification(permission_prompt) -> waiting', () => { const d = read(); assert.strictEqual(d.phase, 'waiting'); assert.strictEqual(d.detail, 'Permission requested'); assert.strictEqual(d.event, 'Notification'); });
const before = fs.readFileSync(file, 'utf8');
hook('Notification', { notification_type: 'auth_success' });
check('unrelated notification ignored', () => { assert.strictEqual(fs.readFileSync(file, 'utf8'), before); });
sleep(5);
hook('Stop');
check('Stop -> ready', () => { const d = read(); assert.strictEqual(d.phase, 'ready'); assert.strictEqual(d.detail, 'Ready for your review'); });
sleep(5);
hook('SessionEnd', { reason: 'exit' });
check('SessionEnd -> ended, helpers cleared', () => { const d = read(); assert.strictEqual(d.phase, 'ended'); assert.strictEqual(d.helpers, 0); assert.deepStrictEqual(d.agents, []); });
check('timeline phases', () => { const d = read(); assert.deepStrictEqual(d.timeline.map(p => p[1]), ['idle', 'working', 'waiting', 'ready', 'ended']); });
check('no private content stored', () => {
  const text = fs.readFileSync(file, 'utf8');
  for (const bad of ['PRIVATE', 'SECRET', 'someone', 'secret-dir', 'transcript', 'agent-a', 'Explore']) assert.ok(!text.includes(bad), 'found ' + bad);
});
check('record keys', () => {
  const keys = ['id', 'project', 'phase', 'detail', 'updated', 'event', 'provider', 'failedAt', 'recoveredAt', 'fails', 'helpers', 'agents', 'timeline'];
  const d = read();
  assert.deepStrictEqual(Object.keys(d), d.host === undefined ? keys : keys.concat(['host']));
});

// The host rule (session-event.py's): looked up on SessionStart and
// UserPromptSubmit, or while unknown; otherwise kept. RUBIN_TEST_HOST stands
// in for the process walk; it goes through the same validation.
const hostKey = crypto.createHash('sha256').update('claude:sess-host').digest('hex').slice(0, 24);
const readHost = () => JSON.parse(fs.readFileSync(path.join(state, 'sessions', hostKey + '.json'), 'utf8'));
const hostHook = (event, host) => { sleep(5); hook(event, { session_id: 'sess-host' }, null, { RUBIN_TEST_HOST: host }); };
hostHook('SessionStart', 'WindowsTerminal.exe');
check('host recorded on SessionStart', () => assert.strictEqual(readHost().host, 'WindowsTerminal.exe'));
hostHook('PreToolUse', 'Code.exe');
check('host kept on other events', () => assert.strictEqual(readHost().host, 'WindowsTerminal.exe'));
hostHook('UserPromptSubmit', 'Code.exe');
check('host refreshed on UserPromptSubmit', () => assert.strictEqual(readHost().host, 'Code.exe'));
for (const bad of ['C:\\Program Files\\evil\\x.exe', '..\\x.exe', 'x.dll', 'name with "quotes".exe', '.exe', 'a'.repeat(70) + '.exe']) {
  hostHook('UserPromptSubmit', bad);
  check('host rejects ' + JSON.stringify(bad.slice(0, 30)) + ', keeps the last good one', () => assert.strictEqual(readHost().host, 'Code.exe'));
}
hostHook('SessionEnd', '');
check('host kept through the end of the session', () => { const d = readHost(); assert.strictEqual(d.phase, 'ended'); assert.strictEqual(d.host, 'Code.exe'); });
check('no stray temp files', () => { assert.deepStrictEqual(fs.readdirSync(path.join(state, 'sessions')).filter(f => f.endsWith('.tmp')), []); });

// Late writer can't overwrite newer state: covered by timestamps; codex provider separate file.
hook('UserPromptSubmit', { session_id: 'sess-1' }, 'codex');
check('codex provider gets its own record', () => {
  const k2 = crypto.createHash('sha256').update('codex:sess-1').digest('hex').slice(0, 24);
  const d = JSON.parse(fs.readFileSync(path.join(state, 'sessions', k2 + '.json'), 'utf8'));
  assert.strictEqual(d.provider, 'codex'); assert.strictEqual(d.phase, 'working');
});

// Garbage never breaks anything.
const garbage = ['not json', '[]', '{}', '{"session_id":5}', '', '\u0000\u0001', '{"session_id":"x"', '['.repeat(100000), '{"session_id":"x","cwd":' + '['.repeat(5000) + '}'];
for (const g of garbage) {
  const r = run(['--hook', 'Stop'], g);
  check('garbage ' + JSON.stringify(g.slice(0, 20)) + ' -> silent 0', () => { assert.strictEqual(r.code, 0); assert.strictEqual(r.stdout, ''); assert.strictEqual(r.stderr, ''); });
}
const big = run(['--hook', 'Stop'], JSON.stringify({ session_id: 'big', pad: 'x'.repeat(5 * 1024 * 1024) }));
check('oversized payload ignored', () => { assert.strictEqual(big.code, 0); assert.strictEqual(big.stdout, ''); });
const bad = run(['--hook', 'NoSuchEvent'], JSON.stringify({ session_id: 'zzz' }));
const badProvider = run(['--hook', 'Stop', 'gemini'], JSON.stringify({ session_id: 'zzz' }));
const noArgs = run(['--hook'], '{}');
check('unknown event/provider/no event -> silent 0', () => { for (const r of [bad, badProvider, noArgs]) { assert.strictEqual(r.code, 0); assert.strictEqual(r.stdout, ''); } });
check('nothing written for garbage', () => {
  const names = fs.readdirSync(path.join(state, 'sessions')).filter(f => f.endsWith('.json'));
  assert.strictEqual(names.length, 3, names.join(','));
});
const k3 = crypto.createHash('sha256').update('claude:big').digest('hex').slice(0, 24);
check('big not written', () => assert.ok(!fs.existsSync(path.join(state, 'sessions', k3 + '.json'))));

// Concurrency: 16 sessions at once.
const { spawn } = require('child_process');
let pending = 16;
for (let i = 0; i < 16; i++) {
  const p = spawn(exe, ['--hook', 'PreToolUse'], { env, windowsHide: true });
  p.stdin.end(JSON.stringify({ session_id: 'c' + i, cwd: 'C:\\p' + i }));
  p.on('close', () => {
    if (--pending === 0) {
      check('16 concurrent sessions recorded', () => {
        const names = fs.readdirSync(path.join(state, 'sessions')).filter(f => f.endsWith('.json'));
        assert.strictEqual(names.length, 19);
      });
      console.log(failures ? failures + ' FAILED' : 'all passed');
      console.log('sample record: ' + fs.readFileSync(file, 'utf8'));
      process.exitCode = failures ? 1 : 0;
    }
  });
}
