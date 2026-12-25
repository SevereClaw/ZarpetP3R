# Memory of the GUI while it sits in the tray (GitHub Actions, Windows PowerShell 5.1, admin):
#   powershell -NoProfile -ExecutionPolicy Bypass -File tests\memory-ci.ps1 [-Seconds 90] [-MaxWorkingSetMB 0] [-MaxPrivateMB 0]
# Runs a copy of the program with updates off, prints samples, fails above the limits (0 = no limit).
param([int]$Seconds = 90, [int]$MaxWorkingSetMB = 0, [int]$MaxPrivateMB = 0)

$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent $PSScriptRoot
$Copy = Join-Path ([IO.Path]::GetTempPath()) ('zp3r-mem-' + [guid]::NewGuid().ToString('N'))
$null = New-Item -ItemType Directory -Path $Copy
foreach ($d in 'bin', 'lists', 'lua', 'utils') { Copy-Item -LiteralPath (Join-Path $Root $d) -Destination $Copy -Recurse }
Copy-Item -Path (Join-Path $Root '*.bat') -Destination $Copy
$null = New-Item -ItemType Directory -Path (Join-Path $Copy '.git')   # "a git working copy": folder permissions stay as they are
Remove-Item -LiteralPath (Join-Path $Copy 'utils\check_updates.enabled') -Force -ErrorAction SilentlyContinue

$Seconds = 50
$env:ZP3R_MEM = Join-Path $env:TEMP 'mm.txt'
foreach ($v in @(@{}, @{ COMPlus_GCgen0size = '1000000' }, @{ COMPlus_GCgen0size = '800000'; COMPlus_gcConcurrent = '0' })) {
foreach ($k in 'COMPlus_GCgen0size', 'COMPlus_gcConcurrent') { [Environment]::SetEnvironmentVariable($k, $v[$k]) }
Write-Output ('### ' + (($v.Keys | % { "$_=$($v[$_])" }) -join ' '))
$gui = Join-Path $Copy 'utils\zapret-gui.ps1'
$p = Start-Process powershell.exe -PassThru -ArgumentList ('-NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File "' + $gui + '" -Tray')
$null = $p.Handle
$fail = $null
$ws = 0; $priv = 0
try {
    $t0 = Get-Date
    while (((Get-Date) - $t0).TotalSeconds -lt $Seconds) {
        Start-Sleep -Seconds 10
        $p.Refresh()
        if ($p.HasExited) { $fail = "the GUI exited with code $($p.ExitCode)"; break }
        $ws = [Math]::Round($p.WorkingSet64 / 1MB); $priv = [Math]::Round($p.PrivateMemorySize64 / 1MB)
        $own = [Math]::Round((Get-CimInstance Win32_PerfFormattedData_PerfProc_Process -Filter "IDProcess = $($p.Id)").WorkingSetPrivate / 1MB)
        Write-Output ('{0,4:N0} s  working set {1} MB, task manager {2} MB, private {3} MB, cpu {4:N1} s' -f ((Get-Date) - $t0).TotalSeconds, $ws, $own, $priv, $p.TotalProcessorTime.TotalSeconds)
    }
} finally {
    if (-not $p.HasExited) { $p.Kill(); $null = $p.WaitForExit(5000) }
    Get-ChildItem -LiteralPath (Join-Path $Copy 'utils\logs') -Filter 'nothing' -File -ErrorAction SilentlyContinue | ForEach-Object { Get-Content -LiteralPath $_.FullName -Encoding UTF8 }
    Get-Content $env:ZP3R_MEM; Remove-Item $env:ZP3R_MEM
}
}
if (-not $fail -and $MaxWorkingSetMB -and $ws -gt $MaxWorkingSetMB) { $fail = "working set $ws MB is above $MaxWorkingSetMB MB" }
if (-not $fail -and $MaxPrivateMB -and $priv -gt $MaxPrivateMB) { $fail = "private memory $priv MB is above $MaxPrivateMB MB" }
if ($fail) { Write-Output "::error title=GUI memory::$fail"; exit 1 }
exit 0
