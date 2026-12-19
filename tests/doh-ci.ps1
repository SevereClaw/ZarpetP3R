# Turns encrypted DNS on and back off on the CI machine and checks that every setting returns.
# Changes system DNS: runs only inside GitHub Actions.
param([string]$Root = (Split-Path -Parent $PSScriptRoot))
$ErrorActionPreference = 'Stop'
if (-not $env:GITHUB_ACTIONS) { Write-Host 'Только для GitHub Actions: меняет системный DNS.'; exit 0 }
. (Join-Path $Root 'utils\doh.ps1')
if (-not (Test-ZDohSupported)) { Write-Host "skip: нет DoH в этой Windows ($([Environment]::OSVersion.Version))"; exit 0 }

function Snap {
    $o = [ordered]@{}
    foreach ($a in @(Get-ZDohAdapters)) {
        $o[[string]$a.Name] = ((Get-DnsClientServerAddress -InterfaceIndex $a.ifIndex -ErrorAction SilentlyContinue | ForEach-Object { $_.ServerAddresses }) -join ',')
    }
    $auto = $null; try { $auto = (Get-ItemProperty -LiteralPath $ZDohCacheKey -Name EnableAutoDoh -ErrorAction Stop).EnableAutoDoh } catch { }
    $o['EnableAutoDoh'] = "$auto"
    $o['templates'] = ((Get-DnsClientDohServerAddress -ErrorAction SilentlyContinue | Sort-Object ServerAddress | ForEach-Object { "$($_.ServerAddress)=$($_.DohTemplate)/$($_.AllowFallbackToUdp)/$($_.AutoUpgrade)" }) -join ';')
    [pscustomobject]$o | ConvertTo-Json -Compress
}
$fail = 0
function Need([bool]$c, [string]$what) { if ($c) { Write-Host "  ok    $what" } else { Write-Host "  FAIL  $what"; Write-Host "::error title=DoH::$what"; $script:fail++ } }

$backup = Join-Path ([IO.Path]::GetTempPath()) 'zp3r-doh-ci.json'
Remove-Item -LiteralPath $backup -Force -ErrorAction SilentlyContinue
$before = Snap
Write-Host "до:    $before"
foreach ($k in $ZDohProviders.Keys) { $t = Test-ZDohServer $ZDohProviders[$k].V4[0]; Write-Host ("  {0}: {1} {2} мс {3}" -f $k, $t.Ok, $t.Ms, $t.Error) }

$r = Enable-ZDoh 'auto' $backup
$r.Log | ForEach-Object { Write-Host "  | $_" }
Need $r.Ok ("включение: " + $r.Error)
if ($r.Ok) {
    $mid = Snap
    Write-Host "после: $mid"
    $st = Get-ZDohState $backup
    Need ([bool]$st) 'резервная копия записана'
    $p = @($ZDohProviders.Values | Where-Object { $_.Name -eq $r.Provider })[0]
    $a = @(Get-ZDohAdapters)[0]
    $srv = @(Get-DnsClientServerAddress -InterfaceIndex $a.ifIndex -AddressFamily IPv4 | ForEach-Object { $_.ServerAddresses })
    Need ($srv -contains $p.V4[0]) "DNS адаптера — $($p.V4[0]) (сейчас: $($srv -join ','))"
    Need ((Get-ItemProperty -LiteralPath $ZDohCacheKey -Name EnableAutoDoh).EnableAutoDoh -eq 2) 'EnableAutoDoh = 2'
    $tpl = Get-DnsClientDohServerAddress -ServerAddress $p.V4[0]
    Need ($tpl.DohTemplate -eq $p.Tpl -and -not $tpl.AllowFallbackToUdp) "шаблон DoH $($tpl.DohTemplate), без UDP"
    Need ((Test-ZResolve @('github.com', 'discord.com')) -eq '') 'имена разрешаются'
}
$rr = Restore-ZDoh $backup
$rr.Log | ForEach-Object { Write-Host "  | $_" }
Need $rr.Ok ('возврат: ' + $rr.Error)
$after = Snap
Write-Host "потом: $after"
Need ($after -eq $before) 'все настройки DNS вернулись как были'
Need (-not (Test-Path -LiteralPath $backup)) 'резервная копия удалена'
Need ((Test-ZResolve @('github.com')) -eq '') 'имена разрешаются после возврата'
if ($fail) { exit 1 }
exit 0
