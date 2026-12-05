#!/usr/bin/env python3
"""Real subprocess checks: cross-session isolation, hook merging, and privacy."""
import concurrent.futures
import importlib.util
import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location('session_event', ROOT / 'session-event.py')
adapter = importlib.util.module_from_spec(spec)
spec.loader.exec_module(adapter)

class SessionTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.base = Path(self.temp.name)

    def event(self, identity, event, provider='claude', host=None, **extra):
        host = host or {}
        payload = dict(session_id=identity, cwd='/private/work/project', prompt='PRIVATE PROMPT',
                       transcript_path='/private/transcript.jsonl', **extra)
        result = subprocess.run(['sh', str(ROOT / 'state.sh'), 'event', event, provider],
            input=json.dumps(payload), text=True, capture_output=True,
            env=self.env(**host))
        self.assertEqual((result.returncode, result.stdout, result.stderr), (0, '', ''))

    def env(self, **extra):
        # Each check decides for itself which app the session "runs in".
        env = {k: v for k, v in os.environ.items() if k not in ('__CFBundleIdentifier', 'TERM_PROGRAM')}
        return dict(env, RUBIN_STATE_DIR=str(self.base), **extra)

    def files(self):
        return [json.loads(p.read_text()) for p in (self.base / 'sessions').glob('*.json')]

    def test_wait_survives_other_session_completion_and_provider_collision(self):
        self.event('same', 'Notification', notification_type='permission_prompt')
        self.event('other', 'Stop')
        self.event('same', 'UserPromptSubmit', provider='codex')
        states = self.files()
        self.assertEqual(len(states), 3)
        self.assertEqual(sorted(s['phase'] for s in states), ['ready', 'waiting', 'working'])
        self.event('same', 'PostToolUse')
        self.assertEqual(sorted(s['phase'] for s in self.files()), ['ready', 'working', 'working'])

    def test_ignores_unrelated_notifications_and_never_saves_content(self):
        self.event('private-id', 'Notification', notification_type='auth_success')
        self.assertFalse((self.base / 'sessions').exists())
        self.event('private-id', 'PreToolUse')
        data = self.files()[0]
        self.assertEqual(set(data), {'id','project','phase','detail','updated','event','provider','fails',
                                     'agents','helpers','timeline'})
        self.assertNotIn('private', json.dumps(data))
        self.assertEqual(data['project'], 'project')

    def test_failures_and_recovery_are_times_only(self):
        payload = {'session_id': 'abc', 'cwd': '/project', 'tool_input': {'command': 'SECRET'}}
        adapter.record(self.base, 'PostToolUseFailure', payload, timestamp=100)
        adapter.record(self.base, 'PostToolUseFailure', payload, timestamp=101)
        data = self.files()[0]
        self.assertEqual((data['fails'], data['failedAt']), (2, 101))
        self.assertNotIn('recoveredAt', data)
        adapter.record(self.base, 'PostToolUse', payload, timestamp=102)
        data = self.files()[0]
        self.assertEqual((data['fails'], data['failedAt'], data['recoveredAt']), (0, 101, 102))
        adapter.record(self.base, 'PostToolUse', payload, timestamp=103)  # no failure to recover from
        self.assertEqual(self.files()[0]['recoveredAt'], 102)
        self.assertNotIn('SECRET', json.dumps(self.files()))

    def test_helpers_are_a_set_and_never_change_the_phase(self):
        payload = {'session_id': 'abc', 'cwd': '/project'}
        adapter.record(self.base, 'PreToolUse', payload, timestamp=100, environ={})
        sub = lambda event, agent, t: adapter.record(self.base, event, dict(payload, agent_id=agent,
            agent_type='Explore'), timestamp=t, environ={})
        sub('SubagentStart', 'agent-one', 101)
        sub('SubagentStart', 'agent-one', 102)  # a resume fires SubagentStart again
        sub('SubagentStart', 'agent-two', 103)
        data = self.files()[0]
        self.assertEqual((data['helpers'], data['phase'], data['event']), (2, 'working', 'PreToolUse'))
        self.assertNotIn('agent-one', json.dumps(data))
        self.assertNotIn('Explore', json.dumps(data))
        adapter.record(self.base, 'Notification', dict(payload, notification_type='permission_prompt'),
                       timestamp=104, environ={})
        sub('SubagentStop', 'agent-one', 105)
        data = self.files()[0]
        self.assertEqual((data['helpers'], data['phase'], data['detail']), (1, 'waiting', 'Permission requested'))
        sub('SubagentStop', 'never-started', 106)
        self.assertEqual(self.files()[0]['helpers'], 1)
        adapter.record(self.base, 'SubagentStart', payload, timestamp=107, environ={})  # no agent_id
        self.assertEqual(self.files()[0]['updated'], 106)
        adapter.record(self.base, 'SessionEnd', payload, timestamp=108, environ={})
        self.assertEqual((self.files()[0]['helpers'], self.files()[0]['agents']), (0, []))

    def test_timeline_marks_phase_changes_only(self):
        payload = {'session_id': 'abc', 'cwd': '/project'}
        for t, event in enumerate(['UserPromptSubmit', 'PreToolUse', 'PostToolUse', 'PermissionRequest',
                                   'PreToolUse', 'Stop'], start=10):
            adapter.record(self.base, event, payload, timestamp=t, environ={})
        self.assertEqual(self.files()[0]['timeline'],
                         [[10, 'working'], [13, 'waiting'], [14, 'working'], [15, 'ready']])
        for t in range(100, 200):
            adapter.record(self.base, 'Stop' if t % 2 else 'PreToolUse', payload, timestamp=t, environ={})
        self.assertEqual(len(self.files()[0]['timeline']), adapter.TIMELINE_CAP)

    def test_host_app_is_a_bundle_id_only(self):
        self.event('abc', 'SessionStart', host={'__CFBundleIdentifier': 'com.googlecode.iterm2'})
        self.assertEqual(self.files()[0]['host'], 'com.googlecode.iterm2')
        self.event('abc', 'PreToolUse', host={'__CFBundleIdentifier': 'com.apple.Terminal'})
        self.assertEqual(self.files()[0]['host'], 'com.googlecode.iterm2')  # kept until a new prompt
        self.event('abc', 'UserPromptSubmit', host={'__CFBundleIdentifier': 'bad id; rm -rf /'})
        self.assertEqual(self.files()[0]['host'], 'com.googlecode.iterm2')
        self.event('xyz', 'SessionStart', host={'TERM_PROGRAM': 'Apple_Terminal'})
        hosts = sorted(f.get('host') for f in self.files())
        self.assertEqual(hosts, ['com.apple.Terminal', 'com.googlecode.iterm2'])

    def test_late_writer_cannot_overwrite_newer_state(self):
        payload = {'session_id': 'abc', 'cwd': '/project'}
        adapter.record(self.base, 'Stop', payload, timestamp=200)
        adapter.record(self.base, 'PreToolUse', payload, timestamp=100)
        self.assertEqual(self.files()[0]['phase'], 'ready')

    def test_concurrent_sessions_and_session_end(self):
        with concurrent.futures.ThreadPoolExecutor(max_workers=8) as pool:
            list(pool.map(lambda i: self.event(str(i), 'PreToolUse'), range(16)))
        self.assertEqual(len(self.files()), 16)
        self.event('0', 'SessionEnd')
        self.assertEqual(sum(s['phase'] == 'ended' for s in self.files()), 1)
        self.assertFalse(list((self.base / 'sessions').glob('*.tmp')))

    def test_bad_input_never_breaks_agent(self):
        for data in ['not json', '[]', '{}', '{"session_id":5}']:
            result = subprocess.run(['sh', str(ROOT / 'state.sh'), 'event', 'Stop'],
                input=data, text=True, capture_output=True,
                env=dict(os.environ, RUBIN_STATE_DIR=str(self.base)))
            self.assertEqual((result.returncode,result.stdout,result.stderr), (0,'',''))

    def test_hook_merge_is_idempotent_and_preserves_other_hooks(self):
        other = {'type':'command','command':'echo custom-rubin-buddy'}
        original = {'theme':'dark', 'hooks': {'Stop':[{'hooks':[other]}]}}
        for provider in ['claude', 'codex']:
            path = self.base / (provider + '.json')
            path.write_text(json.dumps(original))
            command = ['sh', str(ROOT / 'hooks.sh')] + (['--codex'] if provider == 'codex' else [])
            env = dict(os.environ, RUBIN_HOOKS_SETTINGS=str(path), RUBIN_HOOKS_MARKER_DIR=str(self.base))
            for _ in range(2):
                subprocess.run(command, env=env, capture_output=True, check=True)
            data = json.loads(path.read_text())
            ours = [h for g in data['hooks']['Stop'] for h in g['hooks'] if '# rubin-buddy' in h['command']]
            self.assertEqual(len(ours), 1)
            self.assertIn('event Stop ' + provider, ours[0]['command'])
            wired = {e for e, groups in data['hooks'].items()
                     for g in groups for h in g['hooks'] if '# rubin-buddy' in h['command']}
            self.assertIn('PermissionRequest', wired)
            self.assertEqual('SubagentStart' in wired, provider == 'claude')
            subprocess.run(command + ['--remove'], env=env, capture_output=True, check=True)
            self.assertEqual(json.loads(path.read_text()), original)
            self.assertEqual(json.loads(Path(str(path)+'.rubin-bak').read_text()), original)

if __name__ == '__main__': unittest.main()
