param([string]$Source, [string]$Work)
# Exercises windows/install.ps1 and uninstall.ps1 against temp folders only:
# never the real %LOCALAPPDATA%\Rick, Run key, or ~/.claude/settings.json.
#
#   powershell -ExecutionPolicy Bypass -File windows\tests\check-install.ps1 -Source <repo> -Work <temp dir>
$ErrorActionPreference = 'Stop'
Remove-Item -Recurse -Force $Work -ErrorAction SilentlyContinue
New-Item -ItemType Directory -Force $Work | Out-Null
$home2 = Join-Path $Work 'Rick Home'          # a space, like many profile paths
$settings = Join-Path $Work 'settings.json'
'{ "theme": "dark", "hooks": { "Stop": [ { "hooks": [ { "type": "command", "command": "echo mine" } ] } ] } }' | Set-Content -Path $settings -Encoding Ascii
$env:RUBIN_SOURCE = $Source
$env:RUBIN_HOME = $home2
$env:RUBIN_NO_STARTUP = '1'
$env:RUBIN_AUTO = '1'
$env:RUBIN_HOOKS_SETTINGS = $settings
$env:RUBIN_STATE_DIR = Join-Path $Work 'state'
$runBefore = (Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run' -Name Rick -ErrorAction SilentlyContinue)
$appsBefore = Test-Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\Rick'
$fails = 0
function Check([string]$Name, [bool]$Ok) { if ($Ok) { Write-Output "ok   $Name" } else { Write-Output "FAIL $Name"; $script:fails++ } }

# 1. A truncated download must not run at all.
$text = Get-Content (Join-Path $Source 'windows\install.ps1') -Raw
$half = $text.Substring(0, [int]($text.Length / 2))
$ran = $true
try { Invoke-Expression $half; $ran = $true } catch { $ran = $false }
Check 'truncated installer fails to parse' (-not $ran)
Check 'truncated installer created nothing' (-not (Test-Path $home2))

# 2. First install, the irm | iex way.
$t0 = Get-Date
Invoke-Expression $text
Write-Output ("first install took {0:n1}s" -f ((Get-Date) - $t0).TotalSeconds)
Check 'rick.exe installed' (Test-Path (Join-Path $home2 'rick.exe'))
foreach ($f in 'frames\manifest.json', 'frames\idle-0.png', 'lines.txt', 'VERSION', 'uninstall.ps1', '.shipped-lines.sha') {
    Check "installed $f" (Test-Path (Join-Path $home2 $f))
}
Check 'no leftover .frames.new/.old or .rick.exe.old' (-not (Test-Path (Join-Path $home2 '.frames.new')) -and -not (Test-Path (Join-Path $home2 '.frames.old')) -and -not (Test-Path (Join-Path $home2 '.rick.exe.old')))
$v = & cmd /c ('"' + (Join-Path $home2 'rick.exe') + '" --version')
Check "--version prints the version ($v)" ($v -match '^rick \d+\.\d+')

# 3. Launch the installed copy for a few seconds.
$p = Start-Process -FilePath (Join-Path $home2 'rick.exe') -PassThru
Start-Sleep -Seconds 4
Check 'installed rick.exe starts and keeps running' (-not $p.HasExited)
$folder = [IO.Path]::GetFullPath($home2).TrimEnd('\').ToLowerInvariant()
$sha = [Security.Cryptography.SHA256]::Create()
$tag = (-join ($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($folder)) | ForEach-Object { $_.ToString('x2') })).Substring(0, 12)
[void][Threading.EventWaitHandle]::OpenExisting('Local\RubinBuddy-Rick-Quit-' + $tag).Set()
Check 'quits cleanly on the quit signal' ($p.WaitForExit(5000))
$log = Join-Path $env:RUBIN_STATE_DIR 'rick.log'
Check 'no errors logged' (-not (Test-Path $log))
if (Test-Path $log) { Get-Content $log }

# 4. Wire hooks, edit lines.txt, run again from a file: repair/update path.
$o = & cmd /c ('"' + (Join-Path $home2 'rick.exe') + '" --hooks add')
Check 'hooks wired into the temp settings' ((Get-Content $settings -Raw) -match 'rick\.exe')
Add-Content -Path (Join-Path $home2 'lines.txt') -Value 'My own line.'
Remove-Item (Join-Path $home2 'frames\idle-1.png')        # damage, to be repaired
$p2 = Start-Process -FilePath (Join-Path $home2 'rick.exe') -PassThru   # running during the update
Start-Sleep -Seconds 2
$installer = Join-Path $Work 'install.ps1'
Copy-Item (Join-Path $Source 'windows\install.ps1') $installer
& powershell -NoProfile -ExecutionPolicy Bypass -File $installer
Check 'second run exit code 0' ($LASTEXITCODE -eq 0)
Check 'running copy was asked to leave' ($p2.WaitForExit(1000))
Check 'damaged frame repaired' (Test-Path (Join-Path $home2 'frames\idle-1.png'))
Check 'edited lines.txt kept' ((Get-Content (Join-Path $home2 'lines.txt') -Raw) -match 'My own line\.')
Check 'new default beside it as lines.txt.new' (Test-Path (Join-Path $home2 'lines.txt.new'))
$s = Get-Content $settings -Raw | ConvertFrom-Json
Check 'hooks refreshed, still one per event' (@($s.hooks.Stop | ForEach-Object { $_.hooks } | Where-Object { $_.args -and $_.args[0] -eq '--hook' }).Count -eq 1)
Check 'user hook kept' (@($s.hooks.Stop | ForEach-Object { $_.hooks } | Where-Object { $_.command -eq 'echo mine' }).Count -eq 1)
Check 'hook command points at the installed exe' (@($s.hooks.Stop | ForEach-Object { $_.hooks } | Where-Object { $_.args })[0].command -eq (Join-Path $home2 'rick.exe'))

# 5. A failing build reports failure through the exit code.
$broken = Join-Path $Work 'broken-src'
New-Item -ItemType Directory -Force $broken | Out-Null
Copy-Item -Recurse (Join-Path $Source 'frames') (Join-Path $broken 'frames')
New-Item -ItemType Directory -Force (Join-Path $broken 'windows\src') | Out-Null
Copy-Item (Join-Path $Source 'windows\uninstall.ps1') (Join-Path $broken 'windows\uninstall.ps1')
Copy-Item (Join-Path $Source 'lines.txt'), (Join-Path $Source 'VERSION') $broken
'class Broken {' | Set-Content (Join-Path $broken 'windows\src\Program.cs')
$env:RUBIN_SOURCE = $broken
& powershell -NoProfile -ExecutionPolicy Bypass -File $installer | Out-Null
Check 'failed build exits 1' ($LASTEXITCODE -eq 1)
Check 'failed build left the installed exe alone' ((& cmd /c ('"' + (Join-Path $home2 'rick.exe') + '" --version')) -match '^rick ')
$env:RUBIN_SOURCE = $Source

# 6. Uninstall.
& powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $home2 'uninstall.ps1')
Check 'install folder removed' (-not (Test-Path $home2))
$s = Get-Content $settings -Raw | ConvertFrom-Json
Check 'Rick hooks removed, user hook kept' ((Get-Content $settings -Raw) -notmatch 'rick\.exe' -and @($s.hooks.Stop | ForEach-Object { $_.hooks } | Where-Object { $_.command -eq 'echo mine' }).Count -eq 1)
$runAfter = (Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run' -Name Rick -ErrorAction SilentlyContinue)
Check 'real Run key untouched' ([string]$runBefore.Rick -eq [string]$runAfter.Rick)
Check 'real Apps entry untouched' ($appsBefore -eq (Test-Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\Rick'))
# Only copies started from this test's folders: a real Rick on this PC is fine.
$leftovers = @(Get-Process rick -ErrorAction SilentlyContinue | Where-Object { try { $_.Path -like ($Work + '*') } catch { $false } })
Check 'no rick.exe left running' ($leftovers.Count -eq 0)
if ($fails) { Write-Output "$fails FAILED"; exit 1 }
Write-Output 'all passed'
