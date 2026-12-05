param([switch]$Pause)
# Remove Rick completely: his hooks in Claude Code and Codex (only his;
# everything else in those files stays), Start with Windows, his Settings >
# Apps entry, and his folder, which holds the app, his preferences and the
# session records. Nothing else on the PC was ever touched.
#
#   powershell -ExecutionPolicy Bypass -File "$env:LOCALAPPDATA\Rick\uninstall.ps1"
#
# RUBIN_HOME points it at a different install folder (tests).

function Uninstall-Rick([bool]$PauseAtEnd) {
    $ErrorActionPreference = 'Continue'
    if ($env:RUBIN_HOME) { $Dest = [IO.Path]::GetFullPath($env:RUBIN_HOME) }
    elseif ($PSScriptRoot -and (Test-Path (Join-Path $PSScriptRoot 'rick.exe'))) { $Dest = $PSScriptRoot }
    else { $Dest = Join-Path $env:LOCALAPPDATA 'Rick' }
    $Exe = Join-Path $Dest 'rick.exe'
    $RunKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
    $AppsKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\Rick'

    function Say([string]$Text) { Write-Host "  $Text" }

    function Invoke-Rick([string]$Arguments) {
        $info = New-Object Diagnostics.ProcessStartInfo
        $info.FileName = $Exe
        $info.Arguments = $Arguments
        $info.UseShellExecute = $false
        $info.RedirectStandardOutput = $true
        $info.CreateNoWindow = $true
        $process = [Diagnostics.Process]::Start($info)
        [void]$process.StandardOutput.ReadToEnd()
        $process.WaitForExit()
        return $process.ExitCode
    }

    Write-Host ''
    Say 'Removing Rick...'
    Set-Location -Path ([IO.Path]::GetTempPath())  # never stand in the folder being deleted

    # His hooks first, while rick.exe is still here to take them out.
    if (Test-Path $Exe) {
        if ((Invoke-Rick '--hooks status') -eq 0) {
            if ((Invoke-Rick '--hooks remove') -eq 0) { Say 'Unwired his Claude Code hooks.' }
            else { Say 'Could not unwire his Claude Code hooks automatically; see the README.' }
        }
        if ((Invoke-Rick '--hooks status --codex') -eq 0) {
            if ((Invoke-Rick '--hooks remove --codex') -eq 0) { Say 'Unwired his Codex hooks.' }
            else { Say 'Could not unwire his Codex hooks automatically; see the README.' }
        }
    }

    # Start with Windows and the Apps entry: only if they belong to this copy.
    $run = Get-ItemProperty -Path $RunKey -Name 'Rick' -ErrorAction SilentlyContinue
    if ($run -and ([string]$run.Rick).IndexOf($Exe, [StringComparison]::OrdinalIgnoreCase) -ge 0) {
        Remove-ItemProperty -Path $RunKey -Name 'Rick' -ErrorAction SilentlyContinue
    }
    $entry = Get-ItemProperty -Path $AppsKey -ErrorAction SilentlyContinue
    if ($entry -and [string]::Equals([string]$entry.InstallLocation, $Dest, [StringComparison]::OrdinalIgnoreCase)) {
        Remove-Item -Path $AppsKey -Recurse -Force -ErrorAction SilentlyContinue
    }

    # Ask him to leave (he takes his tray icon with him), then make sure.
    $running = @(Get-Process -Name rick -ErrorAction SilentlyContinue | Where-Object {
        try { $_.Path -eq $Exe } catch { $false } })
    if ($running.Count -gt 0) {
        $folder = [IO.Path]::GetFullPath($Dest).TrimEnd('\', '/').ToLowerInvariant()
        $sha = [Security.Cryptography.SHA256]::Create()
        $hash = -join ($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($folder)) | ForEach-Object { $_.ToString('x2') })
        $sha.Dispose()
        try {
            $signal = [Threading.EventWaitHandle]::OpenExisting('Local\RubinBuddy-Rick-Quit-' + $hash.Substring(0, 12))
            [void]$signal.Set()
            $signal.Dispose()
        } catch { }
        foreach ($process in $running) {
            if (-not $process.WaitForExit(5000)) {
                try { $process.Kill(); [void]$process.WaitForExit(3000) } catch { }
            }
        }
    }

    # Only ever delete a folder that is plainly his: a stray RUBIN_HOME must
    # never turn this into a recursive delete of something else.
    $looksLikeRick = (Test-Path (Join-Path $Dest 'VERSION')) -and (Test-Path (Join-Path $Dest 'frames')) `
        -and ((Test-Path (Join-Path $Dest 'rick.exe')) -or (Test-Path (Join-Path $Dest 'uninstall.ps1')))
    if (-not (Test-Path $Dest)) {
        # Nothing left to delete.
    } elseif (-not $looksLikeRick) {
        Say "$Dest doesn't look like Rick's folder, so it was left alone."
    } else {
        for ($i = 0; $i -lt 10 -and (Test-Path $Dest); $i++) {
            Remove-Item -Recurse -Force -Path $Dest -ErrorAction SilentlyContinue
            if (Test-Path $Dest) { Start-Sleep -Milliseconds 300 }
        }
        if (Test-Path $Dest) { Say "Couldn't delete everything in $Dest. Remove what's left by hand." }
    }

    Say 'Done. He was never precious about it.'
    Write-Host ''
    if ($PauseAtEnd) { Start-Sleep -Seconds 4 }
}

Uninstall-Rick $Pause.IsPresent
