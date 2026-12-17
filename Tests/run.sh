#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
base="$PWD/EV4 转换器.app"
testdir="$(mktemp -d "$PWD/.checks-XXXXXXXX")"
trap '/bin/rm -rf -- "$testdir"' EXIT
export TMPDIR="$testdir" CLANG_MODULE_CACHE_PATH="$testdir/Modules" SWIFT_MODULECACHE_PATH="$testdir/Modules"
codesign --verify --deep --strict "$base"
sandbox="$testdir/QueueCheck.app/Contents"
mkdir -p "$sandbox/MacOS" "$sandbox/Resources"
ln -s "$base/Contents/Helpers" "$sandbox/Helpers"
ln -s "$base/Contents/Frameworks" "$sandbox/Frameworks"
cp Resources/Info.plist "$sandbox/Info.plist"
cp "$base/Contents/Resources/EV4.icns" "$sandbox/Resources/"
plutil -replace CFBundleIdentifier -string local.ev4tool.queuecheck "$sandbox/Info.plist"
swiftc -swift-version 5 -target arm64-apple-macosx14.0 -O \
   Sources/EV4.swift Sources/EV4A.swift Sources/Jobs.swift Sources/ExistingOutput.swift Sources/Media.swift Sources/ConverterView.swift Sources/QueueModel.swift \
   Tests/QueueCheck.swift -o "$sandbox/MacOS/EV4Tool"
python3 -B -u Tests/integration.py "$sandbox/MacOS/EV4Tool"
if [[ "$#" -gt 0 ]]; then
    swiftc -parse-as-library -swift-version 5 Tests/CheckPlayback.swift -o "$testdir/check-player"
    "$testdir/check-player" "$1"
fi
