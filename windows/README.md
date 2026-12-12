# Otto for Windows

The same Otto: a 26x38 pixel character who stands bottom-right above the
taskbar, says a short original line now and then, and reacts to Claude Code
and Codex sessions through their hooks. Windows 10 (1809+) and 11, no admin
rights.

```powershell
irm https://rick-buddy.netlify.app/install.ps1 | iex
```

The same installer straight from GitHub, if the website is ever behind:

```powershell
irm https://raw.githubusercontent.com/Gitmealez/rubin-buddy/main/windows/install.ps1 | iex
```

The in-app updater falls back to that address on its own.

Everything lands in `%LOCALAPPDATA%\Rick`. Remove him from **Settings > Apps >
Otto**, from his menu (**Uninstall Otto...**), or with:

```powershell
powershell -ExecutionPolicy Bypass -File "$env:LOCALAPPDATA\Rick\uninstall.ps1"
```

(Windows blocks running `.ps1` files by path under its default script policy,
hence `-ExecutionPolicy Bypass`. `irm ... | iex` evaluates a string, so it
isn't affected.)

## Built from source on your PC

Like the Mac installer, `install.ps1` compiles Otto on the machine that runs
him instead of shipping a binary. Every Windows 10 and 11 install has the C#
compiler that comes with .NET Framework 4:

```
C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe
```

so there is no unsigned download for SmartScreen to quarantine, and anyone can
read what they're running. That compiler only understands C# 5, which shapes
the code: no `$""` interpolation, no `?.`, no expression-bodied members, no
auto-property initializers, no tuples, no `out var`. Non-ASCII characters in
the sources are written as `\uXXXX` so the build doesn't depend on a code page.

Build by hand from the repo root:

```powershell
& "$env:WINDIR\Microsoft.NET\Framework64\v4.0.30319\csc.exe" /nologo /target:winexe /optimize+ `
  /codepage:65001 /out:windows\build\rick.exe /reference:System.Web.Extensions.dll `
  /reference:System.Drawing.dll /reference:System.Windows.Forms.dll /reference:System.Core.dll `
  windows\src\*.cs
```

A dev build in `windows\build` finds `frames\`, `lines.txt` and `VERSION` by
looking a few folders up, so it runs straight from a checkout.

**Smart App Control and app policies.** Building locally avoids SmartScreen,
but not everything: a PC with Smart App Control on, or a policy that only
allows signed apps (Windows Defender Application Control), blocks any unsigned
program, a freshly compiled one included. So when a version has a signed
`rick.exe` on its GitHub release, the installer uses that instead, but only if
its checksum matches and Windows says it's validly signed by the publisher in
`windows/signing.json`; otherwise it builds from source. Signing is set up once
by the owner: see [SIGNING.md](SIGNING.md). Until it is, those PCs can't run
Otto, and the installer says so instead of failing.

## What's where

| File | What it does |
| --- | --- |
| `src/Program.cs` | Entry point and command-line modes; paths; SHA-256; console output for a GUI-subsystem exe |
| `src/HookRecorder.cs` | `--hook`: stdin JSON to a session record, the twin of `session-event.py` |
| `src/HookWiring.cs` | `--hooks add\|remove\|status [--codex]`: the settings merge, the twin of `hooks.sh` |
| `src/Json.cs` | Strict JSON reader/writer that keeps key order and number spelling |
| `src/App.cs` | The running Otto: animation engine, speech, sessions, tray and menu, updates |
| `src/Sprites.cs` | `frames/manifest.json` loading and the nearest-neighbour painter |
| `src/Layered.cs` | Per-pixel-alpha topmost tool windows (`UpdateLayeredWindow`) |
| `src/Bubble.cs` | The speech bubble's shape, layout and placement |
| `src/Updater.cs` | Version check and the hidden reinstall |
| `src/Snapshot.cs` | `--snapshot`: renders frames, a bubble and scenes to PNG |
| `src/Prefs.cs` | `prefs.json` beside rick.exe, and `rick.log` |
| `src/Native.cs` | Win32 declarations, DPI awareness |
| `install.ps1`, `uninstall.ps1` | Install/update and removal |

## Hooks: the command format, and why

Claude Code on Windows runs a shell-form hook `command` through **Git Bash**
when Git for Windows is installed, and through **PowerShell** when it isn't
(the `shell` field can force either). Those two disagree about quoting: a
quoted exe path followed by arguments is a command in Bash but a syntax error
in PowerShell, which needs `& "path"`, and `&` is a syntax error in Bash. Add
user profile folders with spaces in their names and no single string is right
everywhere. ([Claude Code hooks reference](https://code.claude.com/docs/en/hooks),
[Windows setup](https://code.claude.com/docs/en/setup).)

So Otto's Claude Code entries use **exec form**: `command` is the full path to
`rick.exe` and `args` carries the rest. Claude Code spawns the exe directly,
with no shell, so there is nothing to quote and a space in the path is
harmless:

```json
{
  "type": "command",
  "command": "C:\\Users\\you\\AppData\\Local\\Rick\\rick.exe",
  "args": ["--hook", "Stop", "claude"],
  "async": true,
  "timeout": 2
}
```

**Ownership** is an exact signature, checked per entry, never a substring: an
entry is Otto's when its `command` is a file named `rick.exe` and its `args`
are exactly `["--hook", <Event>, "claude"|"codex"]`. A user's own hook that
mentions rick or rubin-buddy, or calls some other `rick.exe` with different
arguments, is never touched. Matching on the file name rather than the full
path means an entry left behind by a copy in another folder is still
recognised and replaced.

**Older Claude Code** that predates exec form would ignore `args` and run
`command` alone. In Git Bash the unquoted backslash path simply fails (a
non-blocking hook error). In PowerShell it would start `rick.exe` with no
arguments and the hook JSON on stdin, so a bare `rick.exe` first peeks at a
piped stdin and, if a JSON object is waiting there, exits at once instead of
starting a second Otto.

**Codex** hooks take a single command string (no `args`), and its docs don't
say which shell runs it on Windows. Otto writes a form that cmd, PowerShell
and Git Bash all read identically: an unquoted path with forward slashes and
no special characters, followed by the arguments and the same `# rubin-buddy`
marker the Mac uses:

```
C:/Users/you/AppData/Local/Rick/rick.exe --hook Stop codex  # rubin-buddy
```

If the path has a space or other special character, the 8.3 short name is
used instead (`C:/Users/JOHNSM~1/...`). Bash and PowerShell treat `#` as a
comment; cmd passes it through as two extra arguments, which `--hook` ignores.
The ownership signature for these is the regex
`^"?[^"]*rick\.exe"? --hook <Event> (claude|codex) +# rubin-buddy$`.

Events registered for Claude Code: hooks.sh's mapping (SessionStart,
UserPromptSubmit, PreToolUse, PostToolUse, PostToolUseFailure, Notification
with matcher `permission_prompt|idle_prompt`, Stop, SessionEnd) plus
PermissionRequest (it fires as soon as a permission dialog is about to show;
the Notification waits about six seconds), SubagentStart and SubagentStop. For
Codex: hooks.sh's Codex mapping (SessionStart, UserPromptSubmit, PreToolUse,
PostToolUse, Stop, SessionEnd, PermissionRequest, Interrupt). All entries are
`"async": true, "timeout": 2`, and `rick.exe --hook` always exits 0, so Otto
can never slow down or fail a hook.

The merge preserves everything else in the file (key order and number
spelling included), is idempotent (a second `add` changes nothing and doesn't
rewrite the file), writes one backup of the pre-Otto file to
`<file>.rubin-bak` the first time it changes anything, and writes atomically.
`remove` on a file that doesn't exist creates nothing. As on the Mac, removing
writes `.hooks-declined` / `.hooks-<provider>-declined` beside rick.exe so the
installer never asks again.

## Session records

`rick.exe --hook <Event> [claude|codex]` reads the hook JSON from stdin (at
most 4 MB; anything malformed is ignored) and writes
`%LOCALAPPDATA%\Rick\sessions\<id>.json` with exactly `session-event.py`'s
schema and privacy rules: `id` is the first 24 hex characters of
`sha256(provider + ":" + session_id)`, `project` is the cwd's final folder
name (printable characters, at most 60), and there are no prompts, tool
inputs, paths or transcripts. Per-session lock file, write to a temp file,
atomic rename, a late writer never overwrites a newer record. Nothing printed;
exit code 0 always; about 80 ms.

The 2.0 fields shared with the Mac:

- `agents`: short hashes (`sha256(agent_id)`, first 12 hex) of the subagents
  running now, deduplicated, newest last, at most 20. SubagentStart adds one
  if absent (it also fires on resume and per teammate message, which is why
  this is a set and not a counter); SubagentStop removes it; SessionStart and
  SessionEnd clear it. A Subagent event without a string `agent_id` is ignored.
- `helpers`: `len(agents)`.
- `timeline`: `[timestamp, phase]` pairs, appended only when the phase changes,
  the last 48 kept.
- SubagentStart/SubagentStop keep the previous `phase` (or `working` if there
  is none), `detail` and `event`, leave `failedAt`/`recoveredAt`/`fails`
  alone, and do update `updated`.

`RUBIN_STATE_DIR` replaces `%LOCALAPPDATA%\Rick` as the base folder (tests).

## The running app

- **Windows.** Otto and his bubble are per-pixel-alpha layered windows
  (`WS_EX_LAYERED | WS_EX_TOOLWINDOW | WS_EX_TOPMOST | WS_EX_NOACTIVATE`): no
  taskbar button, never steal focus, soft outline pixels blend with what's
  behind, and fully transparent pixels let clicks through. The bubble is also
  `WS_EX_TRANSPARENT`, so it's never in the way.
- **DPI.** Per-monitor-v2 aware. One sprite pixel is
  `round(size x monitor DPI / 96)` screen pixels, always a whole number so
  edges don't wobble; Small/Medium/Large are 2.5/3.5/5 DIPs, the Mac's
  Small/Medium/Large in points. Moving him to a monitor with a different scale
  resizes him about his feet. Drawing is a plain pixel copy, never a
  resampling filter.
- **Timing.** The Mac ticks at 30 Hz and holds each frame for its manifest
  `hold` in ticks. The Windows message timer only promises ~15.6 ms steps, so
  Otto counts real elapsed time and runs as many 1/30 s ticks as are due,
  which makes every hold last exactly as long as on the Mac. `request()`,
  `next`, shade transitions (glasses/unglasses), sitdown/standup routing and
  fidgets (glance, adjust, stretch, tea, look, glint: 20-55 s apart, 3.5-7 s
  long, sooner after a turn ends) follow the Mac's rules.
- **Reduce motion.** Windows' Animation effects switch (Settings >
  Accessibility > Visual effects) is its Reduce Motion; browsers map
  `prefers-reduced-motion` to it. When it's off, Otto holds his resting poses
  like the Mac does, and says once how to change that: **Animate Him** in his
  menu overrides it either way.
- **Agents.** Every second he reads `sessions\*.json` and picks a pose like the
  Mac's `agentPose()`: waiting is the glasses going up, working is the beard
  stroke (both hands, `think`, right after a prompt), ready is a nod, otherwise
  idle; sessions ordered waiting > ready > working > unknown > idle, newest
  first; working with no news for 30 minutes counts as unknown; ended and
  week-old sessions are ignored. A permission wait gets one bubble naming the
  project ("Claude's asking you something in rubin-buddy."). Failed commands
  get a wince, the first success after failures a fist pump. Running
  subagents show as small Claude-orange dots stacked beside him. The tray
  tooltip carries the status.
- **Speech.** Lines come from `lines.txt` (re-read on every line, so edits land
  live) through a persisted shuffled deck: every line plays before any
  repeats, across restarts, reshuffled when the file changes. Unprompted lines
  every 150-420 s (the Mac's Normal), a Finishing line sometimes after a turn,
  nothing during A Little Quiet. Click him for a nod and a line. The bubble is
  warm paper `#F6F3EC` with ink `#17120F`, Georgia, bevelled corners and a
  tail, above his head or below it when there's no room.
- **Menu** (tray icon or right-click him; native Win32 menu): Say Something,
  Size, Animate Him, A Little Quiet (1 hour), Outfit (seasonal hats: beanie in
  winter, Santa hat, party hat, witch hat), Follow Claude Code, Follow Codex,
  Start with Windows (`HKCU\...\Run`), Auto-Update, Check for Updates, Bring
  Him Back, Uninstall Otto..., Quit. The tray icon is the menu bar silhouette,
  recoloured for a light or dark taskbar.
- **Settings** live in `prefs.json` beside rick.exe (position, size, deck,
  quiet hour, outfit, auto-update), so uninstalling removes them and a test
  install in a temp folder never touches a real one.
- **One Otto.** A named mutex per state folder. Installer and uninstaller ask a
  running copy to leave through a named event
  (`Local\RubinBuddy-Rick-Quit-<sha256(lowercased install folder)[:12]>`), so
  his tray icon goes away cleanly instead of haunting the taskbar.
- **Updates.** Installed copies (those with `.shipped-lines.sha`, which only
  the installer writes) check 45 s after launch and every 6 hours, and on
  Check for Updates: the contents API
  (`Accept: application/vnd.github.raw`), falling back to
  raw.githubusercontent.com, compared numerically like `Updater.isNewer`. A
  newer version downloads `https://rick-buddy.netlify.app/install.ps1` to a
  temp file (never piped) and runs it as
  `powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -WindowStyle Hidden -File <tmp>`
  with `RUBIN_AUTO=1`. A `channel` file containing `beta` beside rick.exe
  follows the beta branch. A failed install is announced once per version.

## The installer

`install.ps1` runs under Windows PowerShell 5.1 both as `irm ... | iex` and as
a downloaded file. All of it is inside `Install-Rick`, called on the last line,
so a truncated download fails to parse instead of half-installing. It
downloads `https://codeload.github.com/Gitmealez/rubin-buddy/zip/refs/heads/<branch>`
(branch from `RUBIN_BRANCH`, else a `channel` file saying `beta`, else main),
compiles with csc, then installs by swapping: frames go in as a new folder
renamed into place; a running rick.exe is renamed aside, never overwritten,
after Otto is asked to quit. `lines.txt` keeps your edits using install.sh's
hash logic (`.shipped-lines.sha`; a changed default lands in `lines.txt.new`).
It adds the Run key unless you had turned Start with Windows off, registers
Settings > Apps > Otto with a working Uninstall, starts him, refreshes hooks
you already wired, and, in an interactive run only, asks once
`Make Otto follow Claude Code? [Y/n]` if `%USERPROFILE%\.claude` exists and he
isn't wired, remembering a no. Failures exit 1 when run as a file (the in-app
updater reads that) and just print when pasted into a prompt.

Test knobs: `RUBIN_SOURCE` (use a local checkout instead of downloading),
`RUBIN_HOME` (install folder), `RUBIN_NO_STARTUP=1` (no Run key, no Apps entry,
don't launch), `RUBIN_AUTO=1` (headless, never prompts). `uninstall.ps1`
honours `RUBIN_HOME` too, and only removes a Run value or Apps entry that
points at its own folder.

## Testing without touching a real install

```powershell
# hook mode, isolated
$env:RUBIN_STATE_DIR = "$env:TEMP\rick-state"
'{"session_id":"s1","cwd":"C:\\work\\demo"}' | windows\build\rick.exe --hook UserPromptSubmit
Get-Content "$env:TEMP\rick-state\sessions\*.json"

# the settings merge, against a scratch file
$env:RUBIN_HOOKS_SETTINGS = "$env:TEMP\settings.json"
windows\build\rick.exe --hooks add | Write-Output
windows\build\rick.exe --hooks status | Write-Output   # exit 0 when wired

# his look, without a screen
windows\build\rick.exe --snapshot "$env:TEMP\rick-snap" | Write-Output

# what the updater would conclude
windows\build\rick.exe --check-update | Write-Output

# install, update and uninstall into a temp folder
$env:RUBIN_SOURCE = (Get-Location).Path; $env:RUBIN_HOME = "$env:TEMP\rick-home"; $env:RUBIN_NO_STARTUP = '1'
powershell -ExecutionPolicy Bypass -File windows\install.ps1
```

(`| Write-Output` makes PowerShell wait for a GUI-subsystem exe and show its
output.)

### Checks before release

All of these use temp folders and the env overrides only; none touch a real
install, the Run key or your agent settings.

```powershell
node windows\tests\check-hook-records.js windows\build\rick.exe $env:TEMP\rick-t1   # schema, privacy, garbage, 16 concurrent writers
node windows\tests\check-hook-wiring.js  windows\build\rick.exe $env:TEMP\rick-t2   # merge: idempotent, user hooks kept, one backup
node windows\tests\check-shell-forms.js  windows\build\rick.exe $env:TEMP\rick-t3   # Codex command via cmd, PowerShell, Git Bash
powershell -ExecutionPolicy Bypass -File windows\tests\check-install.ps1 -Source (Get-Location).Path -Work $env:TEMP\rick-t4
```

`check-install.ps1` runs the installer the `irm | iex` way and as a file
(truncated download, fresh install, launch and clean quit, update over a
running copy with edited lines and a damaged frame, failed build, uninstall).
It briefly shows Otto on screen. Other knobs: `RUBIN_FRAMES`, `RUBIN_LINES`, `RUBIN_SCALE` (DIPs per
sprite pixel), `RUBIN_DPI` (pretend monitor DPI), `RUBIN_DATE=YYYY-MM-DD`
(seasonal outfits), `RUBIN_CHATTER=a-b` (seconds between lines),
`RUBIN_CTX_FAST=1` (fidgets and cooldowns in seconds), `RUBIN_UPDATE_DELAY`,
`RUBIN_DEBUG=1` (animation changes to `rick.log`).

## Not ported (yet)

Standing on windows, headphones with music, being thrown, strolls, sitting
when you're away or late at night, the guided breath and 25-minute sit, the
companion panel, kept thoughts and thought pictures, GIF export, chatter and
text-size choices, and an icon embedded in rick.exe. The Mac remains the
reference for all of those.
