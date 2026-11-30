#!/bin/bash
# Waits until CI pushed the emulator screens (or the build errors) for commit $1 (short sha) of branch $2
# (default: the current branch), then unpacks them into ${3:-/tmp/screens}. Use with run_in_background.
# A build that failed to compile still writes build-errors.txt there.
SHA=$1; BR=${2:-$(git rev-parse --abbrev-ref HEAD)}; OUT=${3:-/tmp/screens}
REF=screenshots/$BR; [ "$BR" = main ] && REF=android-screens
for i in $(seq 1 100); do
  git fetch -q origin "$REF" 2>/dev/null
  c=$(git show FETCH_HEAD:COMMIT 2>/dev/null)
  if [ "$c" = "$SHA" ]; then
    rm -rf "$OUT"; mkdir -p "$OUT"; git archive FETCH_HEAD | tar x -C "$OUT"
    echo "screens for $SHA in $OUT"
    [ -s "$OUT/build-errors.txt" ] && { echo "== build errors"; cut -c1-220 "$OUT/build-errors.txt" | head -60; }
    ls "$OUT" | wc -l; exit 0
  fi
  sleep 20
done
echo "timeout waiting for $SHA (a newer push cancels the run: check the Actions tab)"
