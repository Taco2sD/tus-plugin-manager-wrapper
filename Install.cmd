@echo off
rem Installs TUS Plugin Manager for this user (no admin rights needed) and sets up weekly update checks.
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0TusPluginManager.ps1" -Install
echo.
pause
