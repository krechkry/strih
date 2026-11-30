# The preview after a seek while paused: each test project is opened, the timeline swiped about a second in, and
# the player's states written down (2 buffering, 3 ready). The variants of "Z iPhonu" (without its sound, without
# its video layer, without its transition) show which part keeps the player from getting ready again.
for name in "Z iPhonu" "Bez zvuku" "Bez vrstvy" "Bez prechodu" "Vrstva" "Fotka"; do
  adb logcat -c
  open_project "$name"
  for i in $(seq 1 15); do adb logcat -d | grep -q "preview state 3" && break; sleep 1; done
  adb shell input swipe 540 1960 380 1960 600
  sleep 6
  f=$(echo "$name" | tr ' ' '-')
  shot s15-seek-$f
  { echo "== $name"; adb logcat -d | grep -E "preview (state|rebuild|error)"; } >> $OUT/s15-seek.txt
done
