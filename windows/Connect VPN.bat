@echo off
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0connect.ps1"
timeout /t 5 >nul
