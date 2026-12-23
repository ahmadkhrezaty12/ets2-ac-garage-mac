#!/bin/zsh
# Puts the dashboard (and the force feedback daemon, if given) where الكراج
# looks for them, then builds the app into ~/Applications.
#   ./install.sh [path/to/t150d]
set -e
cd "$(dirname "$0")"
SUP="$HOME/Library/Application Support/Garage"
mkdir -p "$SUP/bin" "$SUP/dash" "$HOME/Library/Logs/Garage"
cp -R dash/server.py dash/web "$SUP/dash/"
[ -d dash/tiles ] && cp -R dash/tiles "$SUP/dash/"
if [ -f dash/plugin/build/dash_telemetry.dll ]; then
	mkdir -p "$SUP/dash/plugin/build"
	cp dash/plugin/build/dash_telemetry.dll "$SUP/dash/plugin/build/"
fi
[ -n "$1" ] && install -m 755 "$1" "$SUP/bin/t150d"
exec ./garage/build.sh
