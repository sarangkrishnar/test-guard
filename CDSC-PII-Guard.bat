@echo off
setlocal
powershell.exe -NoProfile -File "%~dp0CDSC-PII-Guard.ps1"
if errorlevel 1 echo [CDSC] Management operation failed.
pause
