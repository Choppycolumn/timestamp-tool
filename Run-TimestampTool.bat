@echo off
setlocal
cd /d "%~dp0"
powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -File "%~dp0Change-Timestamps.ps1"
set "rc=%ERRORLEVEL%"
if not "%rc%"=="0" (
    echo.
    echo Timestamp Tool failed to start. Exit code: %rc%
    echo Check the message above, then press a key to close.
    pause
)
endlocal & exit /b %rc%
