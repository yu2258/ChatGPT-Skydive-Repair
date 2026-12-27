@echo off
setlocal
set "PS=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
if exist "%SystemRoot%\Sysnative\WindowsPowerShell\v1.0\powershell.exe" set "PS=%SystemRoot%\Sysnative\WindowsPowerShell\v1.0\powershell.exe"
if not exist "%~dp0ChatGPT-Skydive-Repair.ps1" (
    echo Missing script. Extract all files to the same folder.
    pause
    exit /b 1
)
set "REPAIR_SCRIPT=%~dp0ChatGPT-Skydive-Repair.ps1"
"%PS%" -NoLogo -NoProfile -Command "$ErrorActionPreference='Stop'; $t=$null; $e=$null; [System.Management.Automation.Language.Parser]::ParseFile($env:REPAIR_SCRIPT,[ref]$t,[ref]$e) | Out-Null; if ($e.Count -gt 0) { $e | Format-List; exit 1 }; exit 0"
if errorlevel 1 (
    echo PowerShell syntax check failed. No repair was started.
    pause
    exit /b 1
)
"%PS%" -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%REPAIR_SCRIPT%"
if errorlevel 1 pause
endlocal
