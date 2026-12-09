@echo off
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0package-menu.ps1" %*
pause
