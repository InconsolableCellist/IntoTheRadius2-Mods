@echo off
call "%USERPROFILE%\Epic Games\UE_5.5\Engine\Build\BatchFiles\RunUAT.bat" BuildCookRun -project="C:\dev\itr2-mod\ue\IntoTheRadius2\IntoTheRadius2.uproject" -noP4 -platform=Win64 -clientconfig=Shipping -cook -stage -pak -iostore -compressed -skipbuild -nocompileeditor -nodebuginfo -unattended -utf8output -NoCodeSign
