# Which network we are on and whether a VPN is active.
#   Library:  . utils\netinfo.ps1                       (Get-NetIdentity)
#   Process:  powershell -File utils\netinfo.ps1 -Detect -Procs "xray,sing-box"   (base64 of UTF-8 JSON)
param([switch]$Detect, [string]$Procs = '')

function Get-NetIdentity {
    try {
        $best = $null
        foreach ($rt in @(Get-NetRoute -DestinationPrefix '0.0.0.0/0' -AddressFamily IPv4 -ErrorAction Stop)) {
            $gw = [string]$rt.NextHop
            if (-not $gw -or $gw -eq '0.0.0.0') { continue }
            $a = Get-NetAdapter -InterfaceIndex $rt.ifIndex -ErrorAction SilentlyContinue
            if (-not $a -or $a.Status -ne 'Up' -or -not $a.HardwareInterface) { continue }
            $ipi = Get-NetIPInterface -InterfaceIndex $rt.ifIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue
            $m = [int]$rt.RouteMetric; if ($ipi) { $m += [int]$ipi.InterfaceMetric }
            if (-not $best -or $m -lt $best.M) { $best = @{ M = $m; Gw = $gw; If = [int]$rt.ifIndex; A = $a; Mtu = $(if ($ipi) { [int]$ipi.NlMtu } else { 0 }) } }
        }
        if (-not $best) { return $null }
        $mac = ''
        $nb = @(Get-NetNeighbor -IPAddress $best.Gw -ErrorAction SilentlyContinue)[0]
        if ($nb -and $nb.LinkLayerAddress -and $nb.LinkLayerAddress -notmatch '^(00-){5}00$|^(FF-){5}FF$') { $mac = ([string]$nb.LinkLayerAddress).ToUpper() }
        $name = ''
        $pr = @(Get-NetConnectionProfile -InterfaceIndex $best.If -ErrorAction SilentlyContinue)[0]
        if ($pr) { $name = [string]$pr.Name }
        $desc = "$($best.A.PhysicalMediaType) $($best.A.InterfaceDescription)"
        $type = 'Ethernet'
        if ($desc -match '(?i)802\.11|wireless|wi-?fi|wlan') { $type = 'Wi-Fi' }
        elseif ($desc -match '(?i)rndis|remote ndis|mobile|wwan|modem') { $type = 'модем' }
        $key = if ($mac) { 'mac:' + $mac } else { 'gw:' + $best.Gw + '|' + $name }
        [pscustomobject]@{ Key = $key; Gateway = $best.Gw; Mac = $mac; Name = $name; Type = $type; Mtu = $best.Mtu; IfIndex = $best.If }
    } catch { $null }
}

if (-not $Detect) { return }

# virtual adapters that hold a default route but are not VPNs
$IgnoreRx = '(?i)Hyper-V|vEthernet|VirtualBox|VMware|Loopback|Npcap|PPPoE|Bluetooth|Docker|WSL'
$hits = @()
try {
    $routes = @(Get-NetRoute -AddressFamily IPv4 -ErrorAction Stop |
        Where-Object { $_.DestinationPrefix -in @('0.0.0.0/0', '0.0.0.0/1', '128.0.0.0/1') })
    $idx = @($routes | ForEach-Object { $_.InterfaceIndex } | Sort-Object -Unique)
    foreach ($a in @(Get-NetAdapter -IncludeHidden -ErrorAction Stop)) {
        if ($a.Status -ne 'Up' -or $idx -notcontains $a.ifIndex) { continue }
        if ($a.HardwareInterface) { continue }                       # the real network card
        if (("$($a.Name) $($a.InterfaceDescription)") -match $IgnoreRx) { continue }
        $hits += [string]$a.Name
    }
} catch { }
foreach ($p in $Procs.Split(',')) {
    if ($p -and (Get-Process -Name $p -ErrorAction SilentlyContinue)) { $hits += "$p.exe" }
}
$json = ConvertTo-Json -InputObject ([pscustomobject]@{ Hits = @($hits); Net = (Get-NetIdentity) }) -Depth 4 -Compress
[Console]::Out.Write([Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($json)))
