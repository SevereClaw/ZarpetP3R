# ZarpetP3R: encrypted DNS (DNS-over-HTTPS) for Windows 11 / Server 2022.
# Dot-source it: defines Test-ZDohServer, Enable-ZDoh, Restore-ZDoh, Get-ZDohState.
# Everything that is changed is written to the backup file first, so Restore-ZDoh puts it back.

$ZDohProviders = [ordered]@{
    cloudflare = @{ Name = 'Cloudflare'; V4 = @('1.1.1.1', '1.0.0.1'); V6 = @('2606:4700:4700::1111', '2606:4700:4700::1001'); Tpl = 'https://cloudflare-dns.com/dns-query' }
    google     = @{ Name = 'Google'; V4 = @('8.8.8.8', '8.8.4.4'); V6 = @('2001:4860:4860::8888', '2001:4860:4860::8844'); Tpl = 'https://dns.google/dns-query' }
    quad9      = @{ Name = 'Quad9'; V4 = @('9.9.9.9', '149.112.112.112'); V6 = @('2620:fe::fe', '2620:fe::9'); Tpl = 'https://dns.quad9.net/dns-query' }
}
$ZDohBogon = '^(0\.|127\.|10\.|192\.168\.|172\.(1[6-9]|2\d|3[01])\.|169\.254\.)'
$ZDohCacheKey = 'HKLM:\SYSTEM\CurrentControlSet\Services\Dnscache\Parameters'
$ZDohIfKey = 'HKLM:\SYSTEM\CurrentControlSet\Services\Dnscache\InterfaceSpecificParameters'

function Test-ZDohSupported {
    if (-not (Get-Command Add-DnsClientDohServerAddress -ErrorAction SilentlyContinue)) { return $false }
    return ([Environment]::OSVersion.Version.Build -ge 20348)
}

# RFC 8484 query for an A record, straight to the resolver's IP (does not depend on the current DNS)
function Test-ZDohServer([string]$ip, [string]$domain = 'discord.com', [int]$timeoutMs = 4000) {
    $q = New-Object System.Collections.Generic.List[byte]
    $q.AddRange([byte[]](0, 0, 1, 0, 0, 1, 0, 0, 0, 0, 0, 0))
    foreach ($label in $domain.Split('.')) { $b = [Text.Encoding]::ASCII.GetBytes($label); $q.Add([byte]$b.Length); $q.AddRange($b) }
    $q.AddRange([byte[]](0, 0, 1, 0, 1))
    $dns = [Convert]::ToBase64String($q.ToArray()).TrimEnd('=').Replace('+', '-').Replace('/', '_')
    $sw = [Diagnostics.Stopwatch]::StartNew()
    try {
        try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch { }
        $rq = [Net.HttpWebRequest]::Create('https://' + $ip + '/dns-query?dns=' + $dns)
        $rq.Accept = 'application/dns-message'; $rq.Proxy = $null; $rq.Timeout = $timeoutMs; $rq.ReadWriteTimeout = $timeoutMs
        $resp = $rq.GetResponse()
        $ms = New-Object IO.MemoryStream
        $resp.GetResponseStream().CopyTo($ms); $resp.Close()
        $a = $ms.ToArray()
        $ok = ($a.Length -ge 12) -and (($a[3] -band 0x0F) -eq 0) -and ((($a[6] * 256) + $a[7]) -gt 0)
        return [pscustomobject]@{ Ok = $ok; Ms = [int]$sw.ElapsedMilliseconds; Error = $(if ($ok) { '' } else { 'пустой ответ' }) }
    } catch {
        $we = $_.Exception.InnerException
        # an HTTP error status means TLS to the resolver went through: it is reachable, not blocked
        # (Quad9 answers 505 to HTTP/1.1, which is all .NET Framework speaks; Windows itself uses HTTP/2)
        if ($we -is [Net.WebException] -and $we.Status -eq [Net.WebExceptionStatus]::ProtocolError) {
            return [pscustomobject]@{ Ok = $true; Ms = [int]$sw.ElapsedMilliseconds; Error = '' }
        }
        $m = $_.Exception.Message; if ($we) { $m = $we.Message }
        return [pscustomobject]@{ Ok = $false; Ms = [int]$sw.ElapsedMilliseconds; Error = $m }
    }
}

# real network cards that are up and lead to the internet (have an IPv4 default gateway)
function Get-ZDohAdapters {
    $gw = @(Get-NetRoute -DestinationPrefix '0.0.0.0/0' -AddressFamily IPv4 -ErrorAction SilentlyContinue |
        Where-Object { $_.NextHop -and $_.NextHop -ne '0.0.0.0' } | ForEach-Object { [int]$_.ifIndex })
    @(Get-NetAdapter -ErrorAction SilentlyContinue | Where-Object { $_.Status -eq 'Up' -and $_.HardwareInterface -and ($gw -contains [int]$_.ifIndex) })
}

function Get-ZDohState([string]$backup) {
    if (-not (Test-Path -LiteralPath $backup)) { return $null }
    try { return ([IO.File]::ReadAllText($backup, [Text.Encoding]::UTF8) | ConvertFrom-Json) } catch { return $null }
}

function Test-ZResolve([string[]]$domains) {
    foreach ($d in $domains) {
        $ips = @()
        try { $ips = @([Net.Dns]::GetHostAddresses($d) | Where-Object { $_.AddressFamily -eq 'InterNetwork' } | ForEach-Object { $_.IPAddressToString }) } catch { }
        if ($ips.Count -eq 0 -or @($ips | Where-Object { $_ -notmatch $ZDohBogon }).Count -eq 0) { return "$d не разрешается" }
    }
    return ''
}

# $provider: auto | cloudflare | google | quad9.  Returns an object with Ok, Provider, Adapters, Log, Error.
function Enable-ZDoh([string]$provider, [string]$backup) {
    $log = New-Object System.Collections.Generic.List[string]
    $res = [ordered]@{ Ok = $false; Provider = ''; Adapters = @(); Log = $log; Error = '' }
    if (-not (Test-ZDohSupported)) { $res.Error = 'Системный DNS-over-HTTPS есть только в Windows 11. В Windows 10 включите его в браузере (Chrome/Edge/Firefox: Настройки → Безопасность → «Безопасный DNS»).'; return [pscustomobject]$res }

    # 1) which resolver answers over HTTPS from this network
    $cands = @($ZDohProviders.Keys); if ($provider -and $provider -ne 'auto') { $cands = @($provider) }
    $best = $null
    foreach ($k in $cands) {
        $p = $ZDohProviders[$k]
        $t = Test-ZDohServer $p.V4[0]
        if ($t.Ok) { $log.Add("$($p.Name): отвечает по HTTPS, $($t.Ms) мс") } else { $log.Add("$($p.Name): не отвечает ($($t.Error.Trim()))") }
        if ($t.Ok -and (-not $best -or $t.Ms -lt $best.Ms)) { $best = @{ Key = $k; Ms = $t.Ms } }
    }
    if (-not $best) { $res.Error = 'Ни один DNS-over-HTTPS не отвечает — провайдер блокирует и их. Ничего не менял.'; return [pscustomobject]$res }
    $p = $ZDohProviders[$best.Key]
    $res.Provider = $p.Name

    $adapters = @(Get-ZDohAdapters)
    if ($adapters.Count -eq 0) { $res.Error = 'Нет активного сетевого адаптера.'; return [pscustomobject]$res }

    # 2) backup (only the first time: switching providers keeps the original settings)
    $state = Get-ZDohState $backup
    if (-not $state) {
        $prev = $null
        try { $prev = (Get-ItemProperty -LiteralPath $ZDohCacheKey -Name EnableAutoDoh -ErrorAction Stop).EnableAutoDoh } catch { }
        $ifs = @()
        foreach ($a in $adapters) {
            $g = [string]$a.InterfaceGuid
            $v4 = ''; $v6 = ''
            try { $v4 = [string](Get-ItemProperty -LiteralPath "HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces\$g" -Name NameServer -ErrorAction Stop).NameServer } catch { }
            try { $v6 = [string](Get-ItemProperty -LiteralPath "HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip6\Parameters\Interfaces\$g" -Name NameServer -ErrorAction Stop).NameServer } catch { }
            $ifs += [pscustomobject]@{ Guid = $g; Alias = [string]$a.Name; Index = [int]$a.ifIndex; V4 = $v4; V6 = $v6 }
        }
        $servers = @()
        foreach ($s in @(Get-DnsClientDohServerAddress -ErrorAction SilentlyContinue)) {
            $servers += [pscustomobject]@{ Ip = [string]$s.ServerAddress; Tpl = [string]$s.DohTemplate; Fallback = [bool]$s.AllowFallbackToUdp; Auto = [bool]$s.AutoUpgrade }
        }
        $state = [pscustomobject]@{ Provider = ''; Date = ''; AutoDoh = $prev; Interfaces = $ifs; Servers = $servers; Keys = @() }
    }
    $state.Provider = $p.Name; $state.Date = (Get-Date).ToString('dd.MM.yyyy HH:mm')
    [IO.File]::WriteAllText($backup, (ConvertTo-Json -InputObject $state -Depth 5), (New-Object Text.UTF8Encoding($false)))

    try {
        # 3) the resolver's DoH template: encrypted only, no plain-UDP fallback
        foreach ($ip in @($p.V4 + $p.V6)) {
            if (Get-DnsClientDohServerAddress -ServerAddress $ip -ErrorAction SilentlyContinue) {
                Set-DnsClientDohServerAddress -ServerAddress $ip -DohTemplate $p.Tpl -AllowFallbackToUdp $false -AutoUpgrade $true -ErrorAction Stop | Out-Null
            } else {
                Add-DnsClientDohServerAddress -ServerAddress $ip -DohTemplate $p.Tpl -AllowFallbackToUdp $false -AutoUpgrade $true -ErrorAction Stop | Out-Null
            }
        }
        # 4) system-wide auto-upgrade to DoH, plus the per-adapter switch Windows 11 Settings uses
        if (-not (Test-Path -LiteralPath $ZDohCacheKey)) { New-Item -Path $ZDohCacheKey -Force | Out-Null }
        Set-ItemProperty -LiteralPath $ZDohCacheKey -Name EnableAutoDoh -Value 2 -Type DWord
        $keys = @($state.Keys | Where-Object { $_ })
        $names = @()
        foreach ($a in $adapters) {
            $g = [string]$a.InterfaceGuid
            foreach ($pair in @(@('Doh', $p.V4), @('Doh6', $p.V6))) {
                foreach ($ip in $pair[1]) {
                    $k = "$ZDohIfKey\$g\DohInterfaceSettings\$($pair[0])\$ip"
                    if (-not (Test-Path -LiteralPath $k)) { New-Item -Path $k -Force | Out-Null; $keys += $k }
                    New-ItemProperty -LiteralPath $k -Name DohFlags -Value 1 -PropertyType QWord -Force | Out-Null
                }
            }
            # 5) point the adapter at the resolver (IPv6 only where the adapter has it)
            $addr = @($p.V4)
            if ((Get-NetAdapterBinding -Name $a.Name -ComponentID ms_tcpip6 -ErrorAction SilentlyContinue).Enabled) { $addr += $p.V6 }
            Set-DnsClientServerAddress -InterfaceIndex $a.ifIndex -ServerAddresses $addr -ErrorAction Stop
            $names += [string]$a.Name
            if (-not @($state.Interfaces | Where-Object { $_.Guid -eq $g }).Count) {
                $state.Interfaces = @($state.Interfaces) + [pscustomobject]@{ Guid = $g; Alias = [string]$a.Name; Index = [int]$a.ifIndex; V4 = ''; V6 = '' }
            }
        }
        $state.Keys = $keys
        [IO.File]::WriteAllText($backup, (ConvertTo-Json -InputObject $state -Depth 5), (New-Object Text.UTF8Encoding($false)))
        $res.Adapters = $names
        Clear-DnsClientCache -ErrorAction SilentlyContinue

        # 6) make sure names still resolve; otherwise undo everything
        $bad = ''
        for ($i = 0; $i -lt 4; $i++) { Start-Sleep -Seconds 2; $bad = Test-ZResolve @('discord.com', 'www.youtube.com'); if (-not $bad) { break } }
        if ($bad) { throw "после включения $bad" }
        $res.Ok = $true
        $log.Add("Включён $($p.Name) (DNS-over-HTTPS) на: $($names -join ', ')")
    } catch {
        $res.Error = 'Не получилось: ' + $_.Exception.Message + '. Вернул как было.'
        $r = Restore-ZDoh $backup
        foreach ($l in $r.Log) { $log.Add($l) }
    }
    return [pscustomobject]$res
}

function Restore-ZDoh([string]$backup) {
    $log = New-Object System.Collections.Generic.List[string]
    $res = [ordered]@{ Ok = $false; Log = $log; Error = '' }
    $state = Get-ZDohState $backup
    if (-not $state) { $res.Error = 'Нечего возвращать: зашифрованный DNS включали не здесь.'; return [pscustomobject]$res }
    foreach ($i in @($state.Interfaces)) {
        $a = Get-NetAdapter -ErrorAction SilentlyContinue | Where-Object { [string]$_.InterfaceGuid -eq $i.Guid } | Select-Object -First 1
        if (-not $a) { continue }
        $addr = @(@(([string]$i.V4) -split '[,\s]+') + @(([string]$i.V6) -split '[,\s]+') | Where-Object { $_ })
        try {
            if ($addr.Count) { Set-DnsClientServerAddress -InterfaceIndex $a.ifIndex -ServerAddresses $addr -ErrorAction Stop; $log.Add("$($a.Name): DNS снова $($addr -join ', ')") }
            else { Set-DnsClientServerAddress -InterfaceIndex $a.ifIndex -ResetServerAddresses -ErrorAction Stop; $log.Add("$($a.Name): DNS снова от роутера (DHCP)") }
        } catch { $log.Add("$($a.Name): " + $_.Exception.Message) }
    }
    foreach ($k in @($state.Keys | Where-Object { $_ })) { Remove-Item -LiteralPath $k -Recurse -Force -ErrorAction SilentlyContinue }
    # DoH templates: put back what was there, drop what we added
    $was = @{}; foreach ($s in @($state.Servers)) { $was[[string]$s.Ip] = $s }
    foreach ($pv in $ZDohProviders.Values) {
        foreach ($ip in @($pv.V4 + $pv.V6)) {
            $cur = Get-DnsClientDohServerAddress -ServerAddress $ip -ErrorAction SilentlyContinue
            if (-not $cur) { continue }
            $o = $was[$ip]
            try {
                if ($o) { Set-DnsClientDohServerAddress -ServerAddress $ip -DohTemplate $o.Tpl -AllowFallbackToUdp $o.Fallback -AutoUpgrade $o.Auto -ErrorAction Stop | Out-Null }
                else { Remove-DnsClientDohServerAddress -ServerAddress $ip -ErrorAction Stop | Out-Null }
            } catch { }
        }
    }
    try {
        if ($null -eq $state.AutoDoh) { Remove-ItemProperty -LiteralPath $ZDohCacheKey -Name EnableAutoDoh -ErrorAction SilentlyContinue }
        else { Set-ItemProperty -LiteralPath $ZDohCacheKey -Name EnableAutoDoh -Value ([int]$state.AutoDoh) -Type DWord }
    } catch { }
    Clear-DnsClientCache -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $backup -Force -ErrorAction SilentlyContinue
    $res.Ok = $true
    return [pscustomobject]$res
}
