# The toolbar changes with what is picked: a clip, a text, a sound, a caption line, nothing.
open_project "Z iPhonu"
shot s00-nothing-picked
# the first clip sits under the playhead at the start: tap the strip a little right of the playhead
adb shell input tap 620 1950
sleep 2
shot s00-clip-tools
