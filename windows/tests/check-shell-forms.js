// Runs Rick's Codex shell-form command through cmd, PowerShell and Git Bash
// (the way a hook runner would: piped stdin, hidden window), and the stray
// no-args launch an old Claude Code would make, and checks the records.
// usage: node check-shell-forms.js <rick.exe> <tempDir>
const { spawnSync, spawn } = require('child_process');
const fs = require('fs');
const path = require('path');
const crypto = require('crypto');

const exe = path.resolve(process.argv[2]);
const dir = process.argv[3];
fs.rmSync(dir, { recursive: true, force: true });
fs.mkdirSync(dir, { recursive: true });
const settings = path.join(dir, 'hooks.json');
const state = path.join(dir, 'state');
const env = Object.assign({}, process.env, { RUBIN_HOOKS_SETTINGS: settings, RUBIN_HOOKS_MARKER_DIR: dir, RUBIN_STATE_DIR: state });
spawnSync(exe, ['--hooks', 'add', '--codex'], { env, windowsHide: true });
const command = JSON.parse(fs.readFileSync(settings, 'utf8')).hooks.Stop[0].hooks[0].command;
console.log('codex command: ' + command);

let failures = 0;
const shells = [
  ['cmd', 'cmd.exe', ['/d', '/s', '/c', command]],
  ['powershell', 'powershell.exe', ['-NoProfile', '-NonInteractive', '-Command', command]],
  ['git-bash', 'C:\\Program Files\\Git\\bin\\bash.exe', ['-c', command]],
];
for (const [name, file, args] of shells) {
  const id = 'shell-' + name;
  const r = spawnSync(file, args, { env, windowsHide: true, input: JSON.stringify({ session_id: id, cwd: 'C:\\work\\' + name }) });
  const key = crypto.createHash('sha256').update('codex:' + id).digest('hex').slice(0, 24);
  const rec = path.join(state, 'sessions', key + '.json');
  const ok = r.status === 0 && fs.existsSync(rec) && JSON.parse(fs.readFileSync(rec, 'utf8')).phase === 'ready';
  if (!ok) failures++;
  console.log((ok ? 'ok   ' : 'FAIL ') + name + ' runs the Codex hook (exit ' + r.status + ', out ' + JSON.stringify((r.stdout + r.stderr).toString().trim().slice(0, 200)) + ')');
}

// Old Claude Code without exec form: runs `command` alone, JSON on stdin.
const t0 = Date.now();
const stray = spawn(exe, [], { env, windowsHide: true, stdio: ['pipe', 'pipe', 'pipe'] });
stray.stdin.end(JSON.stringify({ session_id: 'old-cc', cwd: 'C:\\x' }));
const timer = setTimeout(() => { stray.kill(); }, 5000);
stray.on('close', (code, signal) => {
  clearTimeout(timer);
  const ok = code === 0 && signal === null && Date.now() - t0 < 4000;
  if (!ok) failures++;
  console.log((ok ? 'ok   ' : 'FAIL ') + 'bare rick.exe with a hook payload on stdin exits at once (code ' + code + ', signal ' + signal + ', ' + (Date.now() - t0) + ' ms)');
  console.log(failures ? failures + ' FAILED' : 'all passed');
  process.exitCode = failures ? 1 : 0;
});
