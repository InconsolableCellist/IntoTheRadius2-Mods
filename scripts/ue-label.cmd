@echo off
rem usage: ue-label.cmd <AvatarName> <chunk>
"%USERPROFILE%\Epic Games\UE_5.5\Engine\Binaries\Win64\UnrealEditor-Cmd.exe" "C:\dev\itr2-mod\ue\IntoTheRadius2\IntoTheRadius2.uproject" -run=pythonscript "-script=C:/dev/itr2-mod/ue/IntoTheRadius2/Scripts/import_avatar.py --label-only %1 %2" -unattended -nop4 -nosplash -NullRHI -stdout -FullStdOutLogOutput
