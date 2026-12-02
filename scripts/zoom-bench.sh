#!/bin/zsh
# Blok 28: změří plynulost timeline při přehrávání a zoomu (App/ZoomBench.swift).
# Použití: scripts/zoom-bench.sh [výstupní soubor]   (BENCH_SKIP_BUILD=1 použije poslední build,
#   BENCH_MEDIA=složka s demo1.mp4 až demo3.mp4 se zvukem, výchozí art/store/footage je bez zvuku)
# Postaví Mac Debug build s optimalizací (-O, jako vydaná appka), spustí appku s demo projektem (36 klipů, 6 video vrstev) v okně 1470 x 920
# a vypíše fps a počet sekanců (snímky nad 25 a 50 ms) pro: přehrávání, přehrávání + zoom, zoom bez přehrávání.
set -u
REPO=$(cd "$(dirname "$0")/.." && pwd)
COMMON=$(cd "$REPO" && git rev-parse --path-format=absolute --git-common-dir)
BOMBO=$(dirname "$(dirname "$COMMON")")
DD=${BENCH_DD:-"$BOMBO/backups/zoom-bench-build"}
APP="$DD/Build/Products/Debug-maccatalyst/Bombocut.app"
OUT=${1:-"$BOMBO/assets/zoom-bench/$(date +%Y-%m-%d-%H%M)-$(cd "$REPO" && git rev-parse --short HEAD).txt"}
XCODEGEN=$(command -v xcodegen || echo "$HOME/.local/bin/xcodegen")
mkdir -p "$(dirname "$OUT")" "$DD"
if [[ -z "${BENCH_SKIP_BUILD:-}" || ! -d "$APP" ]]; then
  (cd "$REPO" && "$XCODEGEN" generate >/dev/null) || exit 1
  (cd "$REPO" && xcodebuild -project Bombocut.xcodeproj -scheme Bombocut -configuration Debug \
      -destination 'platform=macOS,variant=Mac Catalyst' -derivedDataPath "$DD" CODE_SIGNING_ALLOWED=NO SWIFT_OPTIMIZATION_LEVEL=-O build) > "$DD/build.log" 2>&1
  grep -q "BUILD SUCCEEDED" "$DD/build.log" || { echo "Build selhal, viz $DD/build.log"; exit 1; }
  codesign --force --deep --sign - "$APP" >/dev/null 2>&1
fi
HOMEDIR=$(mktemp -d "${TMPDIR:-/tmp}/bombocut-bench.XXXXXX")
mkdir -p "$HOMEDIR/Documents/Media"
cp "${BENCH_MEDIA:-$REPO/art/store/footage}"/demo*.mp4 "$HOMEDIR/Documents/Media/"
rm -f "$OUT"
open -n -W --env "CFFIXED_USER_HOME=$HOMEDIR" --env "BOMBO_BENCH=$OUT" --env "BOMBO_SNAP_SIZE=1470x920" \
  "$APP" --args -AppleLanguages "(cs)" -uiMode pro -demo zoombench &
pid=$! t=0
while kill -0 $pid 2>/dev/null && (( t < 90 )); do sleep 1; (( t++ )); done
kill -0 $pid 2>/dev/null && { pkill -f "$APP/Contents/MacOS/Bombocut"; echo "Časový limit"; }
rm -rf "$HOMEDIR"
[[ -f "$OUT" ]] && cat "$OUT" || echo "Bez výsledku"
