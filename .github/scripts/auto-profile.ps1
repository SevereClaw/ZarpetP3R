# Our "Auto TLS" profile in the upstream strategies: -Remove gives the upstream text back
# (so that a sync can merge), without it the profile is rebuilt from the current "Domain TLS".
param([switch]$Remove)
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
. (Join-Path $repo 'utils/autotune.ps1')
foreach ($f in @(Get-ChildItem -LiteralPath $repo -Filter 'general*.bat' -File)) {
    $s = Read-Strategy $f.FullName
    if ($Remove) { $null = Remove-AutoProfile $s }
    elseif (-not (Add-AutoProfile $s)) { Write-Output "$($f.Name): no Domain TLS / GameFilter TCP, skipped"; continue }
    $text = Get-StrategyText $s
    if ($text -ne [IO.File]::ReadAllText($f.FullName)) { [IO.File]::WriteAllText($f.FullName, $text, [Text.Encoding]::ASCII) }
}
