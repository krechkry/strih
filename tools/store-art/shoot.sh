#!/bin/bash
# App Store screenshots 1.4: raw app screens from the Simulator (the demo modes in EditorView, STORESHOTS build).
#   tools/store-art/shoot.sh SIM_UDID OUT_DIR LANG MODE...      (LANG = en | cs | sk)
# Build first (from the repo root):
#   xcodegen generate && xcodebuild -project Bombocut.xcodeproj -target Bombocut -configuration Release \
#     -sdk iphonesimulator ARCHS=arm64 SYMROOT="$PWD/build" CODE_SIGNING_ALLOWED=NO \
#     SWIFT_ACTIVE_COMPILATION_CONDITIONS=STORESHOTS build
# Footage: art/store/footage (the lime figure), plus a made-up beat and the sticker.
# A mode can name its own cast: MODE=CHAR1,CHAR2,CHAR3 puts those meme characters (art/memes/svg, without .svg;
# "-" keeps the lime figure) into the three demo clips for that screen, so every screen shows a different guy.
set -e
cd "$(dirname "$0")/../.."
UDID=$1; OUT=$2; LANG_=$3; shift 3
APP=build/Release-iphonesimulator/Bombocut.app
mkdir -p "$OUT"
WORK=$(mktemp -d)
# no ffmpeg needed: the clips go in as they are, the music is a kick and a pluck made here (afconvert is in macOS)
cp art/store/footage/demo*.mp4 "$WORK/"
# a voice on the first clip (Autotune, captions, waveforms)
VOICE=Samantha; TEXT="Hi, this is BOMBOCUT. The subtitles write themselves, right on your iPhone."
[ "$LANG_" != en ] && VOICE=Zuzana && TEXT="Ahoj, tohle je BOMBOCUT. Titulky se napíšou samy, přímo v iPhonu."
say -v "$VOICE" -r 165 -o "$WORK/voice.aiff" "$TEXT" 2>/dev/null || say -r 165 -o "$WORK/voice.aiff" "$TEXT"
swift tools/store-art/mux.swift art/store/footage/demo1.mp4 "$WORK/voice.aiff" "$WORK/demo1.mp4"
CAST="$WORK/cast"; mkdir -p "$CAST"
clip() {   # clip CHAR SLOT -> a demo clip of that character in that slot (1 talk + voice, 2 stand, 3 wide)
  local c=$1 n=$2 f="$CAST/$1-$2.mp4"
  if [ ! -f "$f" ]; then
    case $n in
      1) swift tools/store-art/makeclip.swift "art/memes/svg/$c.svg" "$CAST/raw.mp4" 1080 1920 6 2>/dev/null
         swift tools/store-art/mux.swift "$CAST/raw.mp4" "$WORK/voice.aiff" "$f" 2>/dev/null;;
      2) swift tools/store-art/makeclip.swift "art/memes/svg/$c.svg" "$f" 1080 1920 4 2>/dev/null;;
      3) swift tools/store-art/makeclip.swift "art/memes/svg/$c.svg" "$f" 1920 1080 5 2>/dev/null;;
    esac
  fi
  echo "$f"
}
python3 - "$WORK/music.wav" <<'PY'
import math, struct, sys, wave
sr = 44100
w = wave.open(sys.argv[1], "wb"); w.setnchannels(1); w.setsampwidth(2); w.setframerate(sr)
frames = bytearray()
for i in range(sr * 20):
    t = i / sr
    v = 0.5 * math.sin(2 * math.pi * 55 * t) * math.exp(-7 * (t % 0.5)) + 0.25 * math.sin(2 * math.pi * 220 * t) * math.exp(-14 * ((t + 0.25) % 0.5))
    frames += struct.pack("<h", int(max(-1, min(1, v)) * 30000))
w.writeframes(bytes(frames)); w.close()
PY
afconvert -f m4af -d aac "$WORK/music.wav" "$WORK/music.m4a" && rm "$WORK/music.wav"
cp art/store/sticker.png "$WORK/sticker.png"

xcrun simctl boot "$UDID" 2>/dev/null || true
xcrun simctl bootstatus "$UDID" -b >/dev/null
xcrun simctl status_bar "$UDID" override --time 9:41 --batteryState charged --batteryLevel 100 --cellularBars 4 --wifiBars 3 || true
xcrun simctl install "$UDID" "$APP"
DATA=$(xcrun simctl get_app_container "$UDID" cz.krechler.bombocut data)
mkdir -p "$DATA/Documents/Media"
cp "$WORK"/*.* "$DATA/Documents/Media/"
case "$LANG_" in
  cs) LA="-AppleLanguages (cs) -AppleLocale cs_CZ";;
  sk) LA="-AppleLanguages (sk) -AppleLocale sk_SK";;
  *)  LA="-AppleLanguages (en) -AppleLocale en_US";;
esac
for spec in "$@"; do
  m=${spec%%=*}
  for n in 1 2 3; do cp "$WORK/demo$n.mp4" "$DATA/Documents/Media/demo$n.mp4"; done
  if [ "$spec" != "$m" ]; then
    IFS=, read -r c1 c2 c3 <<< "${spec#*=}"
    n=1; for c in "$c1" "$c2" "$c3"; do
      [ -n "$c" ] && [ "$c" != "-" ] && cp "$(clip "$c" $n)" "$DATA/Documents/Media/demo$n.mp4"
      n=$((n + 1))
    done
  fi
  rm -rf "$DATA/Documents/Projects"
  xcrun simctl launch "$UDID" cz.krechler.bombocut -demo "$m" $LA >/dev/null
  sleep ${WAIT:-11}
  xcrun simctl io "$UDID" screenshot "$OUT/$m.png" >/dev/null 2>&1
  xcrun simctl terminate "$UDID" cz.krechler.bombocut || true
  sleep 1
  echo "shot $m"
done
rm "$WORK/voice.aiff"; rm -rf "$WORK"
