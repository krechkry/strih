#!/bin/bash
# Audio FX on the Mac, without the simulator. Usage:
#   bench/audiofx/run.sh test                 the effect tests (Tests/AudioFXTests.swift)
#   bench/audiofx/run.sh speed [FILE [part]]  time for a minute of sound, every effect (part: a clip of 10 s out of it)
#   bench/audiofx/run.sh long FILE MIN [KIND] a long sound piece by piece: time and the most memory it took
#   bench/audiofx/run.sh demo VOICES OUT      listening samples: every sound in VOICES through every effect
# Everything it builds goes to $AUDIOFX_BUILD (default: the temporary folder).
set -e
HERE="$(cd "$(dirname "$0")" && pwd)"; ROOT="$HERE/../.."
B="${AUDIOFX_BUILD:-${TMPDIR:-/tmp}/bombocut-audiofx}"
mkdir -p "$B/Sources/Bombocut" "$B/Sources/audiofx" "$B/Tests/BombocutTests"
rm -f "$B"/Sources/*/*.swift "$B"/Tests/*/*.swift
E="$ROOT/Bombocut/Engine"; M="$ROOT/Bombocut/Model"
cp "$E"/AudioFX/*.swift "$E/Autotune.swift" "$E/AutotuneLayers.swift" "$M/AutoMix.swift" "$M/KeepUnknown.swift" "$HERE/Stub.swift" "$B/Sources/Bombocut/"
cp "$HERE/main.swift" "$B/Sources/audiofx/"
cp "$ROOT/Tests/AudioFXTests.swift" "$B/Tests/BombocutTests/" 2>/dev/null || true
cat > "$B/Package.swift" <<'P'
// swift-tools-version:5.10
import PackageDescription
let package = Package(name: "audiofx", platforms: [.macOS(.v14)], targets: [
    .target(name: "Bombocut", swiftSettings: [.unsafeFlags(["-enable-testing", "-O"])]),
    .executableTarget(name: "audiofx", dependencies: ["Bombocut"]),
    .testTarget(name: "BombocutTests", dependencies: ["Bombocut"]),
])
P
cd "$B"
if [ "$1" = test ]; then swift test 2>&1; else swift build -c release --product audiofx 2>&1 | grep -E "error|warning: var|Compiling|Build" | tail -30; "$B/.build/release/audiofx" "$@"; fi
