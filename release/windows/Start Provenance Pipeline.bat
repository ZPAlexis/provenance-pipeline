@echo off
rem Starts Provenance Pipeline and opens it in your browser (Stage 5a): support\launcher.ps1 says how.
title Start Provenance Pipeline
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0support\launcher.ps1" start
echo.
pause
