@echo off
setlocal
set "SCRIPT=%~dp0workspace\server-implementation\scripts\start-smart-note.ps1"

if not exist "%SCRIPT%" (
    echo Launcher script not found:
    echo "%SCRIPT%"
    pause
    exit /b 1
)

powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%SCRIPT%" %*
set "RESULT=%ERRORLEVEL%"
if not "%RESULT%"=="0" pause
exit /b %RESULT%
