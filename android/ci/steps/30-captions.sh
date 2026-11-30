# Captions after they are made: pick a line, its toolbar, the Style tab, the Presets tab (one tapped), Split, Disable.
open_project "Z iPhonu"
tap "Ahoj lidi"
sleep 2
shot s30-caption-tools
tap "Style"
sleep 2
shot s30-caption-style
tap "Font"
sleep 1
shot s30-caption-style-font
tap "Done"
sleep 1
tap "Presets"
sleep 2
tap "Box"
sleep 2
shot s30-caption-presets
tap "Done"
sleep 1
# the second line has timed words: picking it puts the playhead at its start, Split cuts after "Titulky"
tap "Titulky z iPhonu"
sleep 2
tap "Split"
sleep 2
shot s30-caption-split
tap "Disable"
sleep 2
shot s30-caption-disabled
