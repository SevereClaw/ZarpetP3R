# Builds ZarpetP3R.exe and the release zip into .\dist
# Windows: uses csc.exe from .NET Framework 4.x. Linux: uses Mono's mcs.
param([string]$Version)
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
Set-Location $repo
. (Join-Path $repo 'utils/updater.ps1') -LibraryOnly   # New-ZManifest

if (-not $Version) {
    $m = Select-String -LiteralPath (Join-Path $repo 'service.bat') -Pattern 'set "LOCAL_VERSION=([^"]+)"' | Select-Object -First 1
    $Version = $m.Matches[0].Groups[1].Value
}
$name  = "ZarpetP3R-$Version"
$dist  = Join-Path $repo 'dist'
$stage = Join-Path $dist $name
if (Test-Path $dist) { Remove-Item $dist -Recurse -Force }
New-Item -ItemType Directory -Path $stage -Force | Out-Null

# --- copy release files (everything tracked by git, minus dev-only stuff)
$skip = '^(\.github/|launcher/|\.gitattributes$|\.gitignore$)'
$files = git -C $repo ls-files | Where-Object { $_ -notmatch $skip }
foreach ($f in $files) {
    $dst = Join-Path $stage $f
    New-Item -ItemType Directory -Path (Split-Path -Parent $dst) -Force | Out-Null
    Copy-Item -LiteralPath (Join-Path $repo $f) -Destination $dst -Force
}

# --- compile the launcher
$exe = Join-Path $stage 'ZarpetP3R.exe'
$src = Join-Path $repo 'launcher/Launcher.cs'
$ico = Join-Path $repo 'launcher/zarpet.ico'
$man = Join-Path $repo 'launcher/app.manifest'
$numeric = (([regex]::Matches(($Version -replace '(?i)p5r', ''), '\d+') | ForEach-Object { $_.Value }) + @('0','0','0','0'))[0..3] -join '.'
$verSrc = Join-Path $dist 'Version.cs'
"[assembly: System.Reflection.AssemblyVersion(`"$numeric`")]`n[assembly: System.Reflection.AssemblyFileVersion(`"$numeric`")]`n[assembly: System.Reflection.AssemblyInformationalVersion(`"$Version`")]" |
    Set-Content -LiteralPath $verSrc -Encoding UTF8

$common = @('/nologo', '/codepage:65001', '/target:winexe', '/platform:anycpu', '/optimize+', "/out:$exe",
            '/r:System.Windows.Forms.dll', $src, $verSrc)
$csc = $null
if ($env:WINDIR) { $csc = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe' }
if ($csc -and (Test-Path $csc)) {
    & $csc @common "/win32icon:$ico" "/win32manifest:$man"
} elseif (Get-Command mcs -ErrorAction SilentlyContinue) {
    # mcs cannot embed a manifest: pack icon + manifest into a .res with windres
    $windres = Get-Command x86_64-w64-mingw32-windres, windres -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $windres) { throw 'mcs build needs windres (binutils-mingw-w64) to embed the admin manifest' }
    $rc = Join-Path $dist 'app.rc'; $res = Join-Path $dist 'app.res'
    "1 24 `"$man`"`n1 ICON `"$ico`"`n" | Set-Content -LiteralPath $rc -Encoding ascii
    & $windres.Source -O res -i $rc -o $res
    if ($LASTEXITCODE -ne 0) { throw 'windres failed' }
    & mcs @common "-win32res:$res"
    Remove-Item $rc, $res -Force
} else { throw 'No C# compiler found (csc.exe or mcs)' }
if ($LASTEXITCODE -ne 0 -or -not (Test-Path $exe)) { throw 'Launcher build failed' }

# --- manifest: every shipped file with its SHA-256. The updater removes only files listed in the
# installed version's manifest (and not changed by the user), so the user's own files stay.
$manifest = Join-Path $stage 'utils/manifest.txt'
$lines = @(New-ZManifest $stage)
[IO.File]::WriteAllText($manifest, ($lines -join "`r`n") + "`r`n", (New-Object Text.UTF8Encoding($false)))
Write-Host "Manifest: $($lines.Count) files"

# --- zip
$zip = Join-Path $dist "$name.zip"
Add-Type -AssemblyName System.IO.Compression.FileSystem
[IO.Compression.ZipFile]::CreateFromDirectory($stage, $zip, [IO.Compression.CompressionLevel]::Optimal, $true)
Remove-Item $verSrc -Force
# checksum next to the zip: the updater uses it when the GitHub API is unavailable
$sha = "$zip.sha256"
$hash = (Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash.ToLowerInvariant()
[IO.File]::WriteAllText($sha, "$hash  $name.zip`n", [Text.Encoding]::ASCII)
Write-Host "Built $zip ($hash)"
$outFile = $env:GITHUB_OUTPUT
if (-not $outFile) { $outFile = Join-Path $dist 'out.txt' }
"zip=$zip" | Out-File -FilePath $outFile -Append -Encoding utf8
"sha256=$sha" | Out-File -FilePath $outFile -Append -Encoding utf8
"version=$Version" | Out-File -FilePath $outFile -Append -Encoding utf8
