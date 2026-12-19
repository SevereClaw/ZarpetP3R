# ZarpetP3R checks. Run before every release (GitHub Actions, Windows PowerShell 5.1):
#   powershell -NoProfile -ExecutionPolicy Bypass -STA -File tests\run-tests.ps1
# Works under pwsh on Linux too; Windows-only checks are skipped there.
param(
    [switch]$SkipDryRun
)

$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent $PSScriptRoot
$OnWindows = ($env:OS -eq 'Windows_NT')
$script:Fail = 0
$script:Pass = 0
$script:Skip = 0
$Gh = [bool]$env:GITHUB_ACTIONS

function Ok([string]$name) { $script:Pass++; Write-Host "  ok    $name" }
function Bad([string]$name, [string]$why) {
    $script:Fail++
    Write-Host "  FAIL  $name — $why" -ForegroundColor Red
    if ($Gh) { Write-Host "::error title=${name}::$($why -replace "`r?`n", ' | ')" }
}
function Skip([string]$name, [string]$why) { $script:Skip++; Write-Host "  skip  $name — $why" -ForegroundColor DarkGray }
function Section([string]$t) { Write-Host ''; Write-Host "== $t" -ForegroundColor Cyan }
function Check([string]$name, [scriptblock]$test) {
    try {
        $r = & $test
        if ($r -is [string] -and $r) { Bad $name $r } else { Ok $name }
    } catch { Bad $name $_.Exception.Message }
}

# ------------------------------------------------------------------------ files
Section 'Файлы сборки'
foreach ($f in @('service.bat', 'service-gui.bat', 'bin\winws2.exe', 'utils\zapret-gui.ps1', 'utils\autotune.ps1',
                 'utils\updater.ps1', 'utils\zarpet.ico', 'lua\blobs.lua', 'lua\zapret-lib.lua', 'lua\zapret-antidpi.lua',
                 'lists\list-general.txt', 'lists\list-google.txt', 'lists\list-exclude.txt', 'lists\ipset-exclude.txt',
                 'lists\ipset-all.txt')) {
    Check "есть $f" { if (-not (Test-Path -LiteralPath (Join-Path $Root $f))) { 'файла нет' } }
}
Check 'есть WinDivert' {
    if (-not @(Get-ChildItem -LiteralPath (Join-Path $Root 'bin') -Filter 'WinDivert*' -File).Count) { 'в bin нет WinDivert*' }
}

# ------------------------------------------------------------------------ scripts
Section 'Синтаксис PowerShell'
$scripts = @(Get-ChildItem -LiteralPath $Root -Recurse -Filter '*.ps1' -File | Where-Object { $_.FullName -notmatch '[\\/](dist|\.git)[\\/]' })
foreach ($f in $scripts) {
    Check ("parse " + $f.FullName.Substring($Root.Length + 1)) {
        $errs = $null
        $null = [Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$null, [ref]$errs)
        if ($errs -and $errs.Count) { ($errs | Select-Object -First 3 | ForEach-Object { "строка $($_.Extent.StartLineNumber): $($_.Message)" }) -join '; ' }
    }
}
foreach ($f in @('utils\zapret-gui.ps1', 'utils\autotune.ps1', 'utils\updater.ps1')) {
    Check "BOM у $f (кириллица в PowerShell 5.1)" {
        $b = [IO.File]::ReadAllBytes((Join-Path $Root $f))
        if (-not ($b.Length -ge 3 -and $b[0] -eq 0xEF -and $b[1] -eq 0xBB -and $b[2] -eq 0xBF)) { 'нет UTF-8 BOM' }
    }
}

# ------------------------------------------------------------------------ XAML
Section 'Разметка окна'
$guiText = [IO.File]::ReadAllText((Join-Path $Root 'utils\zapret-gui.ps1'))
$xm = [regex]::Match($guiText, "(?s)\`$xaml = @'\r?\n(.*?)\r?\n'@")
Check 'XAML найден' { if (-not $xm.Success) { 'не найден $xaml' } }
$xaml = $xm.Groups[1].Value
Check 'XAML — корректный XML' { [xml]$null = $xaml }
$names = @([regex]::Matches($xaml, 'x:Name="([^"]+)"') | ForEach-Object { $_.Groups[1].Value })
$uiUsed = @([regex]::Matches($guiText, '\$ui\.([A-Za-z0-9]+)') | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique)
Check 'x:Name без повторов (элементы окна)' {
    # names inside control templates repeat by design; window elements used by code must be unique
    $d = @($names | Where-Object { $_ -in $uiUsed } | Group-Object | Where-Object { $_.Count -gt 1 } | ForEach-Object { $_.Name })
    if ($d.Count) { 'повторы: ' + ($d -join ', ') }
}
Check 'все $ui.X есть в разметке' {
    $miss = @($uiUsed | Where-Object { $_ -notin $names -and $_ -notin @('ContainsKey', 'Keys') })
    if ($miss.Count) { 'нет в XAML: ' + ($miss -join ', ') }
}
if ($OnWindows) {
    Check 'WPF собирает окно (XamlReader)' {
        Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Xaml
        $w = [Windows.Markup.XamlReader]::Parse($xaml)
        foreach ($n in @($names | Where-Object { $_ -in $uiUsed })) { if (-not $w.FindName($n)) { throw "FindName не нашёл $n" } }
        $w.Close()
    }
} else { Skip 'WPF собирает окно' 'не Windows' }

# ------------------------------------------------------------------------ service.bat
Section 'service.bat'
$svc = [IO.File]::ReadAllText((Join-Path $Root 'service.bat'))
Check 'LOCAL_VERSION вида X.Y.Z-p5r.N' {
    if ($svc -notmatch 'set "LOCAL_VERSION=(\d+\.\d+\.\d+[a-z]*-p5r\.\d+)"') { 'нет или неверный формат LOCAL_VERSION' }
}
foreach ($label in @(':gui_install', ':install_strategy_file', ':load_user_lists', ':auto_tune', ':open_gui', ':menu')) {
    Check "метка $label" { if ($svc -notmatch "(?m)^$([regex]::Escape($label))\s*$") { 'метки нет' } }
}
Check 'CRLF в service.bat' { if ($svc -match "[^\r]\n") { 'есть строки с LF без CR — cmd.exe может сломаться' } }
Check 'проверка обновлений смотрит на ZarpetP3R' { if ($svc -notmatch 'SevereClaw/ZarpetP3R') { 'нет ссылки на репозиторий' } }

# ------------------------------------------------------------------------ strategies
Section 'Стратегии'
. (Join-Path $Root 'utils\autotune.ps1')
$ZRoot = $Root
$bats = @(Get-ChildItem -LiteralPath $Root -Filter 'general*.bat' -File | Where-Object { $_.Name -notlike 'general (CUSTOM*' })
Check 'стратегии найдены' { if ($bats.Count -lt 5) { "всего $($bats.Count)" } }
$luaDir = Join-Path $Root 'lua'
foreach ($b in $bats) {
    Check "разбор $($b.Name)" {
        $orig = [IO.File]::ReadAllText($b.FullName)
        if ($orig -match "[^\r]\n") { return 'LF без CR' }
        $s = Read-Strategy $b.FullName
        if ((Get-StrategyText $s) -ne $orig) { return 'после разбора текст не совпал' }
        if (@($s.Profiles).Count -lt 1) { return 'нет профилей --name' }
        foreach ($p in $s.Profiles) {
            $acts = @(Get-ProfileActions $s $p.Name)
            foreach ($l in $acts) { if (-not (Test-ActionLine $l)) { return "в профиле $($p.Name) строка не проходит проверку: $l" } }
            Set-ProfileActions $s $p.Name $acts
        }
        if ((Get-StrategyText $s) -ne $orig) { return 'после пересборки профилей текст изменился' }
        $null = New-TuneVariants $b.FullName
        foreach ($m in [regex]::Matches($orig, '@"%LUA%([^"]+)"')) {
            if (-not (Test-Path -LiteralPath (Join-Path $luaDir $m.Groups[1].Value))) { return "нет lua\$($m.Groups[1].Value)" }
        }
        foreach ($m in [regex]::Matches($orig, '"%LISTS%([^"]+)"')) {
            $n = $m.Groups[1].Value
            if ($n -notlike '*-user.txt' -and -not (Test-Path -LiteralPath (Join-Path $Root "lists\$n"))) { return "нет lists\$n" }
        }
    }
}
Check 'lua из service.bat (YouTube WS) на месте' {
    $miss = @([regex]::Matches($svc, 'lua\\([A-Za-z0-9_.-]+\.lua)') | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique |
        Where-Object { -not (Test-Path -LiteralPath (Join-Path $luaDir $_)) })
    if ($miss.Count) { 'нет: ' + ($miss -join ', ') }
}
Check 'блобы из blobs.lua лежат в bin' {
    $lua = [IO.File]::ReadAllText((Join-Path $luaDir 'blobs.lua'))
    $miss = @([regex]::Matches($lua, '=\s*"([A-Za-z0-9_.-]+\.bin)"') | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique |
        Where-Object { $_ -notlike 'ACTIVE_*' -and -not (Test-Path -LiteralPath (Join-Path $Root "bin\$_")) })
    if ($miss.Count) { 'нет: ' + ($miss -join ', ') }
}
Check 'защита от инъекций в строках desync' {
    if (Test-ActionLine '--lua-desync=fake:blob=x & calc') { 'строка с & прошла проверку' }
}

# ------------------------------------------------------------------------ updater
Section 'Обновления'
. (Join-Path $Root 'utils\updater.ps1') -LibraryOnly
foreach ($c in @(
        @('2.0.0-p5r.4', '2.0.0-p5r.3', 1), @('2.0.0-p5r.3', '2.0.0-p5r.4', -1), @('2.0.0-p5r.4', '2.0.0-p5r.4', 0),
        @('2.0.1-p5r.1', '2.0.0-p5r.9', 1), @('2.0.0b-p5r.1', '2.0.0-p5r.7', 1), @('v2.0.0-p5r.10', '2.0.0-p5r.9', 1),
        @('2.1.0-p5r.1', '2.0.10-p5r.1', 1), @('2.0.0-p5r.1', '2.0.0', 1))) {
    Check "Compare-AppVersion $($c[0]) vs $($c[1])" {
        $r = Compare-AppVersion $c[0] $c[1]
        if ($r -ne $c[2]) { "получили $r, ждали $($c[2])" }
    }
}
Check 'Get-ZLocalVersion читает service.bat' { if ((Get-ZLocalVersion $Root) -notmatch '-p5r\.\d+$') { 'не прочиталась' } }
Check 'режимы обновления' {
    $f = Join-Path ([IO.Path]::GetTempPath()) ('zarpet-mode-' + [guid]::NewGuid().ToString('N'))
    $seq = @(Get-ZUpdateMode $f)
    foreach ($m in 'ask', 'auto', 'off') { Set-ZUpdateMode $m $f; $seq += Get-ZUpdateMode $f }
    if (($seq -join ',') -ne 'off,ask,auto,off') { 'последовательность ' + ($seq -join ',') }
}

# ------------------------------------------------------------------------ presets & sounds
Section 'Пресеты и звуки'
foreach ($f in @(Get-ChildItem -LiteralPath (Join-Path $Root 'lists\presets') -Filter '*.txt' -File)) {
    Check "пресет $($f.Name)" {
        $lines = [IO.File]::ReadAllLines($f.FullName, [Text.Encoding]::UTF8)
        if (-not ($lines -match '^#\s*name:')) { return 'нет # name:' }
        if (-not ($lines -match '^#\s*test:\s*\w+\s*=\s*https://')) { return 'нет # test:' }
        $bad = @($lines | Where-Object { $_.Trim() -and -not $_.StartsWith('#') -and $_.Trim() -notmatch '^\^?[a-z0-9]([a-z0-9-]*[a-z0-9])?(\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)+$' })
        if ($bad.Count) { 'не домены: ' + ($bad -join ', ') }
    }
}
$sfx = @(Get-ChildItem -LiteralPath (Join-Path $Root 'utils\sfx') -Filter '*.wav' -File -ErrorAction SilentlyContinue)
foreach ($n in @('click', 'nav', 'open', 'ok', 'fail', 'alert', 'tick', 'rank')) {
    Check "звук $n.wav" {
        $f = $sfx | Where-Object { $_.BaseName -eq $n }
        if (-not $f) { return 'нет файла' }
        $b = [IO.File]::ReadAllBytes($f.FullName)
        if ([Text.Encoding]::ASCII.GetString($b, 0, 4) -ne 'RIFF' -or [Text.Encoding]::ASCII.GetString($b, 8, 4) -ne 'WAVE') { return 'не WAV' }
        if ($OnWindows) { $p = New-Object System.Media.SoundPlayer (New-Object IO.MemoryStream (,$b)); $p.Load() }
    }
}

# ------------------------------------------------------------------------ winws2 --dry-run
Section 'winws2 --dry-run'
if (-not $OnWindows) { Skip 'dry-run' 'не Windows' }
elseif ($SkipDryRun) { Skip 'dry-run' 'отключено ключом' }
else {
    $env:NO_UPDATE_CHECK = '1'
    $pushd = Get-Location
    Set-Location $Root
    try {
        foreach ($b in $bats) {
            Check "dry-run $($b.Name)" {
                $copy = New-StrategyRunCopy ([IO.File]::ReadAllText($b.FullName)) 'check' 'ci'
                # 0xC0000142 / 0xC0000005 at process start are runner hiccups, not the strategy: retry
                for ($try = 1; $try -le 3; $try++) {
                    $out = & cmd.exe /d /c ('"' + $copy + '" < NUL 2>&1')
                    $code = $LASTEXITCODE
                    if ($code -ne -1073741502 -and $code -ne -1073741819) { break }
                    Write-Host "        (код $code при запуске — повтор $try)"
                    Start-Sleep -Seconds 2
                }
                Remove-Item -LiteralPath $copy -Force -ErrorAction SilentlyContinue
                if ($code -ne 0) {
                    $tail = @($out | Where-Object { $_ -and $_.Trim() } | Select-Object -Last 6) -join ' | '
                    "код ${code}: $tail"
                }
            }
        }
    } finally { Set-Location $pushd; Remove-StrategyRunCopies }
}

# ------------------------------------------------------------------------ done
Write-Host ''
Write-Host ("Итого: {0} ok, {1} провалено, {2} пропущено" -f $script:Pass, $script:Fail, $script:Skip)
if ($script:Fail -gt 0) { exit 1 }
exit 0
