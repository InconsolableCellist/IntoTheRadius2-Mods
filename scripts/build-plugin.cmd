@echo off
call "%USERPROFILE%\Epic Games\UE_5.5\Engine\Build\BatchFiles\RunUAT.bat" BuildPlugin -Plugin=C:\git\ItR2-Mods\ue\Plugins\ItR2AvatarTools\ItR2AvatarTools.uplugin -Package=C:\dev\itr2-mod\build\plugin\ItR2AvatarTools -TargetPlatforms=Win64 -Rocket -unattended
