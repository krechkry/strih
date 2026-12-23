#!/bin/zsh
# bombocut-edit without looking for it: builds the tool when the code changed (about two minutes the first time) and runs
# it with the same arguments. Example: Mac/edit.sh help
set -e
repo="${0:A:h:h}"
build="${BOMBOCUT_BUILD:-$HOME/Library/Caches/BOMBOCUT/build}/$(print -n "$repo" | shasum | cut -c1-8)"
tool="$build/Build/Products/Debug/bombocut-edit"
now="$(cd "$repo"; { git rev-parse HEAD; git status --porcelain -- Mac Bombocut Models project.yml ':!Mac/*.md' ':!Mac/Tests'; git diff HEAD -- Mac Bombocut project.yml ':!Mac/*.md' ':!Mac/Tests' } | shasum)"
if [[ ! -x "$tool" || "$(cat "$build/built" 2>/dev/null)" != "$now" ]]; then
  gen="$(command -v xcodegen || print "$HOME/.local/bin/xcodegen")"
  mkdir -p "$build"
  print -u2 "building bombocut-edit..."
  (cd "$repo"
   "$gen" generate -q
   xcodebuild -project Bombocut.xcodeproj -scheme BomboCore -destination 'platform=macOS,arch=arm64' -derivedDataPath "$build" CODE_SIGNING_ALLOWED=NO build > "$build/build.log" 2>&1) || {
    grep -E "error:" "$build/build.log" | sort -u | head -10 >&2
    print -u2 "the build failed, all of it is in $build/build.log"
    exit 1
  }
  print -r -- "$now" > "$build/built"
fi
exec "$tool" "$@"
