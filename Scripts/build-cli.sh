#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

build_dir="$PWD/.build"
mkdir -p "$build_dir"
scratch="$(mktemp -d "$build_dir/cli-XXXXXXXX")"
trap '/bin/rm -rf -- "$scratch"' EXIT
export TMPDIR="$scratch"
export CLANG_MODULE_CACHE_PATH="$scratch/Modules"
export SWIFT_MODULECACHE_PATH="$scratch/Modules"

swiftc -swift-version 5 -target arm64-apple-macosx14.0 -O -whole-module-optimization \
    -D EV4_STANDALONE_CLI -module-name EV4CLI \
    Sources/CLI/main.swift Sources/Command.swift Sources/EV4.swift Sources/EV4A.swift Sources/Jobs.swift Sources/ExistingOutput.swift Sources/Media.swift \
    -o "$scratch/decrypt"

"$scratch/decrypt" --help >/dev/null
mv -f "$scratch/decrypt" "$build_dir/decrypt"
printf '已构建 %s\n' "$build_dir/decrypt"
