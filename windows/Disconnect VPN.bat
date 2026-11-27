@echo off
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0disconnect.ps1"
timeout /t 3 >nul
