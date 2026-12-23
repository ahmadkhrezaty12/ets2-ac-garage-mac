#!/bin/zsh
# Cross-builds the ETS2 telemetry plugin (a 64-bit Windows DLL).
# Needs: brew install mingw-w64, and the SCS Telemetry SDK's include/ files in sdk/
# (download it from SCS Software's modding site).
set -e
cd "$(dirname "$0")"
[ -f sdk/scssdk.h ] || { echo "put the SCS Telemetry SDK's include files in $PWD/sdk" >&2; exit 1; }
mkdir -p build
x86_64-w64-mingw32-g++ -O2 -shared -static -fno-exceptions -fno-rtti -Isdk -Wall -Wno-unused-parameter \
	dash_telemetry.cpp dash_telemetry.def -lws2_32 -o build/dash_telemetry.dll
ls -l build/dash_telemetry.dll
