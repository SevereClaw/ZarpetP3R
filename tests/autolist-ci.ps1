# The auto list for real (GitHub Actions, Windows, admin): winws2 as a service and started by hand must
# notice a "blocked" site by itself and write it to lists\list-auto-user.txt. The sign of a block here is
# an HTTP redirect to another domain, the way providers show their stub page.
#   powershell -NoProfile -ExecutionPolicy Bypass -File tests\autolist-ci.ps1
$ErrorActionPreference = 'Continue'
$Root = Split-Path -Parent $PSScriptRoot
$List = Join-Path $Root 'lists\list-auto-user.txt'
$Mode = Join-Path $Root 'utils\autolist.txt'
$env:NO_UPDATE_CHECK = '1'
$Sites = [ordered]@{
    'httpbin.org'  = 'http://httpbin.org/redirect-to?url=http%3A%2F%2Fexample.com%2F'
    'httpbingo.org' = 'http://httpbingo.org/redirect-to?url=http%3A%2F%2Fexample.com%2F'
    'nghttp2.org'  = 'http://nghttp2.org/httpbin/redirect-to?url=http%3A%2F%2Fexample.com%2F'
}
$fail = 0
function Fail([string]$t) { $script:fail++; Write-Output "::error title=auto list::$t" }
function Read-List { if (Test-Path -LiteralPath $List) { @([IO.File]::ReadAllLines($List) | Where-Object { $_.Trim() }) } }
function Stop-All {
    & sc.exe stop zapret 2>&1 | Out-Null; & sc.exe delete zapret 2>&1 | Out-Null
    Get-Process -Name winws2 -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    Start-Sleep -Seconds 2
}
function Wait-Winws { for ($i = 0; $i -lt 40; $i++) { if (Get-Process -Name winws2 -ErrorAction SilentlyContinue) { Start-Sleep -Seconds 3; return $true }; Start-Sleep -Milliseconds 500 }; return $false }
function Visit {
    # returns the sites that did answer with a redirect, i.e. the ones winws2 has to notice
    foreach ($h in $Sites.Keys) {
        $codes = @(1..3 | ForEach-Object { & curl.exe -q -s -o NUL -m 10 -w '%{http_code}' $Sites[$h]; Start-Sleep -Milliseconds 300 })
        Write-Host "      $h -> $($codes -join ' ')"
        if (@($codes | Where-Object { $_ -eq '302' }).Count -ge 2) { $h }
    }
}
function Test-Launch([string]$how, [scriptblock]$start, [bool]$on) {
    Stop-All
    Remove-Item -LiteralPath $List -Force -ErrorAction SilentlyContinue
    [IO.File]::WriteAllText($Mode, $(if ($on) { "mode=on`r`n" } else { "mode=off`r`n" }))
    Write-Output "== $how, auto list $(if ($on) { 'on' } else { 'off' })"
    & $start
    if (-not (Wait-Winws)) { Fail "$how`: winws2 did not start"; return }
    $cmd = [string]@(Get-CimInstance Win32_Process -Filter "Name = 'winws2.exe'")[0].CommandLine
    if ($cmd -match 'AutoList') { Fail "$how`: a variable was left unexpanded" }
    if (($cmd -match '--hostlist-auto=') -ne $on) { Fail "$how`: --hostlist-auto in the command line: $($cmd -match '--hostlist-auto=')" }
    $seen = @(Visit)
    Start-Sleep -Seconds 1
    $got = @(Read-List)
    Write-Output "      list: $($got -join ', ')"
    if (-not (Get-Process -Name winws2 -ErrorAction SilentlyContinue)) { Fail "$how`: winws2 is gone" }
    if (-not $on) { if ($got.Count) { Fail "$how`: the list grows while it is off" }; return }
    if (-not $seen.Count) { Write-Output '      no site answered with a redirect: nothing to check'; return }
    $miss = @($seen | Where-Object { $got -notcontains $_ })
    if ($miss.Count) { Fail "$how`: not added: $($miss -join ', ')" }
    if ($got | Where-Object { $_ -match '^(www\.)?(github|microsoft)\.com$' }) { Fail "$how`: a working site was added" }
}
$service = { & cmd.exe /d /c ('""' + (Join-Path $Root 'service.bat') + '" gui_install "general.bat""') 2>&1 | Select-Object -Last 4 | ForEach-Object { "      $_" } }
$manual  = { Start-Process $env:ComSpec -ArgumentList ('/d /s /c ""' + (Join-Path $Root 'general.bat') + '""') -WorkingDirectory $Root -WindowStyle Hidden }
try {
    Test-Launch 'service' $service $true
    Test-Launch 'by hand' $manual $true
    Test-Launch 'service' $service $false
    Test-Launch 'by hand' $manual $false
} finally {
    Stop-All
    Remove-Item -LiteralPath $List, $Mode -Force -ErrorAction SilentlyContinue
}
if ($fail) { exit 1 }
exit 0
