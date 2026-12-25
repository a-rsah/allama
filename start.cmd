@echo off
setlocal
chcp 65001 >nul
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0app\start-local-ai.ps1"
exit /b %ERRORLEVEL%
