@echo off
rem Removes Provenance Pipeline and your record from this computer, after asking (Stage 5a): support\launcher.ps1 says how.
title Uninstall Provenance Pipeline
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0support\launcher.ps1" uninstall
echo.
pause
