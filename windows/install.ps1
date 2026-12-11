# Install (or update) Rick for Windows.
#
#   irm https://rick-buddy.netlify.app/install.ps1 | iex
#
# This same script is the updater: it's idempotent, keeps an edited lines.txt,
# respects a Start with Windows you turned off, refreshes hooks you already
# wired, and restarts him when done. No admin rights; everything lands in
# %LOCALAPPDATA%\Rick.
#
# It builds from source on your PC rather than shipping a binary. Every
# Windows 10 and 11 machine has the C# compiler that comes with .NET Framework
# 4, so there's no unsigned download for SmartScreen to quarantine, and you
# can read exactly what you're installing.
#
# Everything lives inside Install-Rick, called on the very last line: a
# download cut off halfway fails to parse instead of running half an install.
#
# Test knobs: RUBIN_SOURCE (a local checkout instead of downloading),
# RUBIN_HOME (install folder), RUBIN_NO_STARTUP=1 (no Run key, no Apps entry,
# don't launch), RUBIN_BRANCH (beta follows the beta channel), RUBIN_AUTO=1
# (headless: the in-app updater; never prompts).

function Install-Rick {
    $ErrorActionPreference = 'Stop'
    $ProgressPreference = 'SilentlyContinue'  # PowerShell 5.1's progress bar makes downloads crawl

    $Repo = 'Gitmealez/rubin-buddy'
    $Auto = [bool]$env:RUBIN_AUTO
    $NoStartup = $env:RUBIN_NO_STARTUP -eq '1'
    if ($env:RUBIN_HOME) { $Dest = [IO.Path]::GetFullPath($env:RUBIN_HOME) }
    else { $Dest = Join-Path $env:LOCALAPPDATA 'Rick' }
    $Exe = Join-Path $Dest 'rick.exe'
    $RunKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
    $AppsKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\Rick'

    function Say([string]$Text) { Write-Host "  $Text" }
    function Fail([string]$Text) { throw [InvalidOperationException]::new("RICK:$Text") }

    # A signed rick.exe for this version, when there is one: Smart App Control
    # and signed-only app policies refuse anything unsigned, a program built on
    # this PC included. Used only when its SHA-256 matches the release's, and
    # Windows says the signature is valid and from exactly the publisher named
    # in windows/signing.json. Returns the signer's name, or $null to build
    # from source instead. RUBIN_RELEASE_BASE (a URL or folder) is for tests;
    # RUBIN_PREBUILT=0 always builds from source.
    function Get-SignedBuild([string]$Version, [string]$Branch, [string]$Source, [string]$OutFile) {
        if ($env:RUBIN_PREBUILT -eq '0') { return $null }
        $config = Join-Path $Source 'windows\signing.json'
        if (-not (Test-Path $config)) { return $null }
        try { $expected = [string]((Get-Content -Raw -Path $config) | ConvertFrom-Json).subject } catch { return $null }
        if (-not $expected) { return $null }
        $base = $env:RUBIN_RELEASE_BASE
        if (-not $base) {
            if ($Branch -ne 'main') { return $null }  # beta builds come from source
            $base = "https://github.com/$Repo/releases/download/v$Version"
        }
        $shaFile = $OutFile + '.sha256'
        try {
            try {
                if ($base -match '^https://') {
                    Invoke-WebRequest -UseBasicParsing -Uri "$base/rick.exe" -OutFile $OutFile
                    Invoke-WebRequest -UseBasicParsing -Uri "$base/rick.exe.sha256" -OutFile $shaFile
                } else {
                    Copy-Item -Path (Join-Path $base 'rick.exe') -Destination $OutFile
                    Copy-Item -Path (Join-Path $base 'rick.exe.sha256') -Destination $shaFile
                }
            } catch {
                Remove-Item -Force -Path $OutFile -ErrorAction SilentlyContinue
                return $null  # no signed build for this version (yet): quietly build
            }
            $want = ((Get-Content -Raw -Path $shaFile).Trim() -split '\s+')[0].ToLowerInvariant()
            $have = (Get-FileHash -Algorithm SHA256 -Path $OutFile).Hash.ToLowerInvariant()
            if ($want -ne $have) { throw 'its checksum does not match' }
            $signature = Get-AuthenticodeSignature -FilePath $OutFile
            if ($signature.Status -ne 'Valid') { throw "its signature is $($signature.Status)" }
            $subject = $signature.SignerCertificate.Subject
            if ($subject -ne $expected) { throw "it is signed by $subject" }
            return $signature.SignerCertificate.GetNameInfo('SimpleName', $false)
        } catch {
            Remove-Item -Force -Path $OutFile -ErrorAction SilentlyContinue
            Say "Skipped the downloaded build ($($_.Exception.Message)). Building from source."
            return $null
        } finally {
            Remove-Item -Force -Path $shaFile -ErrorAction SilentlyContinue
        }
    }

    # Runs rick.exe and waits for it, capturing what it prints. (A GUI
    # program run straight from PowerShell isn't always waited for.)
    function Invoke-Rick([string]$Arguments) {
        $info = New-Object Diagnostics.ProcessStartInfo
        $info.FileName = $Exe
        $info.Arguments = $Arguments
        $info.UseShellExecute = $false
        $info.RedirectStandardOutput = $true
        $info.CreateNoWindow = $true
        try {
            $process = [Diagnostics.Process]::Start($info)
        } catch {
            # Smart App Control or an organization's app policy can refuse to
            # run anything unsigned, and a program built on this PC is unsigned.
            Test-Blocked $_.Exception
            return [pscustomobject]@{ Code = -1; Output = $_.Exception.Message }
        }
        $output = $process.StandardOutput.ReadToEnd()
        $process.WaitForExit()
        return [pscustomobject]@{ Code = $process.ExitCode; Output = $output.TrimEnd() }
    }

    $script:blockedByPolicy = $false
    function Test-Blocked($exception) {
        $text = ''
        for ($e = $exception; $e; $e = $e.InnerException) { $text += ' ' + $e.Message }
        if ($text -match 'Application Control|Device Guard|Smart App Control|blocked') { $script:blockedByPolicy = $true }
    }
    function Say-Blocked {
        Write-Host ''
        Say 'Windows blocked Rick from starting. This PC only runs signed apps'
        Say '(Smart App Control, or a policy set by whoever manages it), and Rick'
        Say 'is built right here from source, so he is not signed. He is installed,'
        Say 'but Windows will not let him run on this PC for now.'
    }

    # Rick listens for this named event and leaves cleanly (no ghost tray icon).
    function Stop-Rick {
        $running = @(Get-Process -Name rick -ErrorAction SilentlyContinue | Where-Object {
            try { $_.Path -eq $Exe } catch { $false } })
        if ($running.Count -eq 0) { return }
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

    $temp = $null
    try {
        Write-Host ''
        Write-Host '  Rick buddy'
        Write-Host ''

        # --- requirements ----------------------------------------------------
        if ($env:OS -ne 'Windows_NT') { Fail 'Windows only. On a Mac, use install.sh.' }
        $csc = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
        if (-not (Test-Path $csc)) { $csc = Join-Path $env:WINDIR 'Microsoft.NET\Framework\v4.0.30319\csc.exe' }
        if (-not (Test-Path $csc)) {
            Fail 'Needs the C# compiler from .NET Framework 4 (csc.exe), which ships with Windows 10 and 11. It is missing here.'
        }

        # --- which branch ----------------------------------------------------
        $channelFile = Join-Path $Dest 'channel'
        $branch = 'main'
        if ($env:RUBIN_BRANCH) { $branch = $env:RUBIN_BRANCH }
        elseif ((Test-Path $channelFile) -and ((Get-Content $channelFile -Raw).Trim() -eq 'beta')) { $branch = 'beta' }
        if ($branch -notmatch '^[A-Za-z0-9._/-]+$') { Fail "That branch name doesn't look right: $branch" }

        # Installed before, with Start with Windows turned off? Re-adding the
        # Run key would silently undo that choice.
        $wasInstalled = Test-Path (Join-Path $Dest 'VERSION')
        $startup = $true
        if ($wasInstalled -and -not (Get-ItemProperty -Path $RunKey -Name 'Rick' -ErrorAction SilentlyContinue)) { $startup = $false }

        # --- fetch -----------------------------------------------------------
        $temp = Join-Path ([IO.Path]::GetTempPath()) ('rick-' + [Guid]::NewGuid().ToString('N').Substring(0, 8))
        New-Item -ItemType Directory -Path $temp | Out-Null
        if ($env:RUBIN_SOURCE) {
            $src = (Resolve-Path $env:RUBIN_SOURCE).Path
            Say "Using the source in $src"
        } else {
            Say "Downloading $Repo..."
            [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor 3072  # TLS 1.2
            $zip = Join-Path $temp 'source.zip'
            try {
                Invoke-WebRequest -UseBasicParsing -Uri "https://codeload.github.com/$Repo/zip/refs/heads/$branch" -OutFile $zip
            } catch {
                Fail "Download failed. Are you online, and is the branch '$branch' right?"
            }
            Add-Type -AssemblyName System.IO.Compression.FileSystem
            [IO.Compression.ZipFile]::ExtractToDirectory($zip, (Join-Path $temp 'source'))
            $src = (Get-ChildItem -Path (Join-Path $temp 'source') -Directory | Select-Object -First 1).FullName
        }
        foreach ($required in 'windows\src\Program.cs', 'windows\uninstall.ps1', 'lines.txt', 'VERSION', 'frames\manifest.json') {
            if (-not (Test-Path (Join-Path $src $required))) { Fail "The download looks incomplete: no $required." }
        }
        $version = (Get-Content (Join-Path $src 'VERSION') -Raw).Trim()

        # --- build -----------------------------------------------------------
        $built = Join-Path $temp 'rick.exe'
        $signer = Get-SignedBuild -Version $version -Branch $branch -Source $src -OutFile $built
        if ($signer) {
            Say "Using the signed build of $version (signed by $signer)."
        } else {
            Say "Building $version (this takes a few seconds)..."
            $sources = Join-Path $src 'windows\src\*.cs'
            $icon = @()
            if (Test-Path (Join-Path $src 'windows\rick.ico')) { $icon = @('/win32icon:' + (Join-Path $src 'windows\rick.ico')) }
            $log = & $csc /nologo /target:winexe /optimize+ /codepage:65001 "/out:$built" `
                /reference:System.Web.Extensions.dll /reference:System.Drawing.dll `
                /reference:System.Windows.Forms.dll /reference:System.Core.dll @icon $sources
            if ($LASTEXITCODE -ne 0 -or -not (Test-Path $built)) {
                $log | ForEach-Object { Write-Host "    $_" }
                Fail 'Build failed.'
            }
        }

        # --- install ---------------------------------------------------------
        New-Item -ItemType Directory -Force -Path $Dest | Out-Null
        Stop-Rick

        # Frames go in by swapping folders, not copying over the live ones.
        $framesNew = Join-Path $Dest '.frames.new'
        $framesOld = Join-Path $Dest '.frames.old'
        Remove-Item -Recurse -Force -Path $framesNew, $framesOld -ErrorAction SilentlyContinue
        Copy-Item -Recurse -Path (Join-Path $src 'frames') -Destination $framesNew
        if (Test-Path (Join-Path $Dest 'frames')) { Rename-Item -Path (Join-Path $Dest 'frames') -NewName '.frames.old' }
        Rename-Item -Path $framesNew -NewName 'frames'
        Remove-Item -Recurse -Force -Path $framesOld -ErrorAction SilentlyContinue

        # A running exe can be renamed out of the way, never overwritten.
        $oldExe = Join-Path $Dest '.rick.exe.old'
        Remove-Item -Force -Path $oldExe -ErrorAction SilentlyContinue
        if (Test-Path $Exe) { Move-Item -Force -Path $Exe -Destination $oldExe }
        Move-Item -Path $built -Destination $Exe
        Remove-Item -Force -Path $oldExe -ErrorAction SilentlyContinue

        Copy-Item -Force -Path (Join-Path $src 'VERSION') -Destination (Join-Path $Dest 'VERSION')
        Copy-Item -Force -Path (Join-Path $src 'windows\uninstall.ps1') -Destination (Join-Path $Dest 'uninstall.ps1')
        Unblock-File -Path (Join-Path $Dest 'uninstall.ps1') -ErrorAction SilentlyContinue

        # lines.txt is meant to be edited, so don't clobber a customised one:
        # remember the hash of whatever was shipped last time.
        $lines = Join-Path $Dest 'lines.txt'
        $shipped = Join-Path $Dest '.shipped-lines.sha'
        $newSha = (Get-FileHash -Algorithm SHA256 -Path (Join-Path $src 'lines.txt')).Hash.ToLowerInvariant()
        if (-not (Test-Path $lines)) {
            Copy-Item -Path (Join-Path $src 'lines.txt') -Destination $lines
        } else {
            $currentSha = (Get-FileHash -Algorithm SHA256 -Path $lines).Hash.ToLowerInvariant()
            $lastSha = ''
            if (Test-Path $shipped) { $lastSha = (Get-Content $shipped -Raw).Trim() }
            if ($currentSha -eq $lastSha) {
                Copy-Item -Force -Path (Join-Path $src 'lines.txt') -Destination $lines  # untouched since last install
            } elseif ($currentSha -ne $newSha) {
                Copy-Item -Force -Path (Join-Path $src 'lines.txt') -Destination (Join-Path $Dest 'lines.txt.new')
                Say 'Kept your edited lines.txt. The new default is in lines.txt.new'
            }
        }
        Set-Content -Path $shipped -Value $newSha -NoNewline -Encoding Ascii

        # Remember an explicit channel choice for his own updates.
        if ($env:RUBIN_BRANCH -eq 'beta') { Set-Content -Path $channelFile -Value 'beta' -Encoding Ascii }
        elseif ($env:RUBIN_BRANCH -eq 'main') { Remove-Item -Force -Path $channelFile -ErrorAction SilentlyContinue }

        # --- start -----------------------------------------------------------
        if ($NoStartup) {
            Say "Installed $version in $Dest."
            if ($script:blockedByPolicy) { Say-Blocked }
        } else {
            if ($startup) {
                Set-ItemProperty -Path $RunKey -Name 'Rick' -Value ('"' + $Exe + '"')
            } else {
                Say 'Start with Windows is off. Leaving it off.'
            }
            # Settings > Apps lists him, with a working Uninstall button.
            New-Item -Path $AppsKey -Force | Out-Null
            Set-ItemProperty -Path $AppsKey -Name 'DisplayName' -Value 'Rick'
            Set-ItemProperty -Path $AppsKey -Name 'DisplayVersion' -Value $version
            Set-ItemProperty -Path $AppsKey -Name 'Publisher' -Value 'rubin-buddy'
            Set-ItemProperty -Path $AppsKey -Name 'InstallLocation' -Value $Dest
            Set-ItemProperty -Path $AppsKey -Name 'DisplayIcon' -Value $Exe
            Set-ItemProperty -Path $AppsKey -Name 'URLInfoAbout' -Value 'https://rick-buddy.netlify.app'
            Set-ItemProperty -Path $AppsKey -Name 'UninstallString' -Value ('powershell.exe -NoProfile -ExecutionPolicy Bypass -File "' + (Join-Path $Dest 'uninstall.ps1') + '" -Pause')
            Set-ItemProperty -Path $AppsKey -Name 'NoModify' -Value 1 -Type DWord
            Set-ItemProperty -Path $AppsKey -Name 'NoRepair' -Value 1 -Type DWord

            # The Windows shell starts him, the way the Start menu or the Run
            # key at sign-in would, so he belongs to the desktop rather than to
            # this terminal. Terminals inside apps (the Claude desktop app's, an
            # IDE's) run their shells in a Windows job that ends everything in
            # it when the terminal closes; a child started from here would go
            # with it. The shell reports a blocked program in its own dialog,
            # not here, so a quick --version run first notices Smart App
            # Control. No shell to ask (Server Core, a CI runner): start him
            # directly, as before.
            if (-not $script:blockedByPolicy) { [void](Invoke-Rick '--version') }
            function Test-Started {
                [bool](Get-Process -Name rick -ErrorAction SilentlyContinue | Where-Object {
                    try { $_.Path -eq $Exe } catch { $false } })
            }
            function Wait-Started {
                for ($i = 0; $i -lt 25 -and -not $script:blockedByPolicy; $i++) {
                    Start-Sleep -Milliseconds 200
                    if (Test-Started) { return $true }
                }
                return $false
            }
            $started = $false
            if (-not $script:blockedByPolicy) {
                try {
                    $shell = New-Object -ComObject Shell.Application
                    $hwnd = 0
                    $desktop = $shell.Windows().FindWindowSW(0, $null, 8, [ref]$hwnd, 1)  # SWC_DESKTOP, SWFO_NEEDDISPATCH
                    if ($desktop) {
                        $desktop.Document.Application.ShellExecute($Exe, '', $Dest, 'open', 1)
                        $started = Wait-Started
                    }
                } catch { }
            }
            if (-not $started -and -not $script:blockedByPolicy) {
                try { Start-Process -FilePath $Exe -WorkingDirectory $Dest -ErrorAction Stop }
                catch { Test-Blocked $_.Exception; if (-not $script:blockedByPolicy) { throw } }
                $started = Wait-Started
            }
            if ($script:blockedByPolicy) { Say-Blocked }
            Write-Host ''
            if ($started) { Say "Rick $version is on your screen, bottom-right." }
            else { Say "Installed $version, but he did not start. Try: $Exe" }
        }

        # --- agent connections -----------------------------------------------
        # Refresh hooks you already wired (new events, new path). Never wires
        # anything new on its own.
        if ((Invoke-Rick '--hooks status --codex').Code -eq 0) {
            if ((Invoke-Rick '--hooks add --codex').Code -ne 0) { Say "Couldn't refresh Rick's Codex hooks. Use Follow Codex in his menu." }
        }
        $claudeWired = (Invoke-Rick '--hooks status').Code -eq 0
        if ($claudeWired) {
            if ((Invoke-Rick '--hooks add').Code -ne 0) { Say "Couldn't refresh Rick's hooks. Use Follow Claude Code in his menu." }
        }
        # Offer the connection here, once. Headless runs (the in-app updater,
        # or no console to answer from) skip it; the menu covers them later.
        # Declining is remembered so updates never nag.
        $interactive = (-not $Auto) -and [Environment]::UserInteractive -and -not [Console]::IsInputRedirected `
            -and -not ([Environment]::GetCommandLineArgs() | Where-Object { $_ -like '-NonI*' })
        if ($interactive -and (Test-Path (Join-Path $env:USERPROFILE '.claude')) -and -not $claudeWired `
                -and -not (Test-Path (Join-Path $Dest '.hooks-declined'))) {
            Write-Host ''
            $answer = Read-Host '  Make Rick follow Claude Code? [Y/n]'
            if ($answer -match '^\s*[Nn]') {
                New-Item -ItemType File -Force -Path (Join-Path $Dest '.hooks-declined') | Out-Null
                Say 'Okay. Right-click Rick, then "Follow Claude Code", if you change your mind.'
            } else {
                $wired = Invoke-Rick '--hooks add'
                if ($wired.Code -eq 0) { Write-Host $wired.Output }
                else { Say "Couldn't wire the hooks ($($wired.Output)). Right-click Rick, then Follow Claude Code, to try again." }
            }
        }

        if (-not $Auto) {
            Write-Host ''
            Say 'Settings live in his tray icon (it may hide under the ^ by the clock),'
            Say 'or right-click him: Size, A Little Quiet, Follow Claude Code, and'
            Say 'Bring Him Back if you ever lose him.'
            Write-Host ''
            Say 'He updates himself when a new version lands (tray, Auto-Update to turn'
            Say 'that off). To remove him: Settings > Apps > Rick, or'
            Write-Host ''
            Write-Host ('    powershell -ExecutionPolicy Bypass -File "' + (Join-Path $Dest 'uninstall.ps1') + '"')
            Write-Host ''
        }
    } catch {
        $message = $_.Exception.Message
        if ($message.StartsWith('RICK:')) { $message = $message.Substring(5) }
        Write-Host ''
        Write-Host "  $message"
        Write-Host ''
        # A script file reports failure through its exit code (the in-app
        # updater reads it); pasted into a prompt, exit would close the window.
        if ($PSCommandPath) { exit 1 }
    } finally {
        if ($temp -and (Test-Path $temp)) { Remove-Item -Recurse -Force -Path $temp -ErrorAction SilentlyContinue }
    }
}

Install-Rick
