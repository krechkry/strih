# Filters: the panel for a clip (categories, tiles with the frame), a filter picked, the filtered preview.
open_project "Z iPhonu"
# pick the first clip (it sits under the playhead at the start)
adb shell input tap 620 1950
sleep 2
tap "Filters"
sleep 4
shot s20-filters-panel
n=$(ready_count); tap "Warm Film"; settle $n
shot s20-filter-picked
# the panel's check closes it: the preview shows the clip with the filter
tap "Done"; sleep 2
shot s20-filtered-frame
adb logcat -d | grep -E "keyframed colors|ColorLut|VideoFrameProcessingException" | head -20 > $OUT/s20-colors.txt || true
