@echo off
rem usage: ue-import.cmd <glb basename in avatars\> <AssetName>
set NAME=%2
if "%NAME%"=="" set NAME=%1
"%USERPROFILE%\Epic Games\UE_5.5\Engine\Binaries\Win64\UnrealEditor-Cmd.exe" "C:\dev\itr2-mod\ue\IntoTheRadius2\IntoTheRadius2.uproject" -run=pythonscript "-script=C:/dev/itr2-mod/ue/IntoTheRadius2/Scripts/import_avatar.py C:/dev/itr2-mod/avatars/%1.glb %NAME% %3" -unattended -nop4 -nosplash -NullRHI -stdout -FullStdOutLogOutput
