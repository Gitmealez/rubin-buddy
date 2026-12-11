param([string]$Source, [string]$Work)
# Compiles windows\src\DeskLogic.cs with the tests beside this script, using
# the same C# 5 compiler that builds Rick, and runs them. Pure logic only:
# no windows, no timers, nothing on screen.
#
#   powershell -ExecutionPolicy Bypass -File windows\tests\check-desk-logic.ps1 -Source <repo> -Work <temp dir>
$ErrorActionPreference = 'Stop'
if (-not $Source) { $Source = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path }
if (-not $Work) { $Work = Join-Path $env:TEMP 'rick-desk-logic' }
New-Item -ItemType Directory -Force $Work | Out-Null
$csc = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
if (-not (Test-Path $csc)) { $csc = Join-Path $env:WINDIR 'Microsoft.NET\Framework\v4.0.30319\csc.exe' }
$exe = Join-Path $Work 'desk-logic-tests.exe'
$log = & $csc /nologo /target:exe /warn:4 /codepage:65001 "/out:$exe" /reference:System.Drawing.dll `
    (Join-Path $Source 'windows\src\DeskLogic.cs') (Join-Path $Source 'windows\tests\desk-logic-tests.cs')
if ($LASTEXITCODE -ne 0) { $log; Write-Output 'FAIL desk logic does not compile'; exit 1 }
if ($log) { $log }
& $exe
exit $LASTEXITCODE
