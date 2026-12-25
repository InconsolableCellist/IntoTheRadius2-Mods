@echo off
rem Drag a .navatar file onto this file, or: Make-Avatar.cmd <file.navatar> [-Name <Name>] [-Install]
if "%~1"=="" (
  echo Drag your avatar's .navatar file onto Make-Avatar.cmd.
  pause
  exit /b 1
)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0make-avatar.ps1" %*
pause
