// Checks rick.exe --hooks add|remove|status against temp settings files.
// usage: node check-hook-wiring.js <rick.exe> <tempDir>
const { spawnSync } = require('child_process');
const fs = require('fs');
const path = require('path');
const assert = require('assert');

const exe = process.argv[2];
const dir = process.argv[3];
fs.rmSync(dir, { recursive: true, force: true });
fs.mkdirSync(dir, { recursive: true });
let failures = 0;
function check(name, fn) {
  try { fn(); console.log('ok   ' + name); } catch (e) { failures++; console.log('FAIL ' + name + ': ' + e.message); }
}
function run(file, args) {
  const env = Object.assign({}, process.env, { RUBIN_HOOKS_SETTINGS: file, RUBIN_HOOKS_MARKER_DIR: dir });
  const r = spawnSync(exe, ['--hooks'].concat(args), { env, windowsHide: true });
  return { code: r.status, out: r.stdout.toString() };
}
const exePath = path.resolve(exe);
const ours = (h) => Array.isArray(h.args) && h.args.length === 3 && h.args[0] === '--hook' && /rick\.exe"?$/i.test(h.command) || /# rubin-buddy$/.test(h.command || '');

// A user's own hooks, including one that mentions rubin-buddy and rick.exe
// but isn't Otto's, sharing a group with nothing of ours yet.
const userHook = { type: 'command', command: 'echo custom-rubin-buddy rick.exe --hook Stop' };
const userExec = { type: 'command', command: 'C:\\tools\\rick.exe', args: ['--hook', 'Stop'] };  // wrong shape: not ours
const original = {
  theme: 'dark',
  model: 'opus',
  cleanupPeriodDays: 30,
  ratio: 1.50,
  name: 'Gonz\u00e1lez \u2014 caf\u00e9 \ud83d\ude00',
  permissions: { allow: ['Bash(npm test)'], deny: [] },
  hooks: {
    Stop: [{ hooks: [userHook, userExec] }],
    PreToolUse: [{ matcher: 'Bash', hooks: [{ type: 'command', command: 'C:\\guard.exe', timeout: 5 }] }],
    CustomEvent: [],
  },
};
const originalText = JSON.stringify(original, null, 2).replace('"ratio": 1.5', '"ratio": 1.50') + '\n';

for (const provider of ['claude', 'codex']) {
  const file = path.join(dir, provider + '.json');
  fs.writeFileSync(file, originalText);
  const extra = provider === 'codex' ? ['--codex'] : [];
  check(provider + ' status before: not wired (exit 1)', () => assert.strictEqual(run(file, ['status'].concat(extra)).code, 1));
  const first = run(file, ['add'].concat(extra));
  check(provider + ' add exit 0', () => assert.strictEqual(first.code, 0, first.out));
  const afterFirst = fs.readFileSync(file, 'utf8');
  const second = run(file, ['add'].concat(extra));
  check(provider + ' second add exit 0, reports 0 changes', () => { assert.strictEqual(second.code, 0); assert.ok(/Wired 0 hook/.test(second.out), second.out); });
  check(provider + ' add is idempotent (file unchanged)', () => assert.strictEqual(fs.readFileSync(file, 'utf8'), afterFirst));
  const data = JSON.parse(afterFirst);
  const events = provider === 'codex'
    ? ['SessionStart', 'UserPromptSubmit', 'PreToolUse', 'PostToolUse', 'Stop', 'SessionEnd', 'PermissionRequest', 'Interrupt']
    : ['SessionStart', 'UserPromptSubmit', 'PreToolUse', 'PostToolUse', 'PostToolUseFailure', 'Notification', 'Stop', 'SessionEnd', 'PermissionRequest', 'SubagentStart', 'SubagentStop'];
  check(provider + ' exactly one Otto entry per event', () => {
    for (const evt of events) {
      const mine = data.hooks[evt].flatMap(g => g.hooks).filter(ours);
      assert.strictEqual(mine.length, 1, evt);
      const h = mine[0];
      assert.strictEqual(h.async, true); assert.strictEqual(h.timeout, 2);
      if (provider === 'claude') {
        assert.strictEqual(h.command, exePath);
        assert.deepStrictEqual(h.args, ['--hook', evt, 'claude']);
      } else {
        assert.ok(/^\S+rick\.exe --hook /.test(h.command) && h.command.endsWith(evt + ' codex  # rubin-buddy'), h.command);
      }
    }
    assert.deepStrictEqual(Object.keys(data.hooks).filter(k => !events.includes(k)).sort(), ['CustomEvent']);
  });
  if (provider === 'claude') {
    check('Notification has the permission/idle matcher', () => {
      const g = data.hooks.Notification.find(g => g.hooks.some(ours));
      assert.strictEqual(g.matcher, 'permission_prompt|idle_prompt');
    });
  }
  check(provider + ' user hooks and settings preserved', () => {
    assert.deepStrictEqual(data.hooks.Stop[0], { hooks: [userHook, userExec] });
    assert.deepStrictEqual(data.hooks.PreToolUse[0], original.hooks.PreToolUse[0]);
    assert.strictEqual(data.name, original.name);
    assert.ok(afterFirst.includes('"ratio": 1.50'), 'number respelled');
    assert.deepStrictEqual(data.permissions, original.permissions);
  });
  const backup = file + '.rubin-bak';
  check(provider + ' backup written once, holds the original', () => assert.strictEqual(fs.readFileSync(backup, 'utf8'), originalText));
  check(provider + ' status after add: wired (exit 0)', () => assert.strictEqual(run(file, ['status'].concat(extra)).code, 0));

  const removed = run(file, ['remove'].concat(extra));
  check(provider + ' remove exit 0', () => assert.strictEqual(removed.code, 0, removed.out));
  check(provider + ' remove restores the original exactly (deep)', () => {
    const back = JSON.parse(fs.readFileSync(file, 'utf8'));
    assert.deepStrictEqual(back, original);
    assert.ok(fs.readFileSync(file, 'utf8').includes('"ratio": 1.50'));
  });
  check(provider + ' remove twice is a no-op', () => {
    const before = fs.readFileSync(file, 'utf8');
    const again = run(file, ['remove'].concat(extra));
    assert.strictEqual(again.code, 0);
    assert.strictEqual(fs.readFileSync(file, 'utf8'), before);
  });
  check(provider + ' backup untouched after more changes', () => {
    run(file, ['add'].concat(extra));
    run(file, ['remove'].concat(extra));
    assert.strictEqual(fs.readFileSync(backup, 'utf8'), originalText);
  });
  check(provider + ' declined marker written on remove', () => assert.ok(fs.existsSync(path.join(dir, '.hooks-' + provider + '-declined'))));
}
check('claude remove also writes .hooks-declined', () => assert.ok(fs.existsSync(path.join(dir, '.hooks-declined'))));
const reAdd = run(path.join(dir, 'claude.json'), ['add']);
check('add clears declined markers', () => { assert.ok(!fs.existsSync(path.join(dir, '.hooks-declined'))); assert.ok(!fs.existsSync(path.join(dir, '.hooks-claude-declined'))); });

// Fresh file: created, only Otto's hooks.
const fresh = path.join(dir, 'sub', 'fresh.json');
const r1 = run(fresh, ['add']);
check('missing file is created on add', () => { assert.strictEqual(r1.code, 0); assert.ok(JSON.parse(fs.readFileSync(fresh, 'utf8')).hooks.Stop); });
run(fresh, ['remove']);
check('removing from an Otto-only file leaves {}', () => assert.deepStrictEqual(JSON.parse(fs.readFileSync(fresh, 'utf8')), {}));
const missing = path.join(dir, 'nope', 'missing.json');
const r2 = run(missing, ['remove']);
check('remove on a missing file creates nothing', () => { assert.strictEqual(r2.code, 0); assert.ok(!fs.existsSync(missing)); });

// Broken or odd files are left alone.
const broken = path.join(dir, 'broken.json');
fs.writeFileSync(broken, '{ "theme": "dark", ');
const r3 = run(broken, ['add']);
check('unreadable JSON: exit 1, file untouched', () => { assert.strictEqual(r3.code, 1); assert.strictEqual(fs.readFileSync(broken, 'utf8'), '{ "theme": "dark", '); });
const arr = path.join(dir, 'array.json');
fs.writeFileSync(arr, '[1,2]');
const r4 = run(arr, ['add']);
check('non-object JSON: exit 1, untouched', () => { assert.strictEqual(r4.code, 1); assert.strictEqual(fs.readFileSync(arr, 'utf8'), '[1,2]'); });
const bom = path.join(dir, 'bom.json');
fs.writeFileSync(bom, '\ufeff{"theme":"light"}');
const r5 = run(bom, ['add']);
check('BOM-prefixed settings are read', () => { assert.strictEqual(r5.code, 0, r5.out); assert.strictEqual(JSON.parse(fs.readFileSync(bom, 'utf8')).theme, 'light'); });

console.log('\nsample add output:\n' + reAdd.out);
console.log('sample entries:\n' + JSON.stringify(JSON.parse(fs.readFileSync(path.join(dir, 'claude.json'), 'utf8')).hooks.Notification, null, 2));
console.log(failures ? failures + ' FAILED' : 'all passed');
process.exitCode = failures ? 1 : 0;
