@echo off
setlocal
title Pulse launcher
echo Starting Pulse. Keep this window open while the dashboard is running.
rem Use the Windows copy of PowerShell. This policy applies only to this process.
set "shell=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
"%shell%" -NoLogo -NoProfile -STA -ExecutionPolicy RemoteSigned -File "%~dp0Pulse.ps1"
if errorlevel 1 pause
