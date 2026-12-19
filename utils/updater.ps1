# ZarpetP3R updater: shared update code for the GUI and the background task.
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
$ZUpdModeFile = Join-Path $ZUpdRoot 'utils\check_updates.enabled'
$ZUpdTask     = 'ZarpetP3R AutoUpdate'
$ZUpdMutex    = 'Global\ZarpetP3R-GUI'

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

function Get-ZLatestRelease {
    try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch { }
    $res = [ordered]@{ Tag = $null; Version = $null; ZipUrl = $null; ZipName = $null; Digest = $null; Notes = ''; Error = $null }
    try {
        $r = Invoke-RestMethod -Uri $ZUpdApi -UseBasicParsing -TimeoutSec 15 -Headers @{ Accept = 'application/vnd.github+json' }
        $res.Tag = [string]$r.tag_name
        $res.Version = $res.Tag.TrimStart('v', 'V')
        $res.Notes = [string]$r.body
        $asset = @($r.assets | Where-Object { $_.name -like '*.zip' }) | Select-Object -First 1
        if ($asset) {
            $res.ZipUrl = [string]$asset.browser_download_url
            $res.ZipName = [string]$asset.name
            if ($asset.PSObject.Properties['digest'] -and $asset.digest) { $res.Digest = [string]$asset.digest }
        }
    } catch {
        $code = $null
        try { $code = [int]$_.Exception.Response.StatusCode } catch { }
        if ($code -eq 404) { $res.Error = 'В репозитории ещё нет релизов' } else { $res.Error = $_.Exception.Message }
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

# --- the update itself ---------------------------------------------------------
# Downloads the release zip, checks SHA-256, stops the bypass and replaces files.
# Keeps user lists, ipset, active fakes, the update mode and CUSTOM strategies.
function Invoke-ZarpetUpdateFiles([string]$Root, [string]$ZipUrl, [string]$Digest) {
    $log = New-Object System.Text.StringBuilder
    $tmp = Join-Path $env:TEMP ('zarpet-update-' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $tmp -Force | Out-Null
    try {
        try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch { }
        $zip = Join-Path $tmp 'update.zip'
        Invoke-WebRequest -Uri $ZipUrl -OutFile $zip -UseBasicParsing -TimeoutSec 180
        if (-not (Test-Path -LiteralPath $zip) -or (Get-Item -LiteralPath $zip).Length -lt 100000) { throw 'Архив обновления не скачался' }
        if ($Digest -and $Digest -match '^sha256:([0-9a-fA-F]{64})$') {
            $want = $Matches[1].ToUpper()
            $got = (Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash
            if ($got -ne $want) { throw "Контрольная сумма архива не совпала ($got)" }
            [void]$log.AppendLine('SHA-256 архива совпадает с GitHub')
        }

        Add-Type -AssemblyName System.IO.Compression.FileSystem
        $ex = Join-Path $tmp 'x'
        [IO.Compression.ZipFile]::ExtractToDirectory($zip, $ex)
        $svcBat = Get-ChildItem -LiteralPath $ex -Recurse -Filter 'service.bat' -File | Select-Object -First 1
        if (-not $svcBat) { throw 'В архиве нет service.bat' }
        $src = $svcBat.DirectoryName
        foreach ($must in @('bin\winws2.exe', 'utils\zapret-gui.ps1')) {
            if (-not (Test-Path -LiteralPath (Join-Path $src $must))) { throw "В архиве нет $must" }
        }

        # stop the bypass: files in bin are locked while winws2/WinDivert run
        foreach ($c in @('net stop zapret', 'sc delete zapret', 'taskkill /IM winws.exe /IM winws2.exe /F',
                         'net stop WinDivert', 'sc delete WinDivert', 'net stop WinDivert14', 'sc delete WinDivert14')) {
            $null = Invoke-ZCmd $c $Root
        }
        [void]$log.AppendLine('Обход остановлен, службы удалены на время обновления')
        Start-Sleep -Milliseconds 1200

        # user state that must survive an update
        $preserve = @('lists\ipset-all.txt', 'lists\ipset-all.txt.backup', 'bin\ACTIVE_DISCORD_UDP.bin', 'bin\ACTIVE_GAME_UDP.bin',
                      'lists\list-general-user.txt', 'lists\list-exclude-user.txt', 'lists\ipset-exclude-user.txt')
        $copied = 0; $failed = @()
        foreach ($f in @(Get-ChildItem -LiteralPath $src -Recurse -File)) {
            $rel = $f.FullName.Substring($src.Length).TrimStart('\')
            $dst = Join-Path $Root $rel
            if (($preserve -contains $rel) -and (Test-Path -LiteralPath $dst)) { continue }
            if ($rel -eq 'utils\check_updates.enabled') { continue }  # the user's update mode
            if ((Test-Path -LiteralPath $dst) -and (Get-Item -LiteralPath $dst).Length -eq $f.Length -and
                (Get-FileHash -LiteralPath $dst -Algorithm SHA256).Hash -eq (Get-FileHash -LiteralPath $f.FullName -Algorithm SHA256).Hash) {
                continue  # unchanged: no need to touch it (it may be open by a running program)
            }
            $dir = Split-Path -Parent $dst
            if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
            $ok = $false
            for ($i = 0; $i -lt 6 -and -not $ok; $i++) {
                try { Copy-Item -LiteralPath $f.FullName -Destination $dst -Force -ErrorAction Stop; $ok = $true }
                catch { Start-Sleep -Milliseconds 700 }
            }
            if ($ok) { $copied++ } else { $failed += $rel }
        }
        [void]$log.AppendLine("Обновлено файлов: $copied")

        # strategies removed upstream (own CUSTOM strategies stay)
        $newBats = @(Get-ChildItem -LiteralPath $src -Filter '*.bat' -File | ForEach-Object { $_.Name })
        foreach ($b in @(Get-ChildItem -LiteralPath $Root -Filter '*.bat' -File)) {
            if ($b.Name -notlike 'service*' -and $b.Name -notlike 'general (CUSTOM*' -and $newBats -notcontains $b.Name) {
                Remove-Item -LiteralPath $b.FullName -Force -ErrorAction SilentlyContinue
                [void]$log.AppendLine("Удалена устаревшая стратегия: $($b.Name)")
            }
        }
        [pscustomobject]@{ Ok = ($failed.Count -eq 0); Failed = $failed; Log = $log.ToString() }
    } finally {
        Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
    }
}

# --- scheduled task --------------------------------------------------------------
function Register-ZUpdateTask([string]$root = $ZUpdRoot) {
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
function Get-ZUpdateTaskScript {
    $t = Get-ScheduledTask -TaskName $ZUpdTask -ErrorAction SilentlyContinue
    if (-not $t) { return $null }
    $a = @($t.Actions)[0]
    if ($a -and $a.Arguments -match '-File "([^"]+)"') { return $Matches[1] }
    return ''
}

if ($LibraryOnly) { return }

# ===================================================================================
# background run
# ===================================================================================
$ErrorActionPreference = 'Stop'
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
