@echo off
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0prepare-source-offline.ps1" -Mirror rsproxy %*
pause
