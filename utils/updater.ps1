# ZarpetP3R updater: shared update code for the GUI, the background task and the build.
#
#   updater.ps1 -LibraryOnly   dot-source: defines functions, does nothing
#   updater.ps1                background run (scheduled task "ZarpetP3R AutoUpdate"):
#                              checks GitHub releases and installs a newer build
#                              when utils\check_updates.enabled says AUTO
#   updater.ps1 -Force         same, ignoring the mode file

param(
    [switch]$LibraryOnly,
    [switch]$Force
)

$ZUpdRoot     = Split-Path -Parent (Split-Path -Parent $PSCommandPath)
$ZUpdRepo     = 'SevereClaw/ZarpetP3R'
$ZUpdApi      = "https://api.github.com/repos/$ZUpdRepo/releases/latest"
$ZUpdPage     = "https://github.com/$ZUpdRepo/releases/latest"
$ZUpdDownload = "https://github.com/$ZUpdRepo/releases/download/"
$ZUpdModeFile = Join-Path $ZUpdRoot 'utils\check_updates.enabled'
$ZUpdTask     = 'ZarpetP3R AutoUpdate'
$ZUpdMutex    = 'Global\ZarpetP3R-GUI'
$ZUpdManifest = 'utils\manifest.txt'      # shipped files and their SHA-256 (made by launcher\build.ps1)
$ZUpdBackup   = 'utils\backup'            # files of the previous version, for a rollback
$ZUpdSkip     = 'utils\update_skip.txt'   # version the user rolled back from: not installed automatically
$ZUpdRetries  = 6                         # attempts per file while it is locked
# user state that must survive an update
$ZUpdPreserve = @('lists\ipset-all.txt', 'lists\ipset-all.txt.backup', 'bin\ACTIVE_DISCORD_UDP.bin', 'bin\ACTIVE_GAME_UDP.bin',
                  'lists\list-general-user.txt', 'lists\list-exclude-user.txt', 'lists\ipset-exclude-user.txt')
$ZUpdKeep     = @('utils\check_updates.enabled')   # the user's update mode: never replaced or removed
$ZUpdNoDigest = 'У релиза нет контрольной суммы SHA-256 — обновление отменено. Скачайте архив со страницы релизов вручную.'

# --- versions ----------------------------------------------------------------
# "2.0.1b-p5r.3" -> base numbers 2,0,1, letter "b", build 3
function ConvertTo-ZVersionParts([string]$v) {
    $v = ($v -replace '^[vV]', '').Trim()
    $build = 0
    if ($v -match '(?i)^(.*?)-p5r\.?(\d+)$') { $v = $Matches[1]; $build = [int64]$Matches[2] }
    $nums = @([regex]::Matches($v, '\d+') | ForEach-Object { [int64]$_.Value })
    $suffix = ''
    if ($v -match '\d([a-zA-Z]+)$') { $suffix = $Matches[1].ToLower() }
    [pscustomobject]@{ Nums = $nums; Suffix = $suffix; Build = $build }
}

# 1 if a is newer, -1 if older, 0 if equal
function Compare-AppVersion([string]$a, [string]$b) {
    $pa = ConvertTo-ZVersionParts $a
    $pb = ConvertTo-ZVersionParts $b
    $n = [Math]::Max($pa.Nums.Count, $pb.Nums.Count)
    for ($i = 0; $i -lt $n; $i++) {
        $x = 0; $y = 0
        if ($i -lt $pa.Nums.Count) { $x = $pa.Nums[$i] }
        if ($i -lt $pb.Nums.Count) { $y = $pb.Nums[$i] }
        if ($x -gt $y) { return 1 }
        if ($x -lt $y) { return -1 }
    }
    $c = [string]::CompareOrdinal($pa.Suffix, $pb.Suffix)
    if ($c -gt 0) { return 1 }
    if ($c -lt 0) { return -1 }
    if ($pa.Build -gt $pb.Build) { return 1 }
    if ($pa.Build -lt $pb.Build) { return -1 }
    return 0
}

function Get-ZLocalVersion([string]$root = $ZUpdRoot) {
    $bat = Join-Path $root 'service.bat'
    if (Test-Path -LiteralPath $bat) {
        foreach ($line in [IO.File]::ReadAllLines($bat)) {
            if ($line -match 'set "LOCAL_VERSION=([^"]+)"') { return $Matches[1] }
        }
    }
    return '?'
}

# off | ask | auto  (file absent = off; "ENABLED" = ask, kept for service.bat)
function Get-ZUpdateMode([string]$file = $ZUpdModeFile) {
    if (-not (Test-Path -LiteralPath $file)) { return 'off' }
    $t = ''
    try { $t = ([IO.File]::ReadAllText($file)).Trim() } catch { }
    if ($t -match '(?i)^AUTO') { return 'auto' }
    return 'ask'
}

function Set-ZUpdateMode([string]$mode, [string]$file = $ZUpdModeFile) {
    switch ($mode) {
        'off'  { Remove-Item -LiteralPath $file -Force -ErrorAction SilentlyContinue }
        'auto' { [IO.File]::WriteAllText($file, "AUTO`r`n", [Text.Encoding]::ASCII) }
        default { [IO.File]::WriteAllText($file, "ENABLED`r`n", [Text.Encoding]::ASCII) }
    }
}

# version the user rolled back from: the automatic update leaves it (and older) alone
function Get-ZSkippedVersion([string]$Root = $ZUpdRoot) {
    $f = Join-ZPath $Root $ZUpdSkip
    if (-not (Test-Path -LiteralPath $f -PathType Leaf)) { return $null }
    try { $v = ([IO.File]::ReadAllText($f)).Trim(); if ($v) { return $v } } catch { }
    return $null
}
function Test-ZVersionSkipped([string]$Version, [string]$Root = $ZUpdRoot) {
    $s = Get-ZSkippedVersion $Root
    return [bool]($s -and $Version -and (Compare-AppVersion $Version $s) -le 0)
}
function Remove-ZSkip([string]$Root = $ZUpdRoot) {
    Remove-Item -LiteralPath (Join-ZPath $Root $ZUpdSkip) -Force -ErrorAction SilentlyContinue
}

# --- latest release --------------------------------------------------------------
function Enable-ZTls {
    try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch { }
}

# release files may only come from this repository's releases
function Test-ZDownloadUrl([string]$Url) {
    return [bool]($Url -and $Url.StartsWith($ZUpdDownload, [StringComparison]::OrdinalIgnoreCase) -and $Url -notmatch '\.\.|[?#]')
}

# "<hex>  file.zip" published next to the zip -> "sha256:<hex>", or $null
function Get-ZShaFile([string]$Url) {
    $ProgressPreference = 'SilentlyContinue'
    try {
        $r = Invoke-WebRequest -Uri $Url -UseBasicParsing -TimeoutSec 15
        $t = $r.Content
        if ($t -is [byte[]]) { $t = [Text.Encoding]::ASCII.GetString($t) }
        if ([string]$t -match '^\s*([0-9a-fA-F]{64})\b') { return 'sha256:' + $Matches[1].ToLowerInvariant() }
    } catch { }
    return $null
}

# tag of the latest release from github.com itself: /releases/latest redirects to /releases/tag/<tag>
function Get-ZLatestTag {
    $rq = [Net.HttpWebRequest]::Create($ZUpdPage)
    $rq.Method = 'HEAD'; $rq.AllowAutoRedirect = $false; $rq.Timeout = 15000; $rq.UserAgent = 'ZarpetP3R-updater'
    $resp = $null
    try { $resp = $rq.GetResponse() }
    catch [Net.WebException] { $resp = $_.Exception.Response; if (-not $resp) { throw } }
    try { $loc = [string]$resp.Headers['Location'] } finally { $resp.Close() }
    if ($loc -notmatch '/releases/tag/([^/?#]+)$') { throw 'на странице релизов нет последней версии' }
    $tag = [Uri]::UnescapeDataString($Matches[1])
    if ($tag -notmatch '^[vV]?\d+(\.\d+)+[a-z]*-p5r\.\d+$') { throw "непонятный тег релиза: $tag" }
    return $tag
}

function Get-ZLatestRelease {
    $ProgressPreference = 'SilentlyContinue'
    Enable-ZTls
    $res = [ordered]@{ Tag = $null; Version = $null; ZipUrl = $null; ZipName = $null; Digest = $null; Notes = ''; Source = 'api'; Error = $null }
    $apiError = $null
    try {
        $r = Invoke-RestMethod -Uri $ZUpdApi -UseBasicParsing -TimeoutSec 15 -Headers @{ Accept = 'application/vnd.github+json' }
        $res.Tag = [string]$r.tag_name
        $res.Version = $res.Tag.TrimStart('v', 'V')
        $res.Notes = [string]$r.body
        $asset = @($r.assets | Where-Object { $_.name -like '*.zip' }) | Select-Object -First 1
        if ($asset) {
            $url = [string]$asset.browser_download_url
            if (-not (Test-ZDownloadUrl $url)) { throw "ссылка на архив ведёт не на релизы $ZUpdRepo" }
            $res.ZipUrl = $url
            $res.ZipName = [string]$asset.name
            if ($asset.PSObject.Properties['digest'] -and $asset.digest) { $res.Digest = [string]$asset.digest }
            if (-not $res.Digest) {
                $sha = @($r.assets | Where-Object { $_.name -eq ($res.ZipName + '.sha256') }) | Select-Object -First 1
                if ($sha -and (Test-ZDownloadUrl ([string]$sha.browser_download_url))) { $res.Digest = Get-ZShaFile ([string]$sha.browser_download_url) }
            }
        }
        return [pscustomobject]$res
    } catch {
        $code = $null
        try { $code = [int]$_.Exception.Response.StatusCode } catch { }
        if ($code -eq 404) { $res.Error = 'В репозитории ещё нет релизов'; return [pscustomobject]$res }
        $apiError = $_.Exception.Message
    }
    # The API answers 60 requests an hour per IP, and many users of one provider share an IP.
    # The release page has no such limit: take the tag from it and the checksum from the .sha256 file.
    try {
        $tag = Get-ZLatestTag
        $ver = $tag.TrimStart('v', 'V')
        $res = [ordered]@{ Tag = $tag; Version = $ver; ZipUrl = ($ZUpdDownload + $tag + '/ZarpetP3R-' + $ver + '.zip')
                           ZipName = "ZarpetP3R-$ver.zip"; Digest = $null; Notes = ''; Source = 'page'; Error = $null }
        $res.Digest = Get-ZShaFile ($res.ZipUrl + '.sha256')
    } catch {
        $res.Error = "$apiError (страница релизов: $($_.Exception.Message))"
    }
    [pscustomobject]$res
}

# --- commands ----------------------------------------------------------------
function Invoke-ZCmd([string]$CmdLine, [string]$root = $ZUpdRoot, [hashtable]$Env = @{}) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $env:ComSpec
    $psi.Arguments = '/d /s /c "' + $CmdLine + ' 2>&1"'
    $psi.WorkingDirectory = $root
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardInput = $true
    $psi.CreateNoWindow = $true
    foreach ($k in $Env.Keys) { $psi.EnvironmentVariables[$k] = [string]$Env[$k] }
    try { $psi.StandardOutputEncoding = [Text.Encoding]::GetEncoding([Globalization.CultureInfo]::CurrentCulture.TextInfo.OEMCodePage) } catch { }
    $p = [Diagnostics.Process]::Start($psi)
    $p.StandardInput.Close()
    $out = $p.StandardOutput.ReadToEnd()
    $p.WaitForExit()
    [pscustomobject]@{ Code = $p.ExitCode; Out = $out }
}

function Get-ZServiceStrategy {
    try {
        $p = Get-ItemProperty -LiteralPath 'HKLM:\System\CurrentControlSet\Services\zapret' -Name 'zapret-discord-youtube' -ErrorAction Stop
        return [string]$p.'zapret-discord-youtube'
    } catch { return $null }
}

function Install-ZServiceStrategy([string]$name, [string]$root = $ZUpdRoot) {
    $r = Invoke-ZCmd ('"' + (Join-Path $root 'service.bat') + '" gui_install "' + $name + '.bat"') $root @{ NO_UPDATE_CHECK = '1' }
    return $r
}

# stop the bypass: files in bin are locked while winws2/WinDivert run
function Stop-ZBypass([string]$Root = $ZUpdRoot) {
    foreach ($c in @('net stop zapret', 'sc delete zapret', 'taskkill /IM winws.exe /IM winws2.exe /F',
                     'net stop WinDivert', 'sc delete WinDivert', 'net stop WinDivert14', 'sc delete WinDivert14')) {
        $null = Invoke-ZCmd $c $Root
    }
    Start-Sleep -Milliseconds 1200
}

# --- files and manifest ----------------------------------------------------------
# Keys are relative paths with "\" (as on Windows); Join-ZPath turns them into real paths.
function Join-ZPath([string]$Base, [string]$Key) {
    Join-Path $Base ($Key -replace '\\', [IO.Path]::DirectorySeparatorChar)
}

# a relative path that stays inside the folder
function Test-ZSafeKey([string]$Key) {
    return [bool]($Key -and $Key -notmatch '(^|\\)\.\.(\\|$)' -and $Key -notmatch '^[\\/]' -and $Key -notmatch ':')
}

function Get-ZTreeFiles([string]$Dir) {
    $base = [IO.Path]::GetFullPath($Dir).TrimEnd('\', '/')
    $list = foreach ($f in @(Get-ChildItem -LiteralPath $base -Recurse -File -Force -ErrorAction Stop)) {
        $rel = $f.FullName.Substring($base.Length).TrimStart('\', '/')
        [pscustomobject]@{ Key = ($rel -replace '/', '\'); Path = $f.FullName; Length = $f.Length }
    }
    $list | Sort-Object Key
}

function Get-ZFileHash([string]$Path) { (Get-FileHash -LiteralPath $Path -Algorithm SHA256 -ErrorAction Stop).Hash.ToLowerInvariant() }

# hash, or $null when the file cannot be read right now (opened without sharing by another program)
function Get-ZFileHashOrNull([string]$Path) { try { Get-ZFileHash $Path } catch { $null } }

# lines "<sha256>  <key>" for every file of a release folder
function New-ZManifest([string]$Dir) {
    foreach ($f in @(Get-ZTreeFiles $Dir)) {
        if ($f.Key -ieq $ZUpdManifest) { continue }
        (Get-ZFileHash $f.Path) + '  ' + $f.Key
    }
}

# key -> sha256 (case-insensitive), or $null when there is no manifest
function Read-ZManifest([string]$File) {
    if (-not (Test-Path -LiteralPath $File -PathType Leaf)) { return $null }
    $m = New-Object 'System.Collections.Generic.Dictionary[string,string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach ($line in [IO.File]::ReadAllLines($File)) {
        if ($line -match '^([0-9a-fA-F]{64})\s+(\S.*)$') {
            $k = $Matches[2].Trim()
            if (Test-ZSafeKey $k) { $m[$k] = $Matches[1].ToLowerInvariant() }
        }
    }
    return ,$m
}

function Copy-ZFileRetry([string]$Src, [string]$Dst) {
    $dir = Split-Path -Parent $Dst
    if ($dir) { [void][IO.Directory]::CreateDirectory($dir) }
    for ($i = 1; ; $i++) {
        try {
            if (Test-Path -LiteralPath $Dst -PathType Leaf) { $fi = New-Object IO.FileInfo $Dst; if ($fi.IsReadOnly) { $fi.IsReadOnly = $false } }
            [IO.File]::Copy($Src, $Dst, $true)
            return
        } catch {
            if ($i -ge $ZUpdRetries) { throw }
            Start-Sleep -Milliseconds 700
        }
    }
}

function Remove-ZFileRetry([string]$Path) {
    for ($i = 1; ; $i++) {
        try {
            if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return }
            $fi = New-Object IO.FileInfo $Path; if ($fi.IsReadOnly) { $fi.IsReadOnly = $false }
            [IO.File]::Delete($Path)
            return
        } catch {
            if ($i -ge $ZUpdRetries) { throw }
            Start-Sleep -Milliseconds 700
        }
    }
}

# undo the steps of an update, last first; returns the keys it could not restore
function Restore-ZPlan($Items, [string]$BackupFiles) {
    $bad = @()
    for ($i = $Items.Count - 1; $i -ge 0; $i--) {
        $s = $Items[$i]
        try {
            if ($s.Existed) { if ($s.BackedUp) { Copy-ZFileRetry (Join-ZPath $BackupFiles $s.Key) $s.Dst } }
            else { Remove-ZFileRetry $s.Dst }
        } catch { $bad += $s.Key }
    }
    $bad
}

# --- the update itself ---------------------------------------------------------
# Installs a downloaded release zip into $Root:
#  - refuses a zip without a matching SHA-256;
#  - replaces changed files, adds new ones; keeps user lists, ipset, active fakes and the update mode;
#  - removes only files the previous release shipped (utils\manifest.txt) and the user did not change,
#    so own strategies and other own files stay;
#  - saves every replaced or removed file to utils\backup: on any failure everything is put back,
#    after a success the previous version can be restored with Invoke-ZRollback.
function Install-ZUpdatePackage {
    param(
        [Parameter(Mandatory)][string]$Root,
        [Parameter(Mandatory)][string]$ZipPath,
        [string]$Digest,
        [string]$WorkDir,
        [switch]$NoServiceStop      # tests: never touch services
    )
    $log = New-Object System.Collections.Generic.List[string]
    if ($Digest -notmatch '^sha256:([0-9a-fA-F]{64})$') { throw $ZUpdNoDigest }
    $want = $Matches[1].ToLowerInvariant()
    $got = Get-ZFileHash $ZipPath
    if ($got -ne $want) { throw "Контрольная сумма архива не совпала с опубликованной ($got) — обновление отменено" }
    $log.Add('SHA-256 архива совпадает с опубликованной')

    if (-not $WorkDir) { $WorkDir = Split-Path -Parent $ZipPath }
    $ex = Join-Path $WorkDir ('x-' + [guid]::NewGuid().ToString('N'))
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    [IO.Compression.ZipFile]::ExtractToDirectory($ZipPath, $ex)
    try {
        $svcBat = @(Get-ChildItem -LiteralPath $ex -Recurse -Filter 'service.bat' -File) | Sort-Object { $_.FullName.Length } | Select-Object -First 1
        if (-not $svcBat) { throw 'В архиве нет service.bat' }
        $src = $svcBat.DirectoryName
        foreach ($must in @('bin\winws2.exe', 'utils\zapret-gui.ps1', 'utils\updater.ps1')) {
            if (-not (Test-Path -LiteralPath (Join-ZPath $src $must))) { throw "В архиве нет $must" }
        }
        $from = Get-ZLocalVersion $Root
        $to = Get-ZLocalVersion $src

        $newFiles = @(Get-ZTreeFiles $src)
        $newKeys = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
        foreach ($f in $newFiles) { [void]$newKeys.Add($f.Key) }
        $old = Read-ZManifest (Join-ZPath $Root $ZUpdManifest)

        $plan = New-Object System.Collections.Generic.List[object]
        foreach ($f in $newFiles) {
            if ($ZUpdKeep -contains $f.Key) { continue }
            $dst = Join-ZPath $Root $f.Key
            $exists = Test-Path -LiteralPath $dst -PathType Leaf
            if ($exists -and ($ZUpdPreserve -contains $f.Key)) { continue }
            # unchanged: no need to touch it (it may be open by a running program);
            # a file that cannot be read counts as changed: replacing it then fails and everything is put back
            if ($exists -and (Get-Item -LiteralPath $dst -Force).Length -eq $f.Length -and (Get-ZFileHashOrNull $dst) -eq (Get-ZFileHash $f.Path)) {
                continue
            }
            $plan.Add([pscustomobject]@{ Kind = 'copy'; Key = $f.Key; Src = $f.Path; Dst = $dst; Existed = $exists; BackedUp = $false })
        }
        if ($old) {
            foreach ($k in @($old.Keys | Sort-Object)) {
                if ($newKeys.Contains($k) -or ($ZUpdPreserve -contains $k) -or ($ZUpdKeep -contains $k)) { continue }
                $dst = Join-ZPath $Root $k
                if (-not (Test-Path -LiteralPath $dst -PathType Leaf)) { continue }
                $h = Get-ZFileHashOrNull $dst
                if (-not $h) { $log.Add("Оставлен, файл занят другой программой: $k"); continue }
                if ($h -ne $old[$k]) { $log.Add("Оставлен, вы его меняли: $k"); continue }
                $plan.Add([pscustomobject]@{ Kind = 'delete'; Key = $k; Src = $null; Dst = $dst; Existed = $true; BackedUp = $false })
            }
        } else {
            $log.Add('Списка файлов прошлой версии нет — старые файлы не удаляются')
        }

        if ($plan.Count -eq 0) {
            $log.Add('Все файлы уже совпадают с новой версией')
            Remove-ZSkip $Root
            return [pscustomobject]@{ Ok = $true; RolledBack = $false; Failed = @(); Log = ($log -join "`r`n"); From = $from; To = $to }
        }
        if (-not $NoServiceStop) {
            Stop-ZBypass $Root
            $log.Add('Обход остановлен, службы удалены на время обновления')
        }

        $bkNew = Join-ZPath $Root ($ZUpdBackup + '.new')
        if (Test-Path -LiteralPath $bkNew) { Remove-Item -LiteralPath $bkNew -Recurse -Force }
        $bkFiles = Join-Path $bkNew 'files'
        [void][IO.Directory]::CreateDirectory($bkFiles)
        $done = New-Object System.Collections.Generic.List[object]
        $fail = $null; $why = ''
        foreach ($s in $plan) {
            try {
                if ($s.Existed) { Copy-ZFileRetry $s.Dst (Join-ZPath $bkFiles $s.Key); $s.BackedUp = $true }
                if ($s.Kind -eq 'copy') { Copy-ZFileRetry $s.Src $s.Dst } else { Remove-ZFileRetry $s.Dst }
                $done.Add($s)
            } catch { $fail = $s; $why = $_.Exception.Message; break }
        }

        if ($fail) {
            $undo = New-Object System.Collections.Generic.List[object]
            foreach ($s in $done) { $undo.Add($s) }
            $undo.Add($fail)
            $bad = @(Restore-ZPlan $undo $bkFiles)
            $log.Add("Не удалось заменить $($fail.Key): $why")
            if ($bad.Count) {
                $log.Add('Не удалось вернуть: ' + ($bad -join ', ') + ". Их прошлые версии лежат в $ZUpdBackup.new\files")
            } else {
                Remove-Item -LiteralPath $bkNew -Recurse -Force -ErrorAction SilentlyContinue
                $log.Add("Обновление отменено, файлы версии $from на месте")
            }
            return [pscustomobject]@{ Ok = $false; RolledBack = ($bad.Count -eq 0); Failed = @(@($fail.Key) + $bad | Select-Object -Unique)
                                      Log = ($log -join "`r`n"); From = $from; To = $to }
        }

        # success: keep the previous version for a rollback
        $added = [string[]]@($done | Where-Object { $_.Kind -eq 'copy' -and -not $_.Existed } | ForEach-Object { $_.Key })
        [IO.File]::WriteAllLines((Join-Path $bkNew 'added.txt'), $added)
        [IO.File]::WriteAllText((Join-Path $bkNew 'state.txt'), "from=$from`r`nto=$to`r`ndate=$((Get-Date).ToString('yyyy-MM-dd HH:mm'))`r`n")
        $bk = Join-ZPath $Root $ZUpdBackup
        if (Test-Path -LiteralPath $bk) { Remove-Item -LiteralPath $bk -Recurse -Force -ErrorAction SilentlyContinue }
        try { [IO.Directory]::Move($bkNew, $bk); $kept = $true } catch { $kept = $false; $log.Add('Резервную копию сохранить не удалось: ' + $_.Exception.Message) }
        Remove-ZSkip $Root
        $nCopy = @($done | Where-Object { $_.Kind -eq 'copy' }).Count
        $nDel = @($done | Where-Object { $_.Kind -eq 'delete' }).Count
        $log.Add("Обновлено файлов: $nCopy (новых: $($added.Count)), удалено устаревших: $nDel")
        foreach ($s in $done) { if ($s.Kind -eq 'delete') { $log.Add("Удалён: $($s.Key)") } }
        if ($kept) { $log.Add("Прошлая версия $from сохранена в $ZUpdBackup — её можно вернуть") }
        return [pscustomobject]@{ Ok = $true; RolledBack = $false; Failed = @(); Log = ($log -join "`r`n"); From = $from; To = $to }
    } finally {
        Remove-Item -LiteralPath $ex -Recurse -Force -ErrorAction SilentlyContinue
    }
}

# Downloads the release zip into the program folder (only admins can write there) and installs it.
function Invoke-ZarpetUpdateFiles([string]$Root, [string]$ZipUrl, [string]$Digest) {
    if ($Digest -notmatch '^sha256:[0-9a-fA-F]{64}$') { throw $ZUpdNoDigest }
    if (-not (Test-ZDownloadUrl $ZipUrl)) { throw "Ссылка на архив ведёт не на релизы $ZUpdRepo — обновление отменено" }
    $ProgressPreference = 'SilentlyContinue'   # the progress bar slows downloads down many times in PowerShell 5.1
    Enable-ZTls
    $utils = Join-ZPath $Root 'utils'
    # left over from an interrupted update
    Get-ChildItem -LiteralPath $utils -Directory -Filter '.update-*' -Force -ErrorAction SilentlyContinue |
        Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
    $tmp = Join-Path $utils ('.update-' + [guid]::NewGuid().ToString('N'))
    [void][IO.Directory]::CreateDirectory($tmp)
    try {
        $zip = Join-Path $tmp 'update.zip'
        Invoke-WebRequest -Uri $ZipUrl -OutFile $zip -UseBasicParsing -TimeoutSec 180
        if (-not (Test-Path -LiteralPath $zip) -or (Get-Item -LiteralPath $zip).Length -lt 100000) { throw 'Архив обновления не скачался' }
        Install-ZUpdatePackage -Root $Root -ZipPath $zip -Digest $Digest -WorkDir $tmp
    } finally {
        Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
    }
}

# --- rollback --------------------------------------------------------------------
# What utils\backup holds: From = the saved version, To = the version installed over it.
function Get-ZBackupInfo([string]$Root = $ZUpdRoot) {
    $st = Join-ZPath $Root ($ZUpdBackup + '\state.txt')
    if (-not (Test-Path -LiteralPath $st -PathType Leaf)) { return $null }
    $from = $null; $to = $null; $date = ''
    foreach ($line in [IO.File]::ReadAllLines($st)) {
        if ($line -match '^from=(.+)$') { $from = $Matches[1].Trim() }
        elseif ($line -match '^to=(.+)$') { $to = $Matches[1].Trim() }
        elseif ($line -match '^date=(.+)$') { $date = $Matches[1].Trim() }
    }
    if (-not $from -or -not $to) { return $null }
    $cur = Get-ZLocalVersion $Root
    # $cur -eq $from: an earlier rollback stopped half-way and can be repeated
    [pscustomobject]@{ From = $from; To = $to; Date = $date; Usable = ($cur -eq $to -or $cur -eq $from) }
}

# Puts the previous version back and remembers not to install the newer one automatically.
function Invoke-ZRollback([string]$Root = $ZUpdRoot, [switch]$NoServiceStop) {
    $info = Get-ZBackupInfo $Root
    if (-not $info) { throw 'Резервной копии прошлой версии нет' }
    if (-not $info.Usable) { throw "Резервная копия сделана для версии $($info.To), а установлена $(Get-ZLocalVersion $Root)" }
    $bk = Join-ZPath $Root $ZUpdBackup
    $files = Join-Path $bk 'files'
    $log = New-Object System.Collections.Generic.List[string]
    if (-not $NoServiceStop) { Stop-ZBypass $Root; $log.Add('Обход остановлен, службы удалены на время отката') }
    $failed = @(); $n = 0; $nDel = 0
    if (Test-Path -LiteralPath $files) {
        foreach ($f in @(Get-ZTreeFiles $files)) {
            if (-not (Test-ZSafeKey $f.Key)) { continue }
            try { Copy-ZFileRetry $f.Path (Join-ZPath $Root $f.Key); $n++ } catch { $failed += $f.Key }
        }
    }
    $addedFile = Join-Path $bk 'added.txt'
    if (Test-Path -LiteralPath $addedFile) {
        foreach ($k in [IO.File]::ReadAllLines($addedFile)) {
            $k = $k.Trim()
            if (-not (Test-ZSafeKey $k)) { continue }
            $p = Join-ZPath $Root $k
            if (Test-Path -LiteralPath $p -PathType Leaf) { try { Remove-ZFileRetry $p; $nDel++ } catch { $failed += $k } }
        }
    }
    if ($failed.Count) {
        $log.Add('Не удалось вернуть: ' + ($failed -join ', ') + '. Резервная копия оставлена — попробуйте ещё раз.')
        return [pscustomobject]@{ Ok = $false; Failed = $failed; Log = ($log -join "`r`n"); Version = $info.From; Skipped = $info.To }
    }
    # the user's own strategies keep working with a version that does not know the "Auto TLS" profile
    if ([IO.File]::ReadAllText((Join-ZPath $Root 'service.bat')) -notmatch 'AutoListTCP') {
        foreach ($f in @(Get-ChildItem -LiteralPath $Root -Filter 'general (CUSTOM*.bat' -File)) {
            $t = [IO.File]::ReadAllText($f.FullName)
            $c = [regex]::Replace($t, '(?ms)^--name="Auto TLS".*?^--new \^\r?\n(\r?\n)?', '')
            if ($c -ne $t) { [IO.File]::WriteAllText($f.FullName, $c, [Text.Encoding]::ASCII) }
        }
    }
    [IO.File]::WriteAllText((Join-ZPath $Root $ZUpdSkip), $info.To)
    Remove-Item -LiteralPath $bk -Recurse -Force -ErrorAction SilentlyContinue
    $log.Add("Возвращена версия $($info.From): файлов $n, убрано новых $nDel.")
    $log.Add("Версия $($info.To) больше не поставится сама — только кнопкой «ОБНОВИТЬ». Следующие версии ставятся как обычно.")
    return [pscustomobject]@{ Ok = $true; Failed = @(); Log = ($log -join "`r`n"); Version = $info.From; Skipped = $info.To }
}

# --- folder permissions ----------------------------------------------------------
# The bypass runs as a service under SYSTEM, the background update as SYSTEM, the tray autostart
# as administrator - all from this folder. Whoever can write here (or rename the folder) without
# admin rights can make Windows run their code with those rights. So: only admins may write here,
# and the folder must lie where users cannot swap it (C:\zapret - yes, Desktop or Downloads - no).
$ZTrusted      = @('S-1-5-18', 'S-1-5-32-544', 'S-1-5-80-956008885-3418522649-1831038044-1853292631-2271478464')  # SYSTEM, Administrators, TrustedInstaller
$ZRightsWrite  = 0x500D0046   # add files/folders, delete children, delete, change permissions/owner, GENERIC_WRITE/ALL
$ZRightsRename = 0x100C0040   # delete children (rename/replace them), change permissions/owner, GENERIC_ALL

function Test-ZTrustedSid([string]$Sid) {
    return [bool](($ZTrusted -contains $Sid) -or ($Sid -match '^S-1-5-21-\d+-\d+-\d+-500$'))   # built-in Administrator
}

function Get-ZSidName([string]$Sid) {
    try { return (New-Object Security.Principal.SecurityIdentifier $Sid).Translate([Security.Principal.NTAccount]).Value } catch { return $Sid }
}

# Who besides admins can change $Path: an untrusted owner, or allow-entries with rights from $Mask.
function Get-ZAclIssues([string]$Path, [int]$Mask, [switch]$SkipInheritOnly) {
    $acl = Get-Acl -LiteralPath $Path -ErrorAction Stop
    $out = @()
    $owner = [string]$acl.GetOwner([Security.Principal.SecurityIdentifier]).Value
    if (-not (Test-ZTrustedSid $owner)) { $out += 'владелец ' + (Get-ZSidName $owner) }
    foreach ($r in @($acl.GetAccessRules($true, $true, [Security.Principal.SecurityIdentifier]))) {
        if ($r.AccessControlType -ne [Security.AccessControl.AccessControlType]::Allow) { continue }
        $inheritOnly = ($r.PropagationFlags -band [Security.AccessControl.PropagationFlags]::InheritOnly) -ne 0
        if ($SkipInheritOnly -and $inheritOnly) { continue }
        $sid = [string]$r.IdentityReference.Value
        if (Test-ZTrustedSid $sid) { continue }
        # CREATOR OWNER only gives rights to whoever creates a file later: that is a risk only if
        # someone untrusted may create files, and that is reported by their own entry
        if ($sid -eq 'S-1-3-0') { continue }
        if (([int]$r.FileSystemRights -band $Mask) -ne 0) { $out += 'запись для ' + (Get-ZSidName $sid) }
    }
    $out | Select-Object -Unique
}

# Files and folders inside $Root that someone without admin rights can change (empty = protected).
function Get-ZFolderProblems([string]$Root = $ZUpdRoot, [int]$Max = 10) {
    $full = [IO.Path]::GetFullPath($Root).TrimEnd('\')
    $out = New-Object System.Collections.Generic.List[string]
    $items = @($full) + @(Get-ChildItem -LiteralPath $full -Recurse -Force -ErrorAction SilentlyContinue |
        Where-Object { $_.FullName -notmatch '\\\.git(\\|$)' } | ForEach-Object { $_.FullName })
    foreach ($p in $items) {
        $rel = '.'
        if ($p.Length -gt $full.Length) { $rel = $p.Substring($full.Length + 1) }
        try { foreach ($i in @(Get-ZAclIssues $p $ZRightsWrite)) { $out.Add("$rel — $i") } }
        catch { if (Test-Path -LiteralPath $p) { $out.Add("$rel — права не читаются: $($_.Exception.Message)") } }
        if ($out.Count -ge $Max) { break }
    }
    $out.ToArray()
}

# Folders above $Root that someone without admin rights can rename or replace (empty = safe place).
function Get-ZLocationProblems([string]$Root = $ZUpdRoot) {
    $full = [IO.Path]::GetFullPath($Root).TrimEnd('\')
    if ($full.StartsWith('\\')) { return 'сетевая папка — права на неё не проверить' }
    $fmt = ''
    try { $fmt = (New-Object IO.DriveInfo ([IO.Path]::GetPathRoot($full))).DriveFormat } catch { }
    if ($fmt -and @('NTFS', 'ReFS') -notcontains $fmt) { return "диск $fmt без прав доступа (флешка?)" }
    $out = @()
    $dir = Split-Path -Parent $full
    while ($dir) {
        try { foreach ($i in @(Get-ZAclIssues $dir $ZRightsRename -SkipInheritOnly)) { $out += "$dir — $i" } }
        catch { $out += "$dir — права не читаются" }
        $up = Split-Path -Parent $dir
        if (-not $up -or $up -eq $dir) { break }
        $dir = $up
    }
    $out
}

function Assert-ZSafeLocation([string]$Root = $ZUpdRoot) {
    $p = @(Get-ZLocationProblems $Root)
    if ($p.Count) { throw "папку $Root может подменить программа без прав администратора ($($p[0])). Перенесите zapret, например, в C:\zapret" }
}

# $null if the folder may be locked down, else why not (a drive, a profile or system folder, not zapret)
function Test-ZProtectableRoot([string]$Root) {
    $full = [IO.Path]::GetFullPath($Root).TrimEnd('\')
    if ($full -match '^[A-Za-z]:$' -or $full.StartsWith('\\')) { return 'это корень диска или сетевая папка' }
    $users = $null
    try {
        $users = [Environment]::ExpandEnvironmentVariables((Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList' -Name ProfilesDirectory -ErrorAction Stop).ProfilesDirectory)
    } catch { if ($env:PUBLIC) { $users = Split-Path -Parent $env:PUBLIC } }
    if ($users) {
        $users = $users.TrimEnd('\')
        $parent = Split-Path -Parent $full
        if ($full -ieq $users -or $parent -ieq $users -or ($parent -and (Split-Path -Parent $parent) -ieq $users)) {
            return 'это папка профиля пользователя (рабочий стол, загрузки…), а не отдельная папка zapret'
        }
    }
    foreach ($k in @('Windows', 'ProgramFiles', 'ProgramFilesX86', 'CommonApplicationData', 'System', 'SystemX86')) {
        $p = [Environment]::GetFolderPath($k)
        if ($p -and $full -ieq $p.TrimEnd('\')) { return "это системная папка $p" }
    }
    if (-not (Test-Path -LiteralPath (Join-Path $full 'service.bat')) -or -not (Test-Path -LiteralPath (Join-Path $full 'bin\winws2.exe'))) {
        return 'в папке нет service.bat и bin\winws2.exe'
    }
    return $null
}

# Owner Administrators; admins and SYSTEM full control, users read and run; everything inside inherits that.
function Protect-ZFolder([string]$Root = $ZUpdRoot) {
    $ErrorActionPreference = 'Continue'
    $why = Test-ZProtectableRoot $Root
    if ($why) { throw "права на папку не меняю: $why" }
    $full = [IO.Path]::GetFullPath($Root).TrimEnd('\')
    $icacls = Join-Path $env:SystemRoot 'System32\icacls.exe'
    $out = @()
    $out += & $icacls $full '/setowner' '*S-1-5-32-544' '/T' '/C' '/Q' 2>&1
    $out += & $icacls $full '/inheritance:r' '/grant:r' '*S-1-5-32-544:(OI)(CI)F' '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-545:(OI)(CI)RX' '/C' '/Q' 2>&1
    if ($LASTEXITCODE -ne 0) { throw ('icacls: ' + (($out | ForEach-Object { "$_" }) -join ' ').Trim()) }
    # entries of other accounts set on the folder itself
    $acl = Get-Acl -LiteralPath $full
    foreach ($r in @($acl.GetAccessRules($true, $false, [Security.Principal.SecurityIdentifier]))) {
        $sid = [string]$r.IdentityReference.Value
        if ((Test-ZTrustedSid $sid) -or $sid -eq 'S-1-5-32-545') { continue }
        $out += & $icacls $full '/remove:g' "*$sid" '/C' '/Q' 2>&1
    }
    $out += & $icacls (Join-Path $full '*') '/reset' '/T' '/C' '/Q' 2>&1
    return (($out | ForEach-Object { "$_" }) -join "`r`n")
}

# --- scheduled task --------------------------------------------------------------
function Register-ZUpdateTask([string]$root = $ZUpdRoot) {
    Assert-ZSafeLocation $root   # SYSTEM runs this folder's script: it must not be swappable
    $script = Join-Path $root 'utils\updater.ps1'
    $action = New-ScheduledTaskAction -Execute 'powershell.exe' `
        -Argument ('-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "' + $script + '"') -WorkingDirectory $root
    $daily = New-ScheduledTaskTrigger -Daily -At '12:00'
    $boot = New-ScheduledTaskTrigger -AtStartup
    $boot.Delay = 'PT10M'
    $settings = New-ScheduledTaskSettingsSet -StartWhenAvailable -RunOnlyIfNetworkAvailable -AllowStartIfOnBatteries `
        -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Minutes 30) -MultipleInstances IgnoreNew
    $principal = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
    $null = Register-ScheduledTask -TaskName $ZUpdTask -Action $action -Trigger @($daily, $boot) -Settings $settings `
        -Principal $principal -Description 'ZarpetP3R: daily check for a new release and automatic update' -Force
}

function Unregister-ZUpdateTask {
    if (Get-ScheduledTask -TaskName $ZUpdTask -ErrorAction SilentlyContinue) {
        Unregister-ScheduledTask -TaskName $ZUpdTask -Confirm:$false
        return $true
    }
    return $false
}

# path of the script the task runs, or $null
# Arguments of a task's first action, $null = no such task. Over COM: Get-ScheduledTask is slow and
# leaves tens of megabytes of its module in the process.
function Get-ZTaskArguments([string]$Name) {
    try {
        $svc = New-Object -ComObject Schedule.Service
        $svc.Connect()
        return [string]$svc.GetFolder('\').GetTask($Name).Definition.Actions.Item(1).Arguments
    } catch { return $null }
}

function Get-ZUpdateTaskScript {
    $a = Get-ZTaskArguments $ZUpdTask
    if ($null -eq $a) { return $null }
    if ($a -match '-File "([^"]+)"') { return $Matches[1] }
    return ''
}

if ($LibraryOnly) { return }

# ===================================================================================
# background run
# ===================================================================================
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$logDir = Join-Path $ZUpdRoot 'utils\logs'
if (-not (Test-Path -LiteralPath $logDir)) { New-Item -ItemType Directory -Path $logDir -Force | Out-Null }
$logFile = Join-Path $logDir 'updater.log'
if ((Test-Path -LiteralPath $logFile) -and (Get-Item -LiteralPath $logFile).Length -gt 512KB) {
    Move-Item -LiteralPath $logFile -Destination (Join-Path $logDir 'updater.prev.log') -Force
}
function Write-ULog([string]$t) {
    $line = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss') + '  ' + $t
    [IO.File]::AppendAllText($logFile, $line + "`r`n", [Text.Encoding]::UTF8)
}

try {
    $mode = Get-ZUpdateMode
    if ($mode -ne 'auto' -and -not $Force) { Write-ULog "Режим обновлений: $mode — фоновое обновление выключено"; exit 0 }

    # SYSTEM must not run scripts from a folder that can be swapped without admin rights
    $loc = @(Get-ZLocationProblems)
    if ($loc.Count) {
        Write-ULog ("Папку может подменить программа без прав администратора: $($loc[0]). Фоновая задача удалена — перенесите zapret, например, в C:\zapret")
        try { $null = Unregister-ZUpdateTask } catch { }
        exit 0
    }
    if (-not (Test-Path -LiteralPath (Join-Path $ZUpdRoot '.git'))) {
        $fp = @(Get-ZFolderProblems)
        if ($fp.Count) {
            try { $null = Protect-ZFolder; Write-ULog "Запись в папку без прав администратора закрыта (было: $($fp[0]))" }
            catch { Write-ULog ('Права на папку: ' + $_.Exception.Message) }
        }
    }

    $m = $null
    if ([Threading.Mutex]::TryOpenExisting($ZUpdMutex, [ref]$m)) {
        $m.Dispose()
        Write-ULog 'Интерфейс открыт — обновлением займётся он'
        exit 0
    }

    $local = Get-ZLocalVersion
    $rel = Get-ZLatestRelease
    if ($rel.Error) { Write-ULog ('Проверка: ' + $rel.Error); exit 0 }
    if ((Compare-AppVersion $rel.Version $local) -le 0) { Write-ULog "Последняя версия уже стоит ($local)"; exit 0 }
    if (-not $rel.ZipUrl) { Write-ULog "Релиз $($rel.Version) без .zip — пропуск"; exit 0 }
    if (-not $rel.Digest) { Write-ULog "Релиз $($rel.Version) без контрольной суммы SHA-256 — пропуск"; exit 0 }
    if (Test-ZVersionSkipped $rel.Version) { Write-ULog "Версия $($rel.Version) пропущена: к ней откатывались назад"; exit 0 }

    $svcName = Get-ZServiceStrategy
    $svc = Get-Service -Name zapret -ErrorAction SilentlyContinue
    $manual = (@(Get-Process -Name winws2 -ErrorAction SilentlyContinue).Count -gt 0) -and -not ($svc -and $svc.Status -eq 'Running')
    if ($manual) { Write-ULog "Есть $($rel.Version), но обход запущен вручную, не службой — отложено до следующей проверки"; exit 0 }

    Write-ULog "Обновление $local → $($rel.Version)"
    $res = $null
    try { $res = Invoke-ZarpetUpdateFiles $ZUpdRoot $rel.ZipUrl $rel.Digest }
    catch { Write-ULog ('Ошибка обновления: ' + $_.Exception.Message) }
    if ($res) {
        Write-ULog ($res.Log.Trim() -replace "`r?`n", ' | ')
        if (-not $res.Ok) { Write-ULog ('Не удалось заменить: ' + ($res.Failed -join ', ')) }
    }

    # bring the bypass back
    if ($svcName -and -not (Get-Service -Name zapret -ErrorAction SilentlyContinue)) {
        $pick = $svcName
        if (-not (Test-Path -LiteralPath (Join-Path $ZUpdRoot ($pick + '.bat')))) {
            Write-ULog "Стратегии «$pick» больше нет — ставлю general"
            $pick = 'general'
        }
        $r = Install-ZServiceStrategy $pick
        $svc = Get-Service -Name zapret -ErrorAction SilentlyContinue
        if ($svc) { Write-ULog "Служба zapret переустановлена: $pick ($($svc.Status))" }
        else { Write-ULog ("Служба не установилась: " + ($r.Out.Trim() -replace "`r?`n", ' | ')) }
        # the GUI paused the bypass because a VPN is on: keep it paused
        $vpnPause = Join-Path $ZUpdRoot 'utils\vpn_paused.txt'
        if ($svc -and (Test-Path -LiteralPath $vpnPause) -and ([IO.File]::ReadAllText($vpnPause)).Trim() -eq 'service') {
            $null = Invoke-ZCmd 'net stop zapret' $ZUpdRoot
            $null = Invoke-ZCmd 'taskkill /IM winws2.exe /F' $ZUpdRoot
            Write-ULog 'Включён VPN — служба оставлена на паузе'
        }
    }
    if ($res -and $res.Ok) { Write-ULog "Готово: $(Get-ZLocalVersion)" }
} catch {
    try { Write-ULog ('Сбой: ' + $_.Exception.Message) } catch { }
    exit 1
}
