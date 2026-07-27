@echo off
setlocal
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Convert-PCB.ps1" %*
exit /b %errorlevel%
