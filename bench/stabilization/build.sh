#!/bin/bash
# Builds the stabilizer bench on a Mac (needs Xcode): the app's own files plus today's engine cut out of the app.
# The tool goes to bench/.build/stabilization (not in git).
set -e
cd "$(dirname "$0")"
ROOT=../..
OUT=${OUT:-../.build/stabilization}
mkdir -p "$OUT"
# the engine before 1.6: only the parts the bench needs
{
  echo "import Foundation"; echo "import CoreGraphics"
  awk '/^\/\/\/ How the picture moved from one frame to the next/{p=1} /^\/\/ MARK: Overlay tracking/{p=0} p' $ROOT/Bombocut/Engine/Analyzer.swift
  awk '/^\/\/\/ Camera path measured from the footage/{p=1} /^\/\/\/ Where the tracked subject is/{p=0} p' $ROOT/Bombocut/Model/Motion.swift
} > "$OUT/Before.swift"
# the gyro of Sony cameras (Mac/Gyro), its own module like in the app
swiftc -O -swift-version 5 -parse-as-library -emit-library -static -emit-module -module-name SonyMotion -emit-module-path "$OUT/SonyMotion.swiftmodule" \
  -o "$OUT/libSonyMotion.a" $ROOT/Mac/Gyro/Sources/SonyMotion/*.swift
swiftc -O -swift-version 5 -I "$OUT" -L "$OUT" -lSonyMotion -o "$OUT/stabbench" main.swift Gyro.swift $ROOT/Mac/Edit/GyroMotion.swift Synth.swift Score.swift Clips.swift Truth.swift Blind.swift "$OUT/Before.swift" \
  $ROOT/Bombocut/Model/KeepUnknown.swift $ROOT/Bombocut/Model/SteadyMath.swift $ROOT/Bombocut/Model/SteadyPath.swift \
  $ROOT/Bombocut/Model/SteadyCurve.swift $ROOT/Bombocut/Engine/SteadyTracker.swift $ROOT/Bombocut/Engine/SteadyReader.swift \
  $ROOT/Bombocut/Engine/SteadyRenderer.swift $ROOT/Bombocut/Model/SteadyJob.swift $ROOT/Bombocut/Model/SteadyGyro.swift
echo "$OUT/stabbench"
