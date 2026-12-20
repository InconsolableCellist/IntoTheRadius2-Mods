#!/bin/bash
# Release build from WSL: C:\dev\itr2-mm-target\release\ItR2ModManager.exe. The remapping keeps
# the builder's folder names out of a file that goes to other people.
cd "$(dirname "$0")"
H=$(cmd.exe /c 'echo %USERPROFILE%' 2>/dev/null | tr -d '\r\n')
export RUSTFLAGS="-C target-feature=+crt-static --remap-path-prefix=$H=home" WCARGO_TARGET='C:\dev\itr2-mm-target' WSLENV="$WSLENV:RUSTFLAGS"
exec wcargo build --release --locked
