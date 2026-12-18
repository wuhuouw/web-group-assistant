@echo off
setlocal
title Web Group Task Assistant

set "PS_EXE=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
if not exist "%PS_EXE%" set "PS_EXE=pwsh.exe"

"%PS_EXE%" -NoProfile -STA -ExecutionPolicy Bypass -File "%~dp0Program\WebGroupAssistant.ps1" %*

echo.
pause
