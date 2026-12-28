@echo off
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0restore-git-history.ps1" %*
pause
