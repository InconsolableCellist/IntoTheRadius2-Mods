@echo off
rem Installs the avatar in this folder into Into the Radius 2 (close the game first).
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0install-avatar.ps1" %*
pause
