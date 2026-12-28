@echo off
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0pack-source.ps1" %*
pause
