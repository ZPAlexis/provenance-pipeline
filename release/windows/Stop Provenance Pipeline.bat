@echo off
rem Backs up your record, then stops Provenance Pipeline (Stage 5a): support\launcher.ps1 says how.
title Stop Provenance Pipeline
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0support\launcher.ps1" stop
echo.
pause
