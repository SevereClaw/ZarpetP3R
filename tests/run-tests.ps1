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
                 'utils\updater.ps1', 'utils\doh.ps1', 'utils\netinfo.ps1', 'utils\zarpet.ico', 'utils\zarpet-off.ico', 'lua\blobs.lua', 'lua\zapret-lib.lua', 'lua\zapret-antidpi.lua',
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
foreach ($f in @('utils\zapret-gui.ps1', 'utils\autotune.ps1', 'utils\updater.ps1', 'utils\doh.ps1', 'utils\netinfo.ps1')) {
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
Check 'профиль Auto TLS: есть везде, ниже остальных TCP-профилей, действия как у Domain TLS' {
    $bad = @()
    foreach ($b in $bats) {
        $s = Read-Strategy $b.FullName; $orig = Get-StrategyText $s
        $n = @($s.Profiles | ForEach-Object { $_.Name })
        $i = [array]::IndexOf($n, 'Auto TLS')
        if ($i -lt 0) { $bad += "$($b.Name): нет профиля"; continue }
        if ($n[$i + 1] -ne 'GameFilter TCP' -or $i -lt [array]::IndexOf($n, 'IP TLS') -or $i -lt [array]::IndexOf($n, 'Domain TLS')) { $bad += "$($b.Name): не на месте" }
        if ((@(Get-ProfileActions $s 'Auto TLS') -join '|') -ne (@(Get-ProfileActions $s 'Domain TLS') -join '|')) { $bad += "$($b.Name): действия разошлись с Domain TLS" }
        if (-not (Remove-AutoProfile $s) -or (Get-StrategyText $s) -match 'AutoList') { $bad += "$($b.Name): не убирается" }
        if (-not (Add-AutoProfile $s) -or (Get-StrategyText $s) -ne $orig) { $bad += "$($b.Name): после удаления и вставки текст другой" }
    }
    if ($bad.Count) { ($bad -join '; ') + '. Исправить: pwsh .github/scripts/auto-profile.ps1' }
}
Check 'во время подбора автосписок не пополняется' {
    $copy = New-StrategyRunCopy ([IO.File]::ReadAllText($bats[0].FullName)) 'probe'
    try { if ([IO.File]::ReadAllText($copy) -match 'AutoList') { 'в пробном запуске остался автосписок' } } finally { Remove-Item -LiteralPath $copy -Force }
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

# ------------------------------------------------------------------------ auto-tune checks
Section 'Автоподбор: оценка проверок'
function TC([string]$Name, [string]$Tls, [bool]$Ok, [int]$Ms = 100, [string]$Kind = 'tls', [int]$Kbps = 0, [string]$Why = '', [bool]$Unsup = $false) {
    [pscustomobject]@{ Name = $Name; Tls = $Tls; Kind = $Kind; Ok = $Ok; Ms = $Ms; Kbps = $Kbps; Why = $Why; Unsup = $Unsup }
}
function TRun([bool]$Started, $Checks) { [pscustomobject]@{ Started = $Started; Checks = @($Checks) } }
Check 'проверка ловит «заморозку» после 16–20 КБ' {
    $v = Get-ProbeVerdict 28 200 14336 0.2 5
    if ($v.Ok -or $v.Why -notmatch 'застряло на 14 КБ') { return "заморозка не замечена: $($v.Why)" }
    if (-not (Get-ProbeVerdict 0 206 65536 0.2 0.4).Ok) { return 'полные 64 КБ не засчитаны' }
    if (-not (Get-ProbeVerdict 0 200 3000 0.2 0.3).Ok) { return 'маленькая страница целиком не засчитана' }
    if (-not (Get-ProbeVerdict 28 200 500000 0.2 5).Ok) { return 'большая страница, которая ещё грузилась, не засчитана' }
    if ((Get-ProbeVerdict 56 200 9000).Ok) { return 'обрыв на 9 КБ засчитан' }
    if ((Get-ProbeVerdict 28 0 0).Ok) { return 'тайм-аут без ответа засчитан' }
}
Check 'скорость считается по загрузке без рукопожатия' {
    $v = Get-ProbeVerdict 0 200 1048576 0.2 0.7
    if ($v.Kbps -ne 2048) { return "1 МБ за 0,5 с — $($v.Kbps) КБ/с" }
    if ((Get-ProbeVerdict 0 200 60000 0.2 0.3).Kbps -ne 0) { return 'по маленькой странице скорость не определить' }
}
Check 'TLS 1.3, которого нет в этой Windows, не считается провалом' {
    $v = Get-ProbeVerdict 35 0 0 0 0 'curl: (35) schannel: AcquireCredentialsHandle failed: SEC_E_UNSUPPORTED_FUNCTION (0x80090302) - The function requested is not supported'
    if (-not $v.Unsup) { return 'не распознано' }
    if ((Get-ProbeVerdict 35 0 0 0 0 'curl: (35) schannel: failed to receive handshake, SSL/TLS connection failed').Unsup) { return 'сброс рукопожатия принят за «не поддерживается»' }
    $m = Measure-Runs 'x' @(TRun $true @((TC 'A' '1.2' $true), (TC 'A' '1.3' $false 0 'tls' 0 'не поддерживается' $true)))
    if ($m.Ok -ne 1 -or $m.Total -ne 1) { return "итог $($m.Ok)/$($m.Total), ждали 1/1" }
}
Check 'медленный YouTube — проваленная проверка' {
    $m = Measure-Runs 'x' @(TRun $true @((TC 'YouTubeWeb' '1.2' $true), (TC 'YouTubeWeb' '' $true 150 'speed' 60)))
    if ($m.Ok -ne 1 -or $m.Total -ne 2 -or $m.Kbps -ne 60) { return "итог $($m.Ok)/$($m.Total), $($m.Kbps) КБ/с" }
    if (-not ($m.Failed -match 'скорость.*медленно')) { return 'нет причины: ' + ($m.Failed -join ', ') }
    $m = Measure-Runs 'x' @(TRun $true @((TC 'YouTubeWeb' '1.2' $true), (TC 'YouTubeWeb' '' $true 150 'speed' 0)))
    if ($m.Ok -ne 2) { return 'скорость не определена (маленькая страница) — это не провал' }
}
Check 'перепроверка: засчитывается большинство, пинг и скорость — медианы' {
    $runs = @(
        (TRun $true @((TC 'A' '1.2' $true 100), (TC 'A' '1.3' $false 0 'tls' 0 'застряло на 14 КБ'), (TC 'Y' '' $true 200 'speed' 3000))),
        (TRun $true @((TC 'A' '1.2' $true 300), (TC 'A' '1.3' $true 90), (TC 'Y' '' $true 200 'speed' 2000))),
        (TRun $true @((TC 'A' '1.2' $false 0 'tls' 0 'нет ответа'), (TC 'A' '1.3' $false 0), (TC 'Y' '' $true 200 'speed' 2500))))
    $m = Measure-Runs 'x' $runs
    if ($m.Ok -ne 2 -or $m.Total -ne 3) { return "итог $($m.Ok)/$($m.Total), ждали 2/3" }
    if (@($m.Unstable) -notcontains 'A/TLS1.2') { return 'A/TLS1.2 прошла 2 из 3 — должна быть «нестабильно»' }
    if (-not ($m.Failed -match '^A/TLS1\.3 \(застряло')) { return 'A/TLS1.3 (1 из 3): ' + ($m.Failed -join ', ') }
    if ($m.Kbps -ne 2500 -or $m.Runs -ne 3) { return "скорость $($m.Kbps), прогонов $($m.Runs)" }
    $m = Measure-Runs 'x' @((TRun $true @(TC 'A' '1.2' $true)), (TRun $false @()), (TRun $false @()))
    if ($m.Ok -ne 0) { return 'стратегия не запустилась в 2 из 3 прогонов, а проверка засчитана' }
    if ((Measure-Checks 'x' @() $false).Started) { return 'незапущенная стратегия считается запущенной' }
}
Check 'при равном счёте выше та, что стабильнее' {
    $a = [pscustomobject]@{ Label = 'a'; Started = $true; Ok = 5; Ms = 100; Unstable = @('k') }
    $b = [pscustomobject]@{ Label = 'b'; Started = $true; Ok = 5; Ms = 300; Unstable = @() }
    $c = [pscustomobject]@{ Label = 'c'; Started = $true; Ok = 6; Ms = 900; Unstable = @() }
    $order = (@(Sort-TuneResults @($a, $b, $c)) | ForEach-Object { $_.Label }) -join ','
    if ($order -ne 'c,b,a') { return $order }
}
Check 'цели: скорость меряется на YouTube, QUIC-варианты не подбираются' {
    $yt = @(Get-TuneTargets @('youtube') | ForEach-Object { $_ } | Where-Object { $_.Speed })
    if ($yt.Count -ne 1 -or $yt[0].Name -ne 'YouTubeWeb') { return 'цель для скорости: ' + (($yt | ForEach-Object { $_.Name }) -join ', ') }
    $q = @(New-TuneVariants (Join-Path $Root 'general.bat') | ForEach-Object { $_ } | Where-Object { $_.Dim -like 'quic*' })
    if ($q.Count) { return 'есть варианты QUIC — проверки по TCP их не различают' }
}
Check 'подмена DNS: частные адреса, общий адрес, чужой сертификат' {
    $tls = { param($Ip, $HostName) switch ($Ip) { '1.1.1.1' { 'valid' } '2.2.2.2' { 'invalid' } '4.4.4.4' { 'valid' } default { 'fail' } } }
    $ans = @(
        [pscustomobject]@{ Domain = 'discord.com'; Sys = @('195.1.1.1'); Doh = @('162.159.1.1') },
        [pscustomobject]@{ Domain = 'www.youtube.com'; Sys = @('195.1.1.1'); Doh = @('142.250.1.1') },
        [pscustomobject]@{ Domain = 'www.instagram.com'; Sys = @('10.0.0.5'); Doh = @('157.240.1.1') },
        [pscustomobject]@{ Domain = 'cdn.example'; Sys = @('1.1.1.1'); Doh = @('9.9.9.9') },
        [pscustomobject]@{ Domain = 'stub.example'; Sys = @('2.2.2.2'); Doh = @('9.9.9.8') },
        [pscustomobject]@{ Domain = 'dead.example'; Sys = @('3.3.3.3'); Doh = @('4.4.4.4') },
        [pscustomobject]@{ Domain = 'blocked.example'; Sys = @('3.3.3.4'); Doh = @('5.5.5.5') },
        [pscustomobject]@{ Domain = 'same.example'; Sys = @('7.7.7.7', '8.8.8.8'); Doh = @('8.8.8.8') },
        [pscustomobject]@{ Domain = 'nxdomain.example'; Sys = @(); Doh = @('8.8.4.4') },
        [pscustomobject]@{ Domain = 'nodoh.example'; Sys = @('6.6.6.6'); Doh = @() })
    $want = @{ 'discord.com' = $true; 'www.youtube.com' = $true; 'www.instagram.com' = $true; 'cdn.example' = $false; 'stub.example' = $true
               'dead.example' = $true; 'blocked.example' = $false; 'same.example' = $false; 'nxdomain.example' = $true; 'nodoh.example' = $false }
    $bad = @()
    foreach ($v in @(Get-ZDnsVerdicts $ans $tls)) { if ($v.Bad -ne $want[$v.Domain]) { $bad += "$($v.Domain): $($v.State)" } }
    if ($bad.Count) { return $bad -join '; ' }
}
if ($OnWindows) {
    $gh = $null
    try { $gh = @([Net.Dns]::GetHostAddresses('github.com') | Where-Object { $_.AddressFamily -eq 'InterNetwork' })[0].IPAddressToString } catch { }
    $live = $null
    if ($gh) { $live = Test-ZTlsName $gh 'github.com' }
    if ($live -eq 'valid') {
        Check 'сертификат: свой сайт — настоящий, чужое имя — нет' {
            $o = Test-ZTlsName $gh 'example.invalid'
            if ($o -eq 'valid') { return 'сертификат github.com принят для example.invalid' }
        }
        Check 'живая проверка curl: страница и замер скорости' {
            $c = Invoke-TargetChecks @([pscustomobject]@{ Name = 'GitHub'; Url = 'https://github.com'; Group = 'test'; Speed = $true }) 8   # returns the array itself: no @()
            $tls12 = @($c | Where-Object { $_.Kind -eq 'tls' -and $_.Tls -eq '1.2' })
            if (-not $tls12.Count -or -not $tls12[0].Ok) { return 'TLS 1.2: ' + (($tls12 | ForEach-Object { "exit $($_.Exit), code $($_.Code), $($_.Why)" }) -join '; ') }
            if ($tls12[0].Bytes -le 0) { return 'ничего не скачано' }
            if (@($c | Where-Object { $_.Kind -eq 'speed' }).Count -ne 1) { return 'нет отдельного замера скорости' }
            Write-Host ('        ' + (($c | ForEach-Object { "$($_.Kind)$($_.Tls): ok=$($_.Ok) $($_.Bytes) Б $($_.Ms) мс $(Format-Speed $_.Kbps) $($_.Why)" }) -join ' | '))
        }
    } else { Skip 'живые проверки сертификата и curl' "github.com недоступен ($live)" }
} else { Skip 'живые проверки сертификата и curl' 'нужен curl.exe и прямой доступ в сеть (Windows)' }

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
Check 'ссылки на архив только с релизов репозитория' {
    if (-not (Test-ZDownloadUrl 'https://github.com/SevereClaw/ZarpetP3R/releases/download/v2.0.0-p5r.9/ZarpetP3R-2.0.0-p5r.9.zip')) { return 'своя ссылка не прошла' }
    foreach ($u in @('https://github.com/evil/ZarpetP3R/releases/download/v1/x.zip', 'https://example.com/SevereClaw/ZarpetP3R/releases/download/x.zip',
                     'http://github.com/SevereClaw/ZarpetP3R/releases/download/v1/x.zip', 'https://github.com/SevereClaw/ZarpetP3R/releases/download/../../x.zip', '')) {
        if (Test-ZDownloadUrl $u) { return "прошла чужая ссылка: $u" }
    }
}
Check 'пути из манифеста не выходят из папки' {
    foreach ($k in @('..\x', 'a\..\..\x', '\Windows\x', 'C:\x', '')) { if (Test-ZSafeKey $k) { return "прошёл путь: $k" } }
    if (-not (Test-ZSafeKey 'lists\list-general.txt')) { return 'обычный путь не прошёл' }
}

# ------------------------------------------------------------------------ installing an update
Section 'Обновление: установка архива'
$Sep = [IO.Path]::DirectorySeparatorChar
$TBase = Join-Path ([IO.Path]::GetTempPath()) ('zp3r-upd-' + [guid]::NewGuid().ToString('N'))
function TPath([string]$base, [string]$key) { Join-Path $base ($key -replace '\\', $Sep) }
function TWrite([string]$base, [string]$key, [string]$text) {
    $p = TPath $base $key
    [void][IO.Directory]::CreateDirectory((Split-Path -Parent $p))
    [IO.File]::WriteAllText($p, $text)
}
function TRead([string]$base, [string]$key) {
    $p = TPath $base $key
    if (Test-Path -LiteralPath $p -PathType Leaf) { return [IO.File]::ReadAllText($p) }
    return $null
}
function New-TTree([string]$dir, [hashtable]$files, [switch]$Manifest) {
    foreach ($k in $files.Keys) { TWrite $dir $k $files[$k] }
    if ($Manifest) { TWrite $dir 'utils\manifest.txt' ((@(New-ZManifest $dir) -join "`r`n") + "`r`n") }
}
function New-TRelease([string]$dir, [hashtable]$files) {
    $stage = Join-Path $dir 'ZarpetP3R-test'
    New-TTree $stage $files -Manifest
    $zip = Join-Path $dir 'release.zip'
    Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
    [IO.Compression.ZipFile]::CreateFromDirectory($stage, $zip, [IO.Compression.CompressionLevel]::Fastest, $true)
    [pscustomobject]@{ Zip = $zip; Digest = 'sha256:' + (Get-ZFileHash $zip) }
}
# an installed v1 the user has worked with: own strategies, an edited one, own ipset, update mode
function New-TInstall([string]$dir, [hashtable]$files, [switch]$NoManifest) {
    New-TTree $dir $files -Manifest:(-not $NoManifest)
    TWrite $dir 'general (EDITED).bat' 'edited-by-user'
    TWrite $dir 'general (CUSTOM my).bat' 'custom'
    TWrite $dir 'my own.bat' 'mine'
    TWrite $dir 'lists\ipset-all.txt' 'ipset-user'
    TWrite $dir 'utils\check_updates.enabled' 'AUTO'
}
$V1 = @{
    'service.bat' = "set `"LOCAL_VERSION=2.0.0-p5r.1`"`r`n"; 'bin\winws2.exe' = 'exe-1'; 'utils\zapret-gui.ps1' = 'gui-1'; 'utils\updater.ps1' = 'upd-1'
    'general.bat' = 'general-1'; 'general (OLD).bat' = 'old-1'; 'general (EDITED).bat' = 'edited-1'; 'lists\ipset-all.txt' = 'ipset-1'
    'lua\same.lua' = 'same'; 'utils\check_updates.enabled' = 'ENABLED'
}
$V2 = @{
    'service.bat' = "set `"LOCAL_VERSION=2.0.0-p5r.2`"`r`n"; 'bin\winws2.exe' = 'exe-2'; 'utils\zapret-gui.ps1' = 'gui-2'; 'utils\updater.ps1' = 'upd-2'
    'general.bat' = 'general-2'; 'lists\ipset-all.txt' = 'ipset-2'; 'lua\same.lua' = 'same'; 'lua\new.lua' = 'new-2'
    'utils\check_updates.enabled' = 'ENABLED'
}
$ZUpdRetries = 2   # a locked file fails fast in tests
try {
    $rel = New-TRelease (Join-Path $TBase 'rel') $V2
    $r1 = Join-Path $TBase 'root1'
    New-TInstall $r1 $V1

    Check 'без контрольной суммы — отказ, файлы не тронуты' {
        $threw = $false
        try { $null = Install-ZUpdatePackage -Root $r1 -ZipPath $rel.Zip -Digest '' -NoServiceStop } catch { $threw = $true }
        if (-not $threw) { return 'архив без SHA-256 установился' }
        if ((TRead $r1 'utils\zapret-gui.ps1') -ne 'gui-1') { return 'файлы изменились' }
        $threw = $false
        try { $null = Invoke-ZarpetUpdateFiles $r1 'https://github.com/SevereClaw/ZarpetP3R/releases/download/v9/x.zip' '' } catch { $threw = ($_.Exception.Message -match 'SHA-256') }
        if (-not $threw) { return 'Invoke-ZarpetUpdateFiles не отказал до скачивания' }
    }
    Check 'чужая контрольная сумма — отказ, файлы не тронуты' {
        $threw = $false
        try { $null = Install-ZUpdatePackage -Root $r1 -ZipPath $rel.Zip -Digest ('sha256:' + ('0' * 64)) -NoServiceStop } catch { $threw = $true }
        if (-not $threw) { return 'архив с неверной SHA-256 установился' }
        if ((TRead $r1 'bin\winws2.exe') -ne 'exe-1') { return 'файлы изменились' }
    }
    Check 'установка: замена, свои файлы и настройки на месте' {
        $res = Install-ZUpdatePackage -Root $r1 -ZipPath $rel.Zip -Digest $rel.Digest -NoServiceStop
        if (-not $res.Ok) { return 'не установилось: ' + $res.Log }
        if ((Get-ZLocalVersion $r1) -ne '2.0.0-p5r.2') { return 'версия ' + (Get-ZLocalVersion $r1) }
        foreach ($p in @(@('bin\winws2.exe', 'exe-2'), @('utils\zapret-gui.ps1', 'gui-2'), @('general.bat', 'general-2'), @('lua\new.lua', 'new-2'),
                         @('general (EDITED).bat', 'edited-by-user'), @('general (CUSTOM my).bat', 'custom'), @('my own.bat', 'mine'),
                         @('lists\ipset-all.txt', 'ipset-user'), @('utils\check_updates.enabled', 'AUTO'))) {
            $t = TRead $r1 $p[0]
            if ($t -ne $p[1]) { return "$($p[0]): '$t', ждали '$($p[1])'" }
        }
        if ($null -ne (TRead $r1 'general (OLD).bat')) { return 'не удалена стратегия, убранная из релиза' }
        if ((TRead $r1 'utils\manifest.txt') -notmatch 'lua\\new\.lua') { return 'манифест не обновился' }
        $b = Get-ZBackupInfo $r1
        if (-not $b -or $b.From -ne '2.0.0-p5r.1' -or $b.To -ne '2.0.0-p5r.2' -or -not $b.Usable) { return 'нет резервной копии прошлой версии' }
    }
    Check 'повторная установка той же версии ничего не трогает' {
        $res = Install-ZUpdatePackage -Root $r1 -ZipPath $rel.Zip -Digest $rel.Digest -NoServiceStop
        if (-not $res.Ok -or $res.Log -notmatch 'уже совпадают') { return $res.Log }
        if (-not (Get-ZBackupInfo $r1)) { return 'пропала резервная копия' }
    }
    Check 'откат к прошлой версии' {
        $res = Invoke-ZRollback -Root $r1 -NoServiceStop
        if (-not $res.Ok) { return 'не откатилось: ' + $res.Log }
        foreach ($p in @(@('bin\winws2.exe', 'exe-1'), @('utils\zapret-gui.ps1', 'gui-1'), @('general.bat', 'general-1'), @('general (OLD).bat', 'old-1'),
                         @('general (EDITED).bat', 'edited-by-user'), @('my own.bat', 'mine'), @('lists\ipset-all.txt', 'ipset-user'))) {
            $t = TRead $r1 $p[0]
            if ($t -ne $p[1]) { return "$($p[0]): '$t', ждали '$($p[1])'" }
        }
        if ($null -ne (TRead $r1 'lua\new.lua')) { return 'не убран файл, добавленный обновлением' }
        if ((Get-ZLocalVersion $r1) -ne '2.0.0-p5r.1') { return 'версия ' + (Get-ZLocalVersion $r1) }
        if (Get-ZBackupInfo $r1) { return 'резервная копия осталась' }
        if (-not (Test-ZVersionSkipped '2.0.0-p5r.2' $r1)) { return 'откаченная версия не пропускается' }
        if (Test-ZVersionSkipped '2.0.0-p5r.3' $r1) { return 'пропускается и следующая версия' }
    }
    Check 'после отката обновление вручную снова работает' {
        $res = Install-ZUpdatePackage -Root $r1 -ZipPath $rel.Zip -Digest $rel.Digest -NoServiceStop
        if (-not $res.Ok -or (Get-ZLocalVersion $r1) -ne '2.0.0-p5r.2') { return $res.Log }
        if (Get-ZSkippedVersion $r1) { return 'отметка о пропуске не снята' }
    }
    Check 'откат на версию без автосписка: свои стратегии остаются рабочими' {
        $s = Read-Strategy (Join-Path $Root 'general.bat')
        TWrite $r1 'general (CUSTOM auto).bat' (Get-StrategyText $s)
        $null = Remove-AutoProfile $s
        $res = Invoke-ZRollback -Root $r1 -NoServiceStop
        if (-not $res.Ok) { return $res.Log }
        if ((TRead $r1 'general (CUSTOM auto).bat') -ne (Get-StrategyText $s)) { return 'профиль Auto TLS не убран' }
        if ((TRead $r1 'general (CUSTOM my).bat') -ne 'custom') { return 'изменена чужая стратегия' }
    }

    Check 'сбой посреди обновления — всё возвращается' {
        $r2 = Join-Path $TBase 'root2'
        New-TInstall $r2 $V1
        $bad = $V2.Clone(); $bad['utils\zzz.txt'] = 'last'
        $relBad = New-TRelease (Join-Path $TBase 'relbad') $bad
        [void][IO.Directory]::CreateDirectory((TPath $r2 'utils\zzz.txt'))   # a folder where a file must go: the copy fails
        $res = Install-ZUpdatePackage -Root $r2 -ZipPath $relBad.Zip -Digest $relBad.Digest -NoServiceStop
        if ($res.Ok) { return 'обновление прошло, хотя файл не записать' }
        if (-not $res.RolledBack) { return 'не откатилось: ' + $res.Log }
        foreach ($p in @(@('bin\winws2.exe', 'exe-1'), @('utils\zapret-gui.ps1', 'gui-1'), @('general.bat', 'general-1'), @('general (OLD).bat', 'old-1'))) {
            $t = TRead $r2 $p[0]
            if ($t -ne $p[1]) { return "$($p[0]): '$t', ждали '$($p[1])'" }
        }
        if ((Get-ZLocalVersion $r2) -ne '2.0.0-p5r.1') { return 'версия ' + (Get-ZLocalVersion $r2) }
        if ($null -ne (TRead $r2 'lua\new.lua')) { return 'остался новый файл' }
        if (Test-Path -LiteralPath (TPath $r2 'utils\backup.new')) { return 'осталась временная резервная копия' }
    }
    if ($OnWindows) {
        Check 'занятый файл — обновление отменяется' {
            $r3 = Join-Path $TBase 'root3'
            New-TInstall $r3 $V1
            $lock = [IO.File]::Open((TPath $r3 'utils\zapret-gui.ps1'), 'Open', 'ReadWrite', 'None')
            try { $res = Install-ZUpdatePackage -Root $r3 -ZipPath $rel.Zip -Digest $rel.Digest -NoServiceStop } finally { $lock.Close() }
            if ($res.Ok -or -not $res.RolledBack) { return $res.Log }
            if ((TRead $r3 'bin\winws2.exe') -ne 'exe-1' -or (Get-ZLocalVersion $r3) -ne '2.0.0-p5r.1') { return 'файлы не вернулись' }
        }
    } else { Skip 'занятый файл' 'блокировки файлов есть только в Windows' }
    Check 'без манифеста прошлой версии ничего не удаляется' {
        $r4 = Join-Path $TBase 'root4'
        New-TInstall $r4 $V1 -NoManifest
        $res = Install-ZUpdatePackage -Root $r4 -ZipPath $rel.Zip -Digest $rel.Digest -NoServiceStop
        if (-not $res.Ok) { return $res.Log }
        if ((TRead $r4 'general (OLD).bat') -ne 'old-1' -or (TRead $r4 'my own.bat') -ne 'mine') { return 'удалены файлы без манифеста' }
        if ((TRead $r4 'bin\winws2.exe') -ne 'exe-2') { return 'не обновилось' }
    }
} finally {
    $ZUpdRetries = 6
    Remove-Item -LiteralPath $TBase -Recurse -Force -ErrorAction SilentlyContinue
}

# ------------------------------------------------------------------------ folder permissions
Section 'Права на папку'
$IsAdmin = $false
if ($OnWindows) { $IsAdmin = (New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator) }
if ($OnWindows) {
    Check 'корень диска и папки профиля не закрываются' {
        if (-not (Test-ZProtectableRoot ($env:SystemDrive + '\'))) { return "можно закрыть $($env:SystemDrive)\" }
        if (-not (Test-ZProtectableRoot (Join-Path $env:USERPROFILE 'Desktop'))) { return 'можно закрыть рабочий стол' }
        if (-not (Test-ZProtectableRoot $env:USERPROFILE)) { return 'можно закрыть папку профиля' }
    }
} else { Skip 'корень диска и папки профиля' 'не Windows' }
if ($OnWindows -and $IsAdmin) {
    # do not rely on who owns TEMP (on CI it is the built-in Administrator, which counts as trusted):
    # give Authenticated Users full control of the parent, so the folder is writable and can be renamed
    $AclParent = Join-Path ([IO.Path]::GetTempPath()) ('zp3r-acl-' + [guid]::NewGuid().ToString('N'))
    $AclDir = Join-Path $AclParent 'zapret'
    try {
        TWrite $AclDir 'service.bat' 'x'; TWrite $AclDir 'bin\winws2.exe' 'x'; TWrite $AclDir 'utils\updater.ps1' 'x'
        $null = & icacls.exe $AclParent /grant '*S-1-5-11:(OI)(CI)F' 2>&1
        Check 'папка, открытая всем: проблемы и ненадёжное место' {
            $fp = @(Get-ZFolderProblems $AclDir)
            if (-not $fp.Count) { return 'проблем не найдено, хотя писать может любой пользователь' }
            if (-not @($fp | Where-Object { $_ -match 'S-1-5-11|Authenticated|Прошедшие' }).Count) { return 'не назван виновник: ' + ($fp -join '; ') }
            if (-not @(Get-ZLocationProblems $AclDir).Count) { return 'папку, которую любой может переименовать, считает надёжным местом' }
            $threw = $false
            try { Assert-ZSafeLocation $AclDir } catch { $threw = $true }
            if (-not $threw) { return 'Assert-ZSafeLocation пропустил ненадёжное место' }
        }
        Check 'Protect-ZFolder закрывает запись' {
            $null = Protect-ZFolder $AclDir
            $left = @(Get-ZFolderProblems $AclDir)
            if ($left.Count) { return 'осталось: ' + ($left -join '; ') }
            $acl = Get-Acl -LiteralPath (TPath $AclDir 'utils\updater.ps1')
            if ($acl.GetOwner([Security.Principal.SecurityIdentifier]).Value -ne 'S-1-5-32-544') { return 'владелец файла не Администраторы' }
            # the parent is still open: the folder itself can still be swapped
            if (-not @(Get-ZLocationProblems $AclDir).Count) { return 'место стало надёжным, хотя родитель открыт всем' }
        }
        $sys = $env:SystemDrive + '\'
        $loc = @(Get-ZLocationProblems (Join-Path $sys 'zapret'))
        Write-Host ('        место ' + $sys + 'zapret: ' + $(if ($loc.Count) { $loc -join '; ' } else { 'надёжное' }))
    } finally { Remove-Item -LiteralPath $AclParent -Recurse -Force -ErrorAction SilentlyContinue }
    Check 'задача Планировщика читается через COM' {
        $n = 'zp3r-test-' + [guid]::NewGuid().ToString('N')
        if ($null -ne (Get-ZTaskArguments $n)) { return 'нашлась несуществующая задача' }
        $null = Register-ScheduledTask -TaskName $n -Action (New-ScheduledTaskAction -Execute 'powershell.exe' -Argument '-File "C:\a b\x.ps1" -Tray')
        try { $a = Get-ZTaskArguments $n } finally { Unregister-ScheduledTask -TaskName $n -Confirm:$false }
        if ($a -ne '-File "C:\a b\x.ps1" -Tray') { return "прочитано: $a" }
    }
} else { Skip 'проверка и закрытие прав' 'нужны Windows и права администратора' }

# ------------------------------------------------------------------------ release lookup without the API
Section 'Поиск релиза без GitHub API'
$tag = $null; $tagErr = $null
try { $tag = Get-ZLatestTag } catch { $tagErr = $_.Exception.Message }
if ($tagErr) { Skip 'тег со страницы релизов' "нет ответа: $tagErr" }
else { Check "тег последнего релиза со страницы релизов ($tag)" { if ($tag -notmatch '^v\d+\.\d+\.\d+[a-z]*-p5r\.\d+$') { "тег: $tag" } } }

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
