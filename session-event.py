#!/usr/bin/env python3
"""Local Claude hook adapter. Retains only a hashed ID, folder name, state, when
commands last failed and recovered, which subagents are running (as hashes),
when the phase changed, and the bundle ID of the app the session runs in.

Never read transcripts, save prompts/tool input, send network requests, or emit
hook output. Failures are deliberately non-fatal to Claude Code.
"""
import fcntl
import hashlib
import json
import os
from pathlib import Path
import re
import sys
import tempfile
import time

PHASES = {'SessionStart': 'idle', 'UserPromptSubmit': 'working',
          'PreToolUse': 'working', 'PostToolUse': 'working',
          'PostToolUseFailure': 'working', 'Notification': 'waiting',
          'Stop': 'ready', 'SessionEnd': 'ended',
          'PermissionRequest': 'waiting', 'Interrupt': 'idle'}
# Subagents coming and going. They change who's helping, never the phase.
HELPER_EVENTS = ('SubagentStart', 'SubagentStop')
TIMELINE_CAP = 48
HELPERS_CAP = 20
BUNDLE_ID = re.compile(r'^[A-Za-z0-9][A-Za-z0-9.-]{0,99}$')
# Terminals that say who they are only through TERM_PROGRAM.
TERM_PROGRAMS = {'Apple_Terminal': 'com.apple.Terminal', 'iTerm.app': 'com.googlecode.iterm2',
                 'WezTerm': 'com.github.wez.wezterm', 'ghostty': 'com.mitchellh.ghostty'}


def host_app(environ):
    """The bundle ID of the app this session runs in, so Rick can take you
    back to it. macOS hands every process an app launches __CFBundleIdentifier,
    and Claude Code's hooks inherit it. Only the ID is kept: never a title, a
    window, or anything typed."""
    candidate = environ.get('__CFBundleIdentifier') or TERM_PROGRAMS.get(environ.get('TERM_PROGRAM', ''))
    if isinstance(candidate, str) and BUNDLE_ID.match(candidate):
        return candidate
    return None


def record(directory, event, payload, timestamp=None, provider='claude', environ=None):
    timestamp = time.time() if timestamp is None else timestamp
    environ = os.environ if environ is None else environ
    if not isinstance(payload, dict):
        return
    identity = payload.get('session_id')
    if not isinstance(identity, str) or not identity:
        return
    if event not in PHASES and event not in HELPER_EVENTS:
        return
    notification = payload.get('notification_type')
    if event == 'Notification' and notification not in ('permission_prompt', 'idle_prompt'):
        return
    agent = payload.get('agent_id')
    if event in HELPER_EVENTS and (not isinstance(agent, str) or not agent):
        return
    if provider not in ('claude', 'codex'):
        return
    key = hashlib.sha256((provider + ':' + identity).encode()).hexdigest()[:24]
    target = Path(directory) / 'sessions'
    target.mkdir(parents=True, exist_ok=True, mode=0o700)
    path = target / (key + '.json')
    # Per-session lock: one project's completion must never erase another's wait.
    with (target / (key + '.lock')).open('a') as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        try:
            previous = json.loads(path.read_text())
            if not isinstance(previous, dict):
                previous = {}
        except (OSError, ValueError):
            previous = {}
        if previous.get('updated', 0) > timestamp:
            return
        folder = payload.get('cwd')
        folder = Path(folder).name if isinstance(folder, str) else 'Claude Code'
        folder = ''.join(c for c in folder if c.isprintable())[:60] or 'Claude Code'
        if event in HELPER_EVENTS:
            phase = previous.get('phase') if previous.get('phase') in PHASES.values() else 'working'
            detail = previous.get('detail') if isinstance(previous.get('detail'), str) else 'Working'
            shown_event = previous.get('event') if isinstance(previous.get('event'), str) else 'PreToolUse'
        else:
            phase = PHASES[event]
            shown_event = event
            detail = 'Permission requested' if notification == 'permission_prompt' or event == 'PermissionRequest' else 'Waiting for your input'
            if phase != 'waiting':
                detail = {'working': 'Working', 'ready': 'Ready for your review',
                          'idle': 'Connected', 'ended': 'Session ended'}[phase]
        data = {'id': key, 'project': folder, 'phase': phase, 'detail': detail,
                'updated': timestamp, 'event': shown_event, 'provider': provider}
        # Failure bookkeeping, for Rick's reactions: when a command last
        # failed, and when one last worked after failing. Times only.
        fails = previous.get('fails', 0) if isinstance(previous.get('fails'), int) else 0
        for field in ('failedAt', 'recoveredAt'):
            if isinstance(previous.get(field), (int, float)):
                data[field] = previous[field]
        if event == 'PostToolUseFailure':
            fails += 1
            data['failedAt'] = timestamp
        elif event == 'PostToolUse' and fails:
            fails = 0
            data['recoveredAt'] = timestamp
        elif event in ('UserPromptSubmit', 'Stop', 'SessionStart', 'SessionEnd'):
            fails = 0
        data['fails'] = fails
        # Subagents, as short hashes of their IDs. A set rather than a count:
        # SubagentStart also fires when one resumes, which would double-count.
        agents = previous.get('agents') if isinstance(previous.get('agents'), list) else []
        agents = [a for a in agents if isinstance(a, str) and len(a) == 12][-HELPERS_CAP:]
        if event in ('SessionStart', 'SessionEnd'):
            agents = []
        elif event in HELPER_EVENTS:
            tag = hashlib.sha256(agent.encode()).hexdigest()[:12]
            agents = [a for a in agents if a != tag]
            if event == 'SubagentStart':
                agents = (agents + [tag])[-HELPERS_CAP:]
        data['agents'] = agents
        data['helpers'] = len(agents)
        # When the phase changed: times and phase names, for the panel's
        # timeline of the last hour. Nothing about what happened.
        timeline = previous.get('timeline') if isinstance(previous.get('timeline'), list) else []
        timeline = [m for m in timeline if isinstance(m, list) and len(m) == 2
                    and isinstance(m[0], (int, float)) and isinstance(m[1], str)]
        if not timeline or timeline[-1][1] != phase:
            timeline.append([timestamp, phase])
        data['timeline'] = timeline[-TIMELINE_CAP:]
        host = host_app(environ) if event in ('SessionStart', 'UserPromptSubmit') or 'host' not in previous else None
        host = host or (previous.get('host') if isinstance(previous.get('host'), str) else None)
        if host:
            data['host'] = host
        fd, tmp = tempfile.mkstemp(prefix=key, suffix='.tmp', dir=target)
        try:
            with os.fdopen(fd, 'w') as stream:
                json.dump(data, stream)
            os.replace(tmp, path)
        finally:
            if os.path.exists(tmp):
                os.unlink(tmp)


if __name__ == '__main__':
    try:
        started = time.time()
        # A malformed or excessively large hook must have no effect on Rick.
        payload = json.loads(sys.stdin.read(4 * 1024 * 1024))
        record(sys.argv[1], sys.argv[2], payload, started,
               sys.argv[3] if len(sys.argv) > 3 else 'claude')
    except Exception:
        pass
