@echo off
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0reinstall.ps1" %*
