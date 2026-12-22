#!/bin/zsh
# usage: shot.sh page out height
"/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" --headless=new --user-data-dir="$PWD/chrome" --no-first-run --disable-gpu --hide-scrollbars --allow-file-access-from-files --force-device-scale-factor=2 --window-size=1080,$3 --screenshot="$PWD/$2" "file://$PWD/$1" >/dev/null 2>&1 &
P=$!; for i in {1..60}; do [ -s "$2" ] && break; sleep 0.5; done; sleep 1; kill $P 2>/dev/null; ls -la "$2"
