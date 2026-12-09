@echo off
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0build-linux-kit.ps1" %*
pause
