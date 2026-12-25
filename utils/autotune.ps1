# ZarpetP3R strategy toolkit: parse/edit strategy .bat files and auto-select the best one.
#
#   Console:  powershell -ExecutionPolicy Bypass -File utils\autotune.ps1 -Console [-Base "general (ALT)"]
#   Library:  . utils\autotune.ps1   (used by zapret-gui.ps1 in a background runspace)

param(
    [switch]$Console,
    [string]$Base = '',
    [int]$Timeout = 5
)

$ZRoot  = Split-Path -Parent $PSScriptRoot
$ZLogs  = Join-Path $ZRoot 'utils\logs'
$ZStart = 'start "zapret: %~n0" /min "%BIN%winws2.exe"'

# ------------------------------------------------------------------ strategy files
function Read-Strategy([string]$Path) {
    ConvertFrom-StrategyText ([IO.File]::ReadAllText($Path)) ([IO.Path]::GetFileNameWithoutExtension($Path)) $Path
}

function ConvertFrom-StrategyText([string]$Text, [string]$Name = 'strategy', [string]$Path = '') {
    $lines = New-Object System.Collections.Generic.List[string]
    foreach ($l in ($Text -split "`r?`n")) { $lines.Add($l) }
    if ($lines.Count -gt 0 -and $lines[$lines.Count - 1] -eq '') { $lines.RemoveAt($lines.Count - 1) }
    $s = [pscustomobject]@{ Path = $Path; Name = $Name; Lines = $lines; Profiles = @() }
    Update-StrategyIndex $s
    return $s
}

$ActionRx = '^--(payload|lua-desync|out-range|in-range)='

# A profile = --name="X" ... --new. Its "action" part (what the constructor edits) runs from the
# first --payload/--lua-desync/--out-range/--in-range line up to the line before --new.
function Update-StrategyIndex($s) {
    $profiles = @()
    $cur = $null
    for ($i = 0; $i -le $s.Lines.Count; $i++) {
        $l = ''
        if ($i -lt $s.Lines.Count) { $l = $s.Lines[$i] }
        $isEnd = ($i -eq $s.Lines.Count) -or ($l -match '^--new\b') -or ($l -match '^--name=')
        if ($cur -and $isEnd) {
            if ($cur.ActStart -ge 0) { $profiles += $cur }
            $cur = $null
        }
        if ($i -eq $s.Lines.Count) { break }
        if ($l -match '^--name="([^"]+)"') {
            $cur = [pscustomobject]@{ Name = $Matches[1]; Start = $i; ActStart = -1; ActEnd = -1 }
        } elseif ($cur -and $l.Trim() -ne '') {
            if ($cur.ActStart -lt 0 -and $l -match $ActionRx) { $cur.ActStart = $i }
            if ($cur.ActStart -ge 0) { $cur.ActEnd = $i }
        }
    }
    $s.Profiles = $profiles
}

function Get-ProfileActions($s, [string]$ProfileName) {
    $p = $s.Profiles | Where-Object { $_.Name -eq $ProfileName } | Select-Object -First 1
    if (-not $p) { return @() }
    for ($i = $p.ActStart; $i -le $p.ActEnd; $i++) { $s.Lines[$i] -replace '\s*\^\s*$', '' }
}

function Test-ActionLine([string]$l) {
    # only option names the profiles use, and only characters lua-desync needs:
    # keeps cmd specials (& | < > ^ % ") out of the generated .bat
    return ($l -match ($ActionRx + '[A-Za-z0-9_=:,.+\-]+$'))
}

function Set-ProfileActions($s, [string]$ProfileName, [string[]]$Actions) {
    $p = $s.Profiles | Where-Object { $_.Name -eq $ProfileName } | Select-Object -First 1
    if (-not $p) { throw "Профиль не найден: $ProfileName" }
    $Actions = @($Actions | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    if (-not ($Actions | Where-Object { $_ -like '--lua-desync=*' })) { throw "В профиле «$ProfileName» нужна хотя бы одна строка --lua-desync=" }
    foreach ($l in $Actions) { if (-not (Test-ActionLine $l)) { throw "Недопустимая строка в «$ProfileName»: $l" } }
    $lastHadCaret = $s.Lines[$p.ActEnd] -match '\^\s*$'
    for ($i = $p.ActEnd; $i -ge $p.ActStart; $i--) { $s.Lines.RemoveAt($i) }
    for ($k = 0; $k -lt $Actions.Count; $k++) {
        $suffix = ' ^'
        if ($k -eq $Actions.Count - 1 -and -not $lastHadCaret) { $suffix = '' }
        $s.Lines.Insert($p.ActStart + $k, $Actions[$k] + $suffix)
    }
    Update-StrategyIndex $s
}

function Get-StrategyText($s) { ($s.Lines -join "`r`n") + "`r`n" }

# "Auto TLS": the last TCP profile for sites that are in no list. winws2 watches them (--hostlist-auto),
# writes the blocked ones to lists\list-auto-user.txt and applies the "Domain TLS" actions to them.
# It takes every site with a known name, so it must stay below the other 80/443 profiles.
$AutoProfile = 'Auto TLS'
function Remove-AutoProfile($s) {
    $a = -1
    for ($i = 0; $i -lt $s.Lines.Count; $i++) { if ($s.Lines[$i].StartsWith('--name="' + $AutoProfile + '"')) { $a = $i; break } }
    if ($a -lt 0) { return $false }
    $b = $a
    while ($b -lt $s.Lines.Count -and $s.Lines[$b] -notmatch '^--new\b') { $b++ }
    if ($b -ge $s.Lines.Count) { throw "Профиль «$AutoProfile» не заканчивается строкой --new" }
    if ($b + 1 -lt $s.Lines.Count -and $s.Lines[$b + 1].Trim() -eq '') { $b++ }
    $s.Lines.RemoveRange($a, $b - $a + 1)
    Update-StrategyIndex $s
    return $true
}
function Add-AutoProfile($s) {
    $null = Remove-AutoProfile $s
    $acts = @(Get-ProfileActions $s 'Domain TLS')
    $at = -1
    for ($i = 0; $i -lt $s.Lines.Count; $i++) { if ($s.Lines[$i].StartsWith('--name="GameFilter TCP"')) { $at = $i; break } }
    if (-not $acts.Count -or $at -lt 0) { return $false }
    $new = @("--name=`"$AutoProfile`" ^", '--filter-tcp=%AutoListTCP% ^', '%AutoListOptions% ^', '--import=h ^') +
           @($acts | ForEach-Object { "$_ ^" }) + @('--new ^', '')
    $s.Lines.InsertRange($at, [string[]]$new)
    Update-StrategyIndex $s
    return $true
}

function Save-Strategy($s, [string]$Path) {
    [IO.File]::WriteAllText($Path, (Get-StrategyText $s), [Text.Encoding]::ASCII)
}

# A runnable copy of a strategy: hidden winws2 (probe), --dry-run (check) or --debug log (debug)
function New-StrategyRunCopy([string]$Text, [string]$Kind, [string]$Title = 'tune') {
    if (-not $Text.Contains($ZStart)) { throw 'Неизвестный формат стратегии: не найдена строка запуска winws2' }
    switch ($Kind) {
        'probe' {
            # no auto list while strategies are being compared: a weak one would fill it with sites that work
            $Text = $Text.Replace($ZStart, 'start "zapret-tune" /b "%BIN%winws2.exe"').Replace('%AutoListTCP%', '12').Replace('%AutoListOptions%', '')
        }
        'check' { $Text = $Text.Replace($ZStart, '"%BIN%winws2.exe" --dry-run') }
        'debug' {
            $Text = $Text.Replace($ZStart, 'start "zapret: ' + $Title + '" /min "%BIN%winws2.exe" --debug=@"%~dp0utils\logs\winws2-debug.log"')
        }
    }
    $path = Join-Path $ZRoot ("service-tmp-$Kind.bat")
    [IO.File]::WriteAllText($path, $Text, [Text.Encoding]::ASCII)
    return $path
}

function Remove-StrategyRunCopies {
    Get-ChildItem -LiteralPath $ZRoot -Filter 'service-tmp-*.bat' -File -ErrorAction SilentlyContinue |
        Remove-Item -Force -ErrorAction SilentlyContinue
}

# ------------------------------------------------------------------ desync mutations
function Set-DesyncParam([string]$d, [string]$Key, [string]$Value) {
    $rx = '(?<=:)' + [regex]::Escape($Key) + '=[^:]*'
    if ($d -match $rx) { return ([regex]::Replace($d, $rx, "$Key=$Value")) }
    return $d
}

function Edit-ProfileGroup($s, [scriptblock]$ProfileFilter, [scriptblock]$LineEdit) {
    $changed = $false
    foreach ($p in @($s.Profiles)) {
        if (-not (& $ProfileFilter $p.Name)) { continue }
        $old = @(Get-ProfileActions $s $p.Name)
        $new = @($old | ForEach-Object {
            if ($_ -like '--lua-desync=*') { '--lua-desync=' + (& $LineEdit ($_.Substring(13))) } else { $_ }
        })
        if (($new -join "`n") -ne ($old -join "`n")) { Set-ProfileActions $s $p.Name $new; $changed = $true }
    }
    return $changed
}

$TcpProfiles  = { param($n) $n -match 'TLS|Youtube|Discord Media|Googlevideo|GameFilter TCP' }
$QuicProfiles = { param($n) $n -match 'Quic' }

# One-factor-at-a-time variants around a base strategy
function New-TuneVariants([string]$BasePath) {
    $list = New-Object System.Collections.ArrayList
    $seen = @{}
    $add = {
        param($label, $s)
        $t = Get-StrategyText $s
        if ($seen.ContainsKey($t)) { return }
        $seen[$t] = $true
        [void]$list.Add([pscustomobject]@{ Label = $label; Text = $t; Dim = ($label -split ' ')[0]; Value = ($label -split ' ', 2)[1] })
    }
    $base = Read-Strategy $BasePath
    & $add 'база' $base

    foreach ($v in @('568', '652', '681')) {
        $s = Read-Strategy $BasePath
        if (Edit-ProfileGroup $s $TcpProfiles { param($d) Set-DesyncParam $d 'seqovl' $v }) { & $add "seqovl $v" $s }
    }
    foreach ($v in @('4', '8', '11')) {
        $s = Read-Strategy $BasePath
        if (Edit-ProfileGroup $s $TcpProfiles { param($d) if ($d -like 'fake:*') { Set-DesyncParam $d 'repeats' $v } else { $d } }) { & $add "repeats $v" $s }
    }
    foreach ($v in @('tls_google', 'tls_google2', 'tls_4pda', 'tls_sferum', 'tls_sochi_park')) {
        $s = Read-Strategy $BasePath
        $ed = { param($d) $d = [regex]::Replace($d, '(?<=:)blob=tls_[a-z0-9_]+', "blob=$v"); [regex]::Replace($d, '(?<=:)seqovl_pattern=tls_[a-z0-9_]+', "seqovl_pattern=$v") }
        if (Edit-ProfileGroup $s $TcpProfiles $ed) { & $add "blob $v" $s }
    }
    foreach ($v in @('1', '2', '1,midsld', '2,sld+2,midsld+2,endhost-3')) {
        $s = Read-Strategy $BasePath
        $ed = { param($d) if ($d -match '^(multisplit|multidisorder|fakedsplit|fakeddisorder):') { Set-DesyncParam $d 'pos' $v } else { $d } }
        if (Edit-ProfileGroup $s $TcpProfiles $ed) { & $add "pos $v" $s }
    }
    # QUIC (UDP) repeats are not tried: the checks go over TCP and could not tell these variants apart
    return ,$list
}

# Apply several winning one-factor changes together
function New-ComboVariant([string]$BasePath, $Winners) {
    $s = Read-Strategy $BasePath
    foreach ($w in $Winners) {
        $v = $w.Value
        switch ($w.Dim) {
            'seqovl'  { $null = Edit-ProfileGroup $s $TcpProfiles { param($d) Set-DesyncParam $d 'seqovl' $v } }
            'repeats' { $null = Edit-ProfileGroup $s $TcpProfiles { param($d) if ($d -like 'fake:*') { Set-DesyncParam $d 'repeats' $v } else { $d } } }
            'blob'    { $null = Edit-ProfileGroup $s $TcpProfiles { param($d) $d = [regex]::Replace($d, '(?<=:)blob=tls_[a-z0-9_]+', "blob=$v"); [regex]::Replace($d, '(?<=:)seqovl_pattern=tls_[a-z0-9_]+', "seqovl_pattern=$v") } }
            'pos'     { $null = Edit-ProfileGroup $s $TcpProfiles { param($d) if ($d -match '^(multisplit|multidisorder|fakedsplit|fakeddisorder):') { Set-DesyncParam $d 'pos' $v } else { $d } } }
            'quic-repeats' { $null = Edit-ProfileGroup $s $QuicProfiles { param($d) if ($d -like 'fake:*') { Set-DesyncParam $d 'repeats' $v } else { $d } } }
        }
    }
    return [pscustomobject]@{ Label = 'комбо: ' + (($Winners | ForEach-Object { "$($_.Dim) $($_.Value)" }) -join ' + '); Text = (Get-StrategyText $s); Dim = 'combo'; Value = '' }
}

# ------------------------------------------------------------------ targets
function Get-TuneTargets([string[]]$Groups) {
    # Groups: discord, youtube, general, preset:<file>
    $t = New-Object System.Collections.ArrayList
    $std = @{
        discord = @(@('DiscordMain', 'https://discord.com'), @('DiscordGateway', 'https://gateway.discord.gg'),
                    @('DiscordCDN', 'https://cdn.discordapp.com'), @('DiscordUpdates', 'https://updates.discord.com'))
        youtube = @(@('YouTubeWeb', 'https://www.youtube.com'), @('YouTubeImage', 'https://i.ytimg.com'),
                    @('YouTubeVideo', 'https://redirector.googlevideo.com'), @('YouTubeShort', 'https://youtu.be'))
        general = @(@('Google', 'https://www.google.com'), @('Cloudflare', 'https://www.cloudflare.com'),
                    @('CloudflareCDN', 'https://cdnjs.cloudflare.com'))
    }
    foreach ($g in $Groups) {
        if ($std.ContainsKey($g)) {
            foreach ($x in $std[$g]) { [void]$t.Add([pscustomobject]@{ Name = $x[0]; Url = $x[1]; Group = $g; Speed = ($x[0] -eq 'YouTubeWeb') }) }
        } elseif ($g -like 'preset:*') {
            $file = Join-Path $ZRoot ('lists\presets\' + $g.Substring(7))
            if (Test-Path -LiteralPath $file) {
                foreach ($line in [IO.File]::ReadAllLines($file, [Text.Encoding]::UTF8)) {
                    if ($line -match '^#\s*test:\s*(\w+)\s*=\s*(https://\S+)\s*$') {
                        [void]$t.Add([pscustomobject]@{ Name = $Matches[1]; Url = $Matches[2]; Group = $g; Speed = $false })
                    }
                }
            }
        }
    }
    return ,$t
}

# ------------------------------------------------------------------ probing
function Stop-ZWinws {
    foreach ($p in @(Get-Process -Name winws2, winws -ErrorAction SilentlyContinue)) {
        try { $p.Kill(); $p.WaitForExit(3000) | Out-Null } catch { }
    }
}

function Wait-ZWinws([int]$Seconds = 10) {
    $deadline = (Get-Date).AddSeconds($Seconds)
    while ((Get-Date) -lt $deadline) {
        if (Get-Process -Name winws2 -ErrorAction SilentlyContinue) { return $true }
        Start-Sleep -Milliseconds 250
    }
    return $false
}

# A check downloads the start of the page (up to 64 KB), not only the headers: a censor that lets
# the connection open and then freezes it after 16-20 KB, or slows it down, is caught as well.
$ZProbeRange  = 65535    # bytes asked for with Range (a server that ignores it sends the whole page)
$ZDataOk      = 32768    # this much body = data flows past the 16-20 KB freeze
$ZSpeedMin    = 131072   # a finished download this big tells the speed
$ZSlowKBps    = 200      # YouTube slower than this (about 1.6 Mbit/s) stutters even in 480p
$ZRecheckTop  = 3        # the best variants are checked again ...
$ZRecheckRuns = 2        # ... this many more times; a check counts when it passed in most runs
$ZProbeUA     = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
$ZTcpOnlyNote = 'Подбор проверяет только сайты по TCP (HTTPS). Голосовые звонки Discord и QUIC (UDP, на нём часть видео YouTube) он не проверяет — после выбора стратегии проверьте звонок сами.'

# runs in a runspace pool: raw curl numbers only
$CurlProbe = {
    param($Url, $Tls, $Timeout, $RangeEnd, $UA)
    $tlsArgs = @()
    if ($Tls -eq '1.2') { $tlsArgs = @('--tlsv1.2', '--tls-max', '1.2') }
    if ($Tls -eq '1.3') { $tlsArgs = @('--tlsv1.3', '--tls-max', '1.3') }
    $range = @()
    if ($RangeEnd -gt 0) { $range = @('-r', "0-$RangeEnd") }
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = 'curl.exe'
    $psi.Arguments = (@('-q', '--noproxy', '*', '-s', '-S', '-m', $Timeout, '--connect-timeout', [Math]::Min(3, $Timeout), '-A', ('"' + $UA + '"'),
                        '-o', 'NUL', '-w', '%{http_code}|%{size_download}|%{time_starttransfer}|%{time_total}') + $range + $tlsArgs + @($Url)) -join ' '
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $p = [Diagnostics.Process]::Start($psi)
    $errTask = $p.StandardError.ReadToEndAsync()
    $out = $p.StandardOutput.ReadToEnd()
    $p.WaitForExit()
    $err = ([string]$errTask.Result).Trim()
    $code = 0; $bytes = 0; $ttfb = 0.0; $total = 0.0
    if ($out -match '^(\d{3})\|(\d+)(?:[.,]\d+)?\|([\d.,]+)\|([\d.,]+)') {
        $code = [int]$Matches[1]; $bytes = [long]$Matches[2]
        $ttfb = [double]($Matches[3] -replace ',', '.'); $total = [double]($Matches[4] -replace ',', '.')
    }
    [pscustomobject]@{ Exit = $p.ExitCode; Code = $code; Bytes = $bytes; Ttfb = $ttfb; Time = $total; Err = $err }
}

# What one check means: Ok, why not (in words), and the speed in KB/s when it can be told (0 = unknown)
# Unsup: this Windows cannot do the TLS version at all (curl on Windows 10 has no TLS 1.3) - not a failure
function Get-ProbeVerdict([int]$Exit, [int]$Code, [long]$Bytes, [double]$Ttfb = 0, [double]$Time = 0, [string]$Err = '') {
    $kb = [int][Math]::Round($Bytes / 1024)
    $v = [pscustomobject]@{ Ok = $false; Why = ''; Kbps = 0; Unsup = $false }
    if ($Code -eq 0 -and ($Exit -eq 4 -or ($Exit -ne 0 -and $Err -match '(?i)not supported|unsupported|does not support|built-in'))) {
        $v.Unsup = $true; $v.Why = 'не поддерживается этой Windows'; return $v
    }
    if ($Code -gt 0 -and ($Exit -eq 0 -or $Bytes -ge $ZDataOk)) { $v.Ok = $true }   # finished, or a big page is still coming
    elseif ($Code -gt 0 -and $Exit -eq 28) { $v.Why = "застряло на $kb КБ" }       # answer started, then the data stopped
    elseif ($Code -gt 0) { $v.Why = "обрыв на $kb КБ" }
    else {
        switch ($Exit) {
            6       { $v.Why = 'DNS не нашёл сайт' }
            7       { $v.Why = 'нет соединения' }
            28      { $v.Why = 'нет ответа' }
            35      { $v.Why = 'сбой TLS' }
            { $_ -in 52, 56 } { $v.Why = 'сброс соединения' }
            default { $v.Why = "ошибка curl $Exit" }
        }
    }
    # speed: a big finished download, or a page still coming when time ran out
    if ($v.Ok -and $Code -gt 0 -and ($Bytes -ge $ZSpeedMin -or ($Exit -eq 28 -and $Bytes -gt 0))) {
        $dt = [Math]::Max(0.05, $Time - $Ttfb)
        $v.Kbps = [int][Math]::Max(1, $Bytes / 1024 / $dt)
    }
    return $v
}

function Format-Speed([int]$KBps) {
    if ($KBps -le 0) { return '' }
    if ($KBps -ge 1024) { return ('{0:0.0} МБ/с' -f ($KBps / 1024)) }
    return "$KBps КБ/с"
}

function Start-ProbeJob($Pool, $Target, [string]$Tls, [int]$Timeout, [int]$RangeEnd, [string]$Kind) {
    $ps = [powershell]::Create().AddScript($CurlProbe).AddArgument($Target.Url).AddArgument($Tls).AddArgument($Timeout).AddArgument($RangeEnd).AddArgument($ZProbeUA)
    $ps.RunspacePool = $Pool
    [pscustomobject]@{ PS = $ps; H = $ps.BeginInvoke(); T = $Target; Tls = $Tls; Kind = $Kind }
}

function Receive-ProbeJobs($Jobs) {
    foreach ($j in @($Jobs)) {
        try {
            $r = $j.PS.EndInvoke($j.H) | Select-Object -First 1
            if ($r) {
                $v = Get-ProbeVerdict $r.Exit $r.Code $r.Bytes $r.Ttfb $r.Time $r.Err
                [pscustomobject]@{ Name = $j.T.Name; Url = $j.T.Url; Tls = $j.Tls; Kind = $j.Kind; Ok = $v.Ok; Why = $v.Why; Unsup = $v.Unsup
                                   Exit = $r.Exit; Code = $r.Code; Bytes = $r.Bytes; Ms = [int]($r.Ttfb * 1000); Kbps = $v.Kbps }
            }
        } catch { }
        $j.PS.Dispose()
    }
}

# 1) every target over TLS 1.2 and 1.3, the first 64 KB, all at once;
# 2) targets with Speed = $true once more, the whole page, alone - nothing else shares the line
function Invoke-TargetChecks($Targets, [int]$Timeout) {
    $pool = [runspacefactory]::CreateRunspacePool(1, 12)
    $pool.Open()
    $res = @()
    try {
        $jobs = @()
        foreach ($t in $Targets) { foreach ($tls in @('1.2', '1.3')) { $jobs += Start-ProbeJob $pool $t $tls $Timeout $ZProbeRange 'tls' } }
        $res += @(Receive-ProbeJobs $jobs)
        $jobs = @()
        foreach ($t in @($Targets | Where-Object { $_.PSObject.Properties['Speed'] -and $_.Speed })) { $jobs += Start-ProbeJob $pool $t '' $Timeout 0 'speed' }
        $res += @(Receive-ProbeJobs $jobs)
    } finally { $pool.Close(); $pool.Dispose() }
    return ,$res
}

function Get-Median($Values) {
    $v = @($Values | Sort-Object)
    if ($v.Count -eq 0) { return 0 }
    return $v[[int][Math]::Floor(($v.Count - 1) / 2)]
}

# One run's checks -> pass/fail per check, plus a speed check for every target measured for speed
# One run's checks -> pass/fail per check (a TLS version this Windows lacks is left out)
function Get-RunMarks($Checks) {
    $marks = [ordered]@{}
    foreach ($c in @($Checks)) {
        if ($c.PSObject.Properties['Unsup'] -and $c.Unsup) { continue }
        $m = [pscustomobject]@{ Ok = [bool]$c.Ok; Why = [string]$c.Why }
        if ($c.Kind -eq 'speed') {
            if ($m.Ok -and $c.Kbps -gt 0 -and $c.Kbps -lt $ZSlowKBps) { $m.Ok = $false; $m.Why = (Format-Speed $c.Kbps) + ' — медленно' }
            $marks["$($c.Name): скорость"] = $m
        } else { $marks["$($c.Name)/TLS$($c.Tls)"] = $m }
    }
    return $marks
}

# Sums up one or more runs of a variant (Runs: Started, Checks). A check is passed when it passed in
# most runs; ping and speed are medians. Unstable: passed, but not in every run.
function Measure-Runs([string]$Label, $Runs) {
    $runs = @($Runs)
    $res = [pscustomobject]@{ Label = $Label; Started = $false; Ok = 0; Total = 0; Ms = 0; Kbps = 0; Failed = @(); Unstable = @(); Runs = $runs.Count; RunData = $runs }
    $keys = New-Object System.Collections.Generic.List[string]
    $marks = New-Object System.Collections.Generic.List[object]
    foreach ($r in $runs) {
        if ($r.Started) { $m = Get-RunMarks $r.Checks; foreach ($k in $m.Keys) { if (-not $keys.Contains($k)) { $keys.Add($k) } } }
        else { $m = $null }
        $marks.Add($m)
    }
    if (-not @($runs | Where-Object { $_.Started }).Count) { return $res }
    $res.Started = $true
    $failed = @(); $unstable = @(); $ok = 0
    foreach ($k in $keys) {
        $pass = 0; $why = ''
        foreach ($m in $marks) {
            if (-not $m) { $why = 'стратегия не запустилась' }
            elseif (-not $m.Contains($k)) { }
            elseif ($m[$k].Ok) { $pass++ }
            elseif ($m[$k].Why) { $why = $m[$k].Why }
        }
        if ($pass * 2 -gt $runs.Count) { $ok++; if ($pass -lt $runs.Count) { $unstable += $k } }
        elseif ($why) { $failed += "$k ($why)" }
        else { $failed += $k }
    }
    $ms = @(); $sp = @()
    foreach ($r in @($runs | Where-Object { $_.Started })) {
        $okc = @($r.Checks | Where-Object { $_.Ok })
        if ($okc.Count) { $ms += [int](($okc | Measure-Object -Property Ms -Average).Average) }
        $k = [int](@($okc | Where-Object { $_.Kind -eq 'speed' } | ForEach-Object { [int]$_.Kbps }) | Measure-Object -Maximum).Maximum
        if ($k -gt 0) { $sp += $k }
    }
    $res.Ok = $ok; $res.Total = $keys.Count; $res.Failed = $failed; $res.Unstable = $unstable
    $res.Ms = [int](Get-Median $ms); $res.Kbps = [int](Get-Median $sp)
    return $res
}

function Measure-Checks([string]$Label, $Checks, [bool]$Started = $true) {
    Measure-Runs $Label @([pscustomobject]@{ Started = $Started; Checks = @($Checks) })
}

# Starts a strategy, runs the checks, stops it: one run (Started, Checks)
function Invoke-StrategyRun([string]$Text, $Targets, [int]$Timeout) {
    Stop-ZWinws
    $bat = New-StrategyRunCopy $Text 'probe'
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $env:ComSpec
    $psi.Arguments = '/d /s /c ""' + $bat + '""'
    $psi.WorkingDirectory = $ZRoot
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true; $psi.RedirectStandardInput = $true
    $psi.EnvironmentVariables['NO_UPDATE_CHECK'] = '1'
    $p = [Diagnostics.Process]::Start($psi)
    $p.StandardInput.Close()
    if (-not (Wait-ZWinws 10)) {
        try { if (-not $p.HasExited) { $p.Kill() } } catch { }
        return [pscustomobject]@{ Started = $false; Checks = @() }
    }
    Start-Sleep -Milliseconds 1500
    $checks = Invoke-TargetChecks $Targets $Timeout
    Stop-ZWinws
    try { if (-not $p.HasExited) { $p.Kill() } } catch { }
    return [pscustomobject]@{ Started = $true; Checks = @($checks) }
}

function Invoke-StrategyProbe([string]$Label, [string]$Text, $Targets, [int]$Timeout) {
    Measure-Runs $Label @(Invoke-StrategyRun $Text $Targets $Timeout)
}

# Score: more passed checks first, then fewer unstable ones, then lower latency
function Sort-TuneResults($Results) {
    @($Results | Where-Object { $_.Started } | Sort-Object @{ Expression = { $_.Ok }; Descending = $true },
        @{ Expression = { if ($_.PSObject.Properties['Unstable']) { @($_.Unstable).Count } else { 0 } } },
        @{ Expression = { if ($_.Ms -gt 0) { $_.Ms } else { 99999 } } })
}

# ------------------------------------------------------------------ DNS tampering
$ZBogon = '^(0\.|127\.|10\.|192\.168\.|172\.(1[6-9]|2\d|3[01])\.|169\.254\.|100\.(6[4-9]|[7-9]\d|1[01]\d|12[0-7])\.)'

# 'valid': the server at $Ip shows a certificate valid for $HostName; 'invalid': it shows a certificate,
# but not for this name (a block page); 'fail': no TLS answer (refused, reset, timeout)
function Test-ZTlsName([string]$Ip, [string]$HostName, [int]$TimeoutMs = 3000) {
    $tcp = New-Object Net.Sockets.TcpClient
    try {
        $ar = $tcp.BeginConnect($Ip, 443, $null, $null)
        if (-not $ar.AsyncWaitHandle.WaitOne($TimeoutMs)) { return 'fail' }
        $tcp.EndConnect($ar)
        $tcp.ReceiveTimeout = $TimeoutMs; $tcp.SendTimeout = $TimeoutMs
        $st = @{ Seen = $false; Errors = 0 }
        $cb = [Net.Security.RemoteCertificateValidationCallback]{ param($snd, $cert, $chain, $errors) $st.Seen = $true; $st.Errors = [int]$errors; $true }.GetNewClosure()
        $ssl = New-Object Net.Security.SslStream($tcp.GetStream(), $false, $cb)
        try { $ssl.AuthenticateAsClient($HostName, $null, [Security.Authentication.SslProtocols]::Tls12, $false) } catch { }
        finally { $ssl.Dispose() }
        if (-not $st.Seen) { return 'fail' }
        if ($st.Errors -eq 0) { return 'valid' }
        return 'invalid'
    } catch { return 'fail' } finally { $tcp.Close() }
}

# Does the provider's DNS lie? $Answers: Domain, Sys (system resolver), Doh (DNS-over-HTTPS).
#  - only private addresses: a lie;
#  - one address for unrelated services (Discord, YouTube and Instagram never share one): the block page;
#  - nothing in common with DoH: CDNs answer differently by region, so the server is asked for a certificate
#    for the name: a wrong one is a block page; no answer while the DoH address answers - that address is
#    useless too. If neither answers (the site itself is blocked), it stays undecided.
function Get-ZDnsVerdicts($Answers, [scriptblock]$TlsCheck = { param($Ip, $HostName) Test-ZTlsName $Ip $HostName }) {
    $owners = @{}
    foreach ($a in @($Answers)) {
        foreach ($ip in @(@($a.Sys) | Select-Object -Unique)) { if (-not $owners.ContainsKey($ip)) { $owners[$ip] = @() }; $owners[$ip] += $a.Domain }
    }
    foreach ($a in @($Answers)) {
        $sys = @($a.Sys); $doh = @($a.Doh)
        $state = 'ok'; $bad = $false
        $shared = @($sys | Where-Object { @($owners[$_] | Select-Object -Unique).Count -gt 1 })
        if ($sys.Count -eq 0) { $state = 'нет ответа'; $bad = ($doh.Count -gt 0) }
        elseif (@($sys | Where-Object { $_ -match $ZBogon }).Count -eq $sys.Count) { $state = "подменён ($($sys[0]))"; $bad = $true }
        elseif ($shared.Count) { $state = "подменён: $($shared[0]) — один адрес на разные сайты (страница блокировки)"; $bad = $true }
        elseif ($doh.Count -and -not @($sys | Where-Object { $doh -contains $_ }).Count) {
            $v = & $TlsCheck $sys[0] $a.Domain
            if ($v -eq 'invalid') { $state = "подменён: $($sys[0]) показывает чужой сертификат"; $bad = $true }
            elseif ($v -ne 'valid') {
                if ((& $TlsCheck $doh[0] $a.Domain) -eq 'valid') { $state = "подменён: $($sys[0]) не отвечает, а адрес из DoH ($($doh[0])) работает"; $bad = $true }
                else { $state = "не совпадает с DoH ($($sys[0])), проверить не удалось" }
            }
        }
        [pscustomobject]@{ Domain = $a.Domain; State = $state; Bad = $bad; Doh = ($doh.Count -gt 0) }
    }
}

# ------------------------------------------------------------------ main loop
# Sync: synchronized hashtable for progress (Total, Done, Current, Results, Cancel, Log)
function Invoke-AutoTune {
    param(
        [ValidateSet('all', 'params')] [string]$Mode = 'all',
        [string]$BaseName = '',
        [string[]]$Groups = @('discord', 'youtube', 'general'),
        [int]$Timeout = 5,
        $Sync = $null
    )
    if (-not $Sync) { $Sync = [hashtable]::Synchronized(@{}) }
    $Sync.Results = [System.Collections.ArrayList]::Synchronized((New-Object System.Collections.ArrayList))
    $Sync.Notes = [System.Collections.ArrayList]::Synchronized((New-Object System.Collections.ArrayList))
    $Sync.Done = 0; $Sync.Cancel = $false; $Sync.Current = 'подготовка'
    $note = { param($m) [void]$Sync.Notes.Add($m) }

    if (-not (Get-Command curl.exe -ErrorAction SilentlyContinue)) { throw 'Не найден curl.exe (есть в Windows 10 1803+)' }
    $targets = Get-TuneTargets $Groups
    if ($targets.Count -eq 0) { throw 'Нет целей для проверки' }

    # candidates
    $cands = New-Object System.Collections.ArrayList
    if ($Mode -eq 'all') {
        $bats = Get-ChildItem -LiteralPath $ZRoot -Filter '*.bat' -File | Where-Object { $_.Name -notlike 'service*' } |
            Sort-Object { [regex]::Replace($_.BaseName, '\d+', { $args[0].Value.PadLeft(8, '0') }) }
        foreach ($b in $bats) { [void]$cands.Add([pscustomobject]@{ Label = $b.BaseName; Text = [IO.File]::ReadAllText($b.FullName); Dim = 'file'; Value = $b.BaseName }) }
    } else {
        $basePath = Join-Path $ZRoot ($BaseName + '.bat')
        if (-not (Test-Path -LiteralPath $basePath)) { throw "Не найдена стратегия $BaseName" }
        foreach ($v in (New-TuneVariants $basePath)) { [void]$cands.Add($v) }
    }
    $Sync.Total = $cands.Count + 1 + [Math]::Min($ZRecheckTop, $cands.Count) * $ZRecheckRuns
    if ($Mode -eq 'params') { $Sync.Total++ }

    # pause the service if it runs (strategy .bat files refuse to start next to it)
    $svc = Get-Service -Name zapret -ErrorAction SilentlyContinue
    $svcWasRunning = $svc -and $svc.Status -eq 'Running'
    if ($svcWasRunning) { & $note 'Служба zapret приостановлена на время подбора'; Stop-Service -Name zapret -Force -ErrorAction SilentlyContinue; Start-Sleep 1 }
    Stop-ZWinws

    $started = Get-Date
    $baseline = $null
    try {
        $Sync.Current = 'без обхода'
        $baseline = Measure-Checks 'без обхода' (Invoke-TargetChecks $targets $Timeout) $true
        $Sync.Baseline = $baseline
        $Sync.Done = 1

        foreach ($c in $cands) {
            if ($Sync.Cancel) { break }
            $Sync.Current = $c.Label
            $r = Invoke-StrategyProbe $c.Label $c.Text $targets $Timeout
            $r | Add-Member -NotePropertyName Text -NotePropertyValue $c.Text
            $r | Add-Member -NotePropertyName Dim -NotePropertyValue $c.Dim
            $r | Add-Member -NotePropertyName Value -NotePropertyValue $c.Value
            [void]$Sync.Results.Add($r)
            $Sync.Done++
        }

        if ($Mode -eq 'params' -and -not $Sync.Cancel) {
            $baseRes = $Sync.Results | Where-Object { $_.Dim -eq 'база' } | Select-Object -First 1
            $winners = @()
            foreach ($dim in @('seqovl', 'repeats', 'blob', 'pos')) {
                $best = Sort-TuneResults @($Sync.Results | Where-Object { $_.Dim -eq $dim }) | Select-Object -First 1
                if ($best -and $baseRes -and ($best.Ok -gt $baseRes.Ok -or ($best.Ok -eq $baseRes.Ok -and $best.Ms -gt 0 -and $best.Ms -lt $baseRes.Ms * 0.85))) { $winners += $best }
            }
            if ($winners.Count -ge 2) {
                $combo = New-ComboVariant (Join-Path $ZRoot ($BaseName + '.bat')) $winners
                $Sync.Current = $combo.Label
                $r = Invoke-StrategyProbe $combo.Label $combo.Text $targets $Timeout
                $r | Add-Member -NotePropertyName Text -NotePropertyValue $combo.Text
                $r | Add-Member -NotePropertyName Dim -NotePropertyValue 'combo'
                $r | Add-Member -NotePropertyName Value -NotePropertyValue ''
                [void]$Sync.Results.Add($r)
            }
            $Sync.Done++
        }

        # the leaders once more: one lucky or unlucky run must not pick the winner
        if (-not $Sync.Cancel) {
            $top = @(Sort-TuneResults @($Sync.Results) | Where-Object { $_.Ok -gt 0 } | Select-Object -First $ZRecheckTop)
            if ($top.Count -ge 2) {
                $i = 0
                foreach ($r in $top) {
                    $i++
                    $runs = New-Object System.Collections.ArrayList
                    foreach ($x in @($r.RunData)) { [void]$runs.Add($x) }
                    for ($n = 1; $n -le $ZRecheckRuns -and -not $Sync.Cancel; $n++) {
                        $Sync.Current = "перепроверка $i/$($top.Count): $($r.Label)"
                        [void]$runs.Add((Invoke-StrategyRun $r.Text $targets $Timeout))
                        $Sync.Done++
                    }
                    $m = Measure-Runs $r.Label $runs
                    foreach ($prop in @('Text', 'Dim', 'Value')) { $m | Add-Member -NotePropertyName $prop -NotePropertyValue $r.$prop }
                    for ($k = 0; $k -lt $Sync.Results.Count; $k++) {
                        if ([object]::ReferenceEquals($Sync.Results[$k], $r)) { $Sync.Results[$k] = $m; break }
                    }
                }
                & $note "Лучшие $($top.Count) варианта проверены ещё по $ZRecheckRuns раза: засчитаны проверки, прошедшие в большинстве прогонов"
            }
        }
        $Sync.Done = $Sync.Total
    } finally {
        Stop-ZWinws
        Remove-StrategyRunCopies
        if ($svcWasRunning) { Start-Service -Name zapret -ErrorAction SilentlyContinue; & $note 'Служба zapret снова запущена' }
    }

    $sorted = Sort-TuneResults @($Sync.Results)
    $report = Write-TuneReport $Mode $BaseName $targets $baseline $sorted @($Sync.Results | Where-Object { -not $_.Started }) $started
    [pscustomobject]@{
        Mode = $Mode; Base = $BaseName; Baseline = $baseline; Sorted = $sorted; Best = ($sorted | Select-Object -First 1)
        Report = $report; Cancelled = [bool]$Sync.Cancel; ServiceRestored = [bool]$svcWasRunning
    }
}

function Write-TuneReport($Mode, $BaseName, $Targets, $Baseline, $Sorted, $Failed, $Started) {
    if (-not (Test-Path -LiteralPath $ZLogs)) { New-Item -ItemType Directory -Path $ZLogs -Force | Out-Null }
    $file = Join-Path $ZLogs ('autotune-' + (Get-Date -Format 'yyyy-MM-dd_HH-mm-ss') + '.txt')
    $L = New-Object System.Collections.Generic.List[string]
    $L.Add('=== ZARPETP3R AUTOTUNE ===')
    $L.Add("Режим      : $Mode $BaseName")
    $L.Add("Начало     : $($Started.ToString('yyyy-MM-dd HH:mm:ss'))  (длительность $([int]((Get-Date) - $Started).TotalSeconds) с)")
    $L.Add("Цели       : " + (($Targets | ForEach-Object { $_.Name }) -join ', '))
    $L.Add("Проверка   : первые 64 КБ каждой страницы по TLS 1.2 и 1.3 (ловит «заморозку» после 16–20 КБ); затем страница YouTube целиком отдельно — замер скорости (медленнее $ZSlowKBps КБ/с — провал)")
    $L.Add("Перепроверка: лучшие $ZRecheckTop — ещё по $ZRecheckRuns раза, засчитано то, что прошло в большинстве прогонов; пинг и скорость — медианы")
    $L.Add("Не проверяется: $ZTcpOnlyNote")
    if ($Baseline) {
        $L.Add("Без обхода : $($Baseline.Ok)/$($Baseline.Total)  $(Format-Speed $Baseline.Kbps)")
        if ($Baseline.Failed.Count) { $L.Add('             не открылись: ' + ($Baseline.Failed -join ', ')) }
    }
    $L.Add('')
    $L.Add('Место  Успешно  Пинг    Скорость    Прогонов  Вариант')
    $i = 0
    foreach ($r in $Sorted) {
        $i++
        $runs = 1; if ($r.PSObject.Properties['Runs']) { $runs = $r.Runs }
        $L.Add(('{0,4}   {1,3}/{2,-3}  {3,6}  {4,-10}  {5,4}      {6}' -f $i, $r.Ok, $r.Total, ("$($r.Ms)ms"), (Format-Speed $r.Kbps), $runs, $r.Label))
        if ($r.Failed.Count) { $L.Add('              не открылись: ' + ($r.Failed -join ', ')) }
        if ($r.PSObject.Properties['Unstable'] -and @($r.Unstable).Count) { $L.Add('              нестабильно: ' + ($r.Unstable -join ', ')) }
    }
    foreach ($f in $Failed) { $L.Add("   --   не запустилась: $($f.Label)") }
    if ($Sorted.Count) { $L.Add(''); $L.Add('Лучший вариант: ' + $Sorted[0].Label) }
    if ($Mode -eq 'params' -and $Sorted.Count) {
        $L.Add(''); $L.Add('--- desync лучшего варианта ---')
        foreach ($line in ($Sorted[0].Text -split "`r?`n")) { if ($line -match '^--name=|^--lua-desync=') { $L.Add($line.TrimEnd(' ', '^')) } }
    }
    [IO.File]::WriteAllLines($file, $L, (New-Object System.Text.UTF8Encoding($true)))
    return $file
}

# ------------------------------------------------------------------ console entry point
if ($Console) {
    $ErrorActionPreference = 'Stop'
    try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch { }
    $principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
    if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        Write-Host 'Нужны права администратора (запускайте из service.bat).' -ForegroundColor Red; Read-Host 'Enter — выход'; exit 1
    }
    Write-Host ''
    Write-Host '  ZARPETP3R // АВТОПОДБОР СТРАТЕГИИ' -ForegroundColor Red
    Write-Host '  ---------------------------------' -ForegroundColor DarkGray
    $mode = 'all'
    if ($Base) { $mode = 'params' }
    else {
        Write-Host '  1. Проверить все стратегии и найти лучшую'
        Write-Host '  2. Подобрать параметры для одной стратегии'
        $c = Read-Host '  Выбор (1-2, по умолчанию 1)'
        if ($c -eq '2') {
            $mode = 'params'
            $bats = @(Get-ChildItem -LiteralPath $ZRoot -Filter '*.bat' -File | Where-Object { $_.Name -notlike 'service*' } |
                Sort-Object { [regex]::Replace($_.BaseName, '\d+', { $args[0].Value.PadLeft(8, '0') }) })
            for ($i = 0; $i -lt $bats.Count; $i++) { Write-Host ('  {0,2}. {1}' -f ($i + 1), $bats[$i].BaseName) }
            $n = [int](Read-Host '  Номер базовой стратегии')
            if ($n -lt 1 -or $n -gt $bats.Count) { Write-Host '  Неверный номер' -ForegroundColor Red; exit 1 }
            $Base = $bats[$n - 1].BaseName
        }
    }
    $groups = @('discord', 'youtube', 'general')
    $userList = Join-Path $ZRoot 'lists\list-general-user.txt'
    if (Test-Path -LiteralPath $userList) {
        foreach ($m in [regex]::Matches([IO.File]::ReadAllText($userList), '# >>> ZarpetP3R preset: (\S+)')) { $groups += ('preset:' + $m.Groups[1].Value) }
    }
    $sync = [hashtable]::Synchronized(@{})
    Write-Host "  Цели: $($groups -join ', ')" -ForegroundColor DarkGray
    Write-Host '  Это займёт несколько минут. Не закрывайте окно.' -ForegroundColor Yellow
    Write-Host ''
    $job = [powershell]::Create().AddScript('param($p, $m, $b, $g, $t, $s) . $p; Invoke-AutoTune -Mode $m -BaseName $b -Groups $g -Timeout $t -Sync $s')
    $null = $job.AddArgument($PSCommandPath).AddArgument($mode).AddArgument($Base).AddArgument($groups).AddArgument($Timeout).AddArgument($sync)
    $h = $job.BeginInvoke()
    $shown = 0; $notesShown = 0
    while (-not $h.IsCompleted) {
        Start-Sleep -Milliseconds 300
        if ($sync.Notes) { while ($notesShown -lt $sync.Notes.Count) { Write-Host "  [i] $($sync.Notes[$notesShown])" -ForegroundColor DarkGray; $notesShown++ } }
        if ($sync.Results) {
            while ($shown -lt $sync.Results.Count) {
                $r = $sync.Results[$shown]; $shown++
                if (-not $r.Started) { Write-Host ('  [{0}/{1}] {2,-40} НЕ ЗАПУСТИЛАСЬ' -f $sync.Done, $sync.Total, $r.Label) -ForegroundColor Red }
                else {
                    $color = 'Yellow'; if ($r.Ok -eq $r.Total) { $color = 'Green' } elseif ($r.Ok -lt $r.Total / 2) { $color = 'Red' }
                    Write-Host ('  [{0}/{1}] {2,-40} {3,3}/{4} {5,6}ms  {6}' -f $sync.Done, $sync.Total, $r.Label, $r.Ok, $r.Total, $r.Ms, (Format-Speed $r.Kbps)) -ForegroundColor $color
                }
            }
        }
    }
    try { $res = $job.EndInvoke($h) | Select-Object -Last 1 } catch { Write-Host "  Ошибка: $($_.Exception.Message)" -ForegroundColor Red; Read-Host '  Enter — выход'; exit 1 }
    foreach ($e in $job.Streams.Error) { Write-Host "  $e" -ForegroundColor Red }
    if (-not $res -or -not $res.Best) { Write-Host '  Ни одна стратегия не запустилась.' -ForegroundColor Red; Read-Host '  Enter — выход'; exit 1 }
    Write-Host ''
    if ($res.Baseline) { Write-Host "  Без обхода открылось: $($res.Baseline.Ok)/$($res.Baseline.Total)" -ForegroundColor DarkGray }
    $sp = Format-Speed $res.Best.Kbps; if ($sp) { $sp = ", YouTube $sp" }
    Write-Host "  ЛУЧШАЯ: $($res.Best.Label)  ($($res.Best.Ok)/$($res.Best.Total), $($res.Best.Ms) ms$sp)" -ForegroundColor Green
    if (@($res.Best.Failed).Count) { Write-Host ('  Не открылись: ' + ($res.Best.Failed -join ', ')) -ForegroundColor Yellow }
    Write-Host "  Отчёт: $($res.Report)" -ForegroundColor DarkGray
    Write-Host "  $ZTcpOnlyNote" -ForegroundColor Yellow
    Write-Host ''
    $name = $res.Best.Label
    if ($mode -eq 'params') {
        $ans = Read-Host '  Сохранить лучший вариант как свою стратегию? (Y/N)'
        if ($ans -match '^[YyДд]') {
            $nick = Read-Host '  Название (латиница/цифры, например MY1)'
            if ($nick -notmatch '^[A-Za-z0-9 _-]{1,24}$') { $nick = (Get-Date -Format 'MMdd-HHmm') }
            $name = "general (CUSTOM $nick)"
            [IO.File]::WriteAllText((Join-Path $ZRoot "$name.bat"), $res.Best.Text, [Text.Encoding]::ASCII)
            Write-Host "  Сохранено: $name.bat" -ForegroundColor Green
        } else { Read-Host '  Enter — выход'; exit 0 }
    }
    $ans = Read-Host "  Установить «$name» как службу? (Y/N)"
    if ($ans -match '^[YyДд]') {
        & cmd.exe /d /s /c ('""' + (Join-Path $ZRoot 'service.bat') + '" gui_install "' + $name + '.bat""')
    }
    Read-Host '  Enter — выход'
}
