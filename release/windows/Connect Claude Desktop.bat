@echo off
rem Opens the Provenance Pipeline extension in Claude Desktop, to install (Stage 5a): support\launcher.ps1 says how.
title Connect Claude Desktop
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0support\launcher.ps1" connect
echo.
pause
