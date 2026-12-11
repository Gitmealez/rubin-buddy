param([string]$Source, [string]$Work, [switch]$TrustTestSigner)
# The installer's signed-build path, against temp folders only. A downloaded
# rick.exe must be used only when its checksum matches and Windows says it is
# validly signed by exactly the publisher in windows/signing.json; anything
# else falls back to building from source.
#
#   powershell -ExecutionPolicy Bypass -File windows\tests\check-signed-build.ps1 -Source <repo> -Work <temp dir>
#
# -TrustTestSigner (CI only, needs admin) also proves the happy path: it makes
# a throwaway code-signing certificate, trusts it machine-wide for the run,
# signs a build with it, and expects the installer to use that build. Never
# run it on your own PC: it adds a root certificate.
$ErrorActionPreference = 'Stop'
Remove-Item -Recurse -Force $Work -ErrorAction SilentlyContinue
New-Item -ItemType Directory -Force $Work | Out-Null
$fails = 0
function Check([string]$Name, [bool]$Ok) { if ($Ok) { Write-Output "ok   $Name" } else { Write-Output "FAIL $Name"; $script:fails++ } }

# A copy of the source that names a publisher, as it will once signing is set up.
$src = Join-Path $Work 'source'
New-Item -ItemType Directory -Force $src | Out-Null
foreach ($item in 'windows', 'frames', 'lines.txt', 'VERSION') {
    Copy-Item -Recurse -Path (Join-Path $Source $item) -Destination $src
}
Remove-Item -Recurse -Force -Path (Join-Path $src 'windows\build') -ErrorAction SilentlyContinue
function Set-Publisher([string]$Subject) {
    ('{ "subject": "' + $Subject + '" }') | Set-Content -Path (Join-Path $src 'windows\signing.json') -Encoding Ascii
}
Set-Publisher 'CN=Rick Test Signer'

# A build to "release", made the same way CI makes it.
$csc = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
$release = Join-Path $Work 'release'
New-Item -ItemType Directory -Force $release | Out-Null
$releasedExe = Join-Path $release 'rick.exe'
& $csc /nologo /target:winexe /optimize+ /codepage:65001 "/out:$releasedExe" /reference:System.Web.Extensions.dll `
    /reference:System.Drawing.dll /reference:System.Windows.Forms.dll /reference:System.Core.dll `
    ('/win32icon:' + (Join-Path $src 'windows\rick.ico')) (Join-Path $src 'windows\src\*.cs') | Out-Null
if ($LASTEXITCODE -ne 0) { throw 'test build failed' }
function Write-Checksum { (Get-FileHash -Algorithm SHA256 -Path $releasedExe).Hash.ToLowerInvariant() + '  rick.exe' | Set-Content -Path (Join-Path $release 'rick.exe.sha256') -Encoding Ascii }

function Install-Once([string]$Name) {
    $home2 = Join-Path $Work $Name
    $env:RUBIN_SOURCE = $src
    $env:RUBIN_HOME = $home2
    $env:RUBIN_NO_STARTUP = '1'
    $env:RUBIN_AUTO = '1'
    $env:RUBIN_HOOKS_SETTINGS = Join-Path $Work 'settings.json'
    $env:RUBIN_RELEASE_BASE = $release
    $out = (& powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $src 'windows\install.ps1') 2>&1 | Out-String)
    [pscustomobject]@{ Output = $out; Code = $LASTEXITCODE; Exe = (Join-Path $home2 'rick.exe') }
}
function Same-File([string]$A, [string]$B) {
    (Test-Path $A) -and (Test-Path $B) -and ((Get-FileHash $A).Hash -eq (Get-FileHash $B).Hash)
}

# 1. Unsigned, right checksum: refused, built from source.
Write-Checksum
$r = Install-Once 'unsigned'
Check 'unsigned build: install succeeds' ($r.Code -eq 0)
Check 'unsigned build: refused with the reason' ($r.Output -match 'Skipped the downloaded build \(its signature is NotSigned\)')
Check 'unsigned build: built from source instead' ($r.Output -match 'Building ')
Check 'unsigned build: the downloaded file is not what got installed' (-not (Same-File $r.Exe $releasedExe))

# 2. Wrong checksum: refused before looking at the signature.
'0000000000000000000000000000000000000000000000000000000000000000  rick.exe' | Set-Content -Path (Join-Path $release 'rick.exe.sha256') -Encoding Ascii
$r = Install-Once 'badsum'
Check 'checksum mismatch: refused' ($r.Output -match 'checksum does not match')
Check 'checksum mismatch: built from source' ($r.Code -eq 0 -and ($r.Output -match 'Building '))

# 3. No release for this version: quietly built from source.
Remove-Item -Force (Join-Path $release 'rick.exe.sha256')
$r = Install-Once 'missing'
Check 'no release: no complaint' ($r.Output -notmatch 'Skipped')
Check 'no release: built from source' ($r.Code -eq 0 -and ($r.Output -match 'Building '))

# 4. No publisher named: never even looks for a download.
Remove-Item -Force (Join-Path $src 'windows\signing.json')
Write-Checksum
$r = Install-Once 'nopublisher'
Check 'no publisher: built from source without trying' ($r.Code -eq 0 -and ($r.Output -match 'Building ') -and ($r.Output -notmatch 'Skipped'))

# 5. (CI) Validly signed by the named publisher: used. Signed by someone
#    else: refused.
if ($TrustTestSigner) {
    $cert = New-SelfSignedCertificate -Type CodeSigningCert -Subject 'CN=Rick Test Signer' -CertStoreLocation Cert:\CurrentUser\My -NotAfter (Get-Date).AddDays(2)
    $cer = Join-Path $Work 'signer.cer'
    Export-Certificate -Cert $cert -FilePath $cer | Out-Null
    $root = Import-Certificate -FilePath $cer -CertStoreLocation Cert:\LocalMachine\Root
    try {
        $sig = Set-AuthenticodeSignature -FilePath $releasedExe -Certificate $cert -HashAlgorithm SHA256
        Check "test build signed ($($sig.Status))" ($sig.Status -eq 'Valid')
        Write-Checksum
        Set-Publisher 'CN=Rick Test Signer'
        $r = Install-Once 'signed'
        Check 'signed build: install succeeds' ($r.Code -eq 0)
        Check 'signed build: used, and says by whom' ($r.Output -match 'Using the signed build of .* \(signed by Rick Test Signer\)')
        Check 'signed build: exactly the released file is installed' (Same-File $r.Exe $releasedExe)

        Set-Publisher 'CN=Someone Else'
        $r = Install-Once 'otherpublisher'
        Check 'other publisher: refused' ($r.Output -match 'it is signed by CN=Rick Test Signer')
        Check 'other publisher: built from source' ($r.Code -eq 0 -and -not (Same-File $r.Exe $releasedExe))
    } finally {
        Remove-Item -Path ("Cert:\LocalMachine\Root\" + $root.Thumbprint) -ErrorAction SilentlyContinue
        Remove-Item -Path ("Cert:\CurrentUser\My\" + $cert.Thumbprint) -ErrorAction SilentlyContinue
    }
}

foreach ($v in 'RUBIN_SOURCE', 'RUBIN_HOME', 'RUBIN_NO_STARTUP', 'RUBIN_AUTO', 'RUBIN_HOOKS_SETTINGS', 'RUBIN_RELEASE_BASE') {
    Remove-Item -Path "Env:$v" -ErrorAction SilentlyContinue
}
Remove-Item -Recurse -Force $Work -ErrorAction SilentlyContinue
if ($fails) { Write-Output "$fails check(s) failed"; exit 1 }
Write-Output 'all passed'
