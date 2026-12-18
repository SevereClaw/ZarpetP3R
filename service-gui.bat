@echo off
chcp 65001 > nul
:: ZAPRET // P5R-style GUI launcher
cd /d "%~dp0"

if not exist "%~dp0bin\winws2.exe" (
    echo Extract the whole archive first: bin\winws2.exe was not found.
    pause
    exit /b 1
)
where powershell >nul 2>&1 || (
    echo PowerShell was not found in PATH.
    pause
    exit /b 1
)

:: The script asks for admin rights by itself (UAC prompt)
start "" powershell -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "%~dp0utils\zapret-gui.ps1"
