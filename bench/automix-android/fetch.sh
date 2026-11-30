#!/bin/bash
# Downloads the test recordings and the CED model into this folder (not in git). Run from bench/automix-android.
# Speech + music: librosa's example data (LibriVox public domain readings; CC music), github.com/librosa/data.
# Ambience + effects: ESC-50 (CC BY-NC, test only, never shipped), github.com/karolpiczak/ESC-50.
set -e
cd "$(dirname "$0")"
for k in 5703-47212-0000 3436-172162-0000 198-209-0000 Kevin_MacLeod_-_Vibe_Ace admiralbob77_-_Choice_-_Drum-bass \
  Kevin_MacLeod_-_P_I_Tchaikovsky_Dance_of_the_Sugar_Plum_Fairy "Hungarian_Dance_number_5_-_Allegro_in_F_sharp_minor_(string_orchestra)" \
  Karissa_Hobbs_-_Lets_Go_Fishin sorohanro_-_solo-trumpet-06; do
  curl -sfL -o "$k.ogg" "https://raw.githubusercontent.com/librosa/data/main/audio/$k.ogg"
done
mkdir -p esc
curl -sfL -o esc50.csv https://raw.githubusercontent.com/karolpiczak/ESC-50/master/meta/esc50.csv
for c in rain wind sea_waves engine train car_horn siren footsteps crackling_fire helicopter door_wood_knock glass_breaking dog clapping can_opening fireworks; do
  grep ",$c," esc50.csv | head -4 | cut -d, -f1 | while read f; do
    curl -sfL -o "esc/${c}__$f" "https://raw.githubusercontent.com/karolpiczak/ESC-50/master/audio/$f"
  done
done
curl -sfL https://github.com/k2-fsa/sherpa-onnx/releases/download/audio-tagging-models/sherpa-onnx-ced-tiny-audio-tagging-2024-04-19.tar.bz2 | tar xj
