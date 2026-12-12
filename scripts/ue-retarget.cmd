@echo off
rem usage: ue-retarget.cmd <AvatarName> [hands_to_source]
"%USERPROFILE%\Epic Games\UE_5.5\Engine\Binaries\Win64\UnrealEditor-Cmd.exe" "C:\dev\itr2-mod\ue\IntoTheRadius2\IntoTheRadius2.uproject" -run=pythonscript "-script=C:/dev/itr2-mod/ue/IntoTheRadius2/Scripts/build_retarget.py %1 %2" -unattended -nop4 -nosplash -NullRHI -stdout -FullStdOutLogOutput
