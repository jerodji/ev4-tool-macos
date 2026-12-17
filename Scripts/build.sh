#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
root="$PWD"
build="$(mktemp -d "$root/.build-XXXXXXXX")"
target="$root/EV4 转换器.app"
bundle="$build/EV4 转换器.app"
function cleanup_build() {
    if [[ -d "$build/previous.app" && ! -e "$target" ]]; then
        mv "$build/previous.app" "$target" || return 1
    fi
    /bin/rm -rf -- "$build"
}
trap cleanup_build EXIT
export TMPDIR="$build" CLANG_MODULE_CACHE_PATH="$build/Modules" SWIFT_MODULECACHE_PATH="$build/Modules"
if [[ -e "$target" ]]; then
    identifier="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$target/Contents/Info.plist")"
    [[ "$identifier" = "local.ev4tool.macos" ]] || { echo "目标位置已有其他应用，停止构建。"; exit 1; }
fi
mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources" "$build/EV4.iconset"
cp Resources/Info.plist "$bundle/Contents/"
plutil -lint "$bundle/Contents/Info.plist"
echo "正在编译原生应用…"
swiftc -swift-version 5 -target arm64-apple-macosx14.0 -O -whole-module-optimization \
    -module-name EV4Tool Sources/*.swift -o "$bundle/Contents/MacOS/EV4Tool"
swiftc -swift-version 5 Scripts/Icon.swift -o "$build/makeicon"
"$build/makeicon" "$build/EV4.iconset"
iconutil -c icns "$build/EV4.iconset" -o "$bundle/Contents/Resources/EV4.icns"
echo "正在封装本机媒体组件…"
if command -v ffmpeg >/dev/null && command -v ffprobe >/dev/null; then
    python3 -B Scripts/bundle_media.py "$bundle"
elif [[ -x "$target/Contents/Helpers/ffmpeg" && -x "$target/Contents/Helpers/ffprobe" ]]; then
    codesign --verify --deep --strict "$target"
    cp -R "$target/Contents/Helpers" "$target/Contents/Frameworks" "$bundle/Contents/"
    cp -R "$target/Contents/Resources/Notices" "$bundle/Contents/Resources/"
else
    echo "首次构建需要已安装的 Homebrew ffmpeg 和 ffprobe。"
    exit 1
fi
cp Resources/EV4A-LICENSE.txt "$bundle/Contents/Resources/Notices/"
codesign --force --sign - --timestamp=none "$bundle"
codesign --verify --deep --strict --verbose=1 "$bundle"
"$bundle/Contents/MacOS/EV4Tool" --cli --help >/dev/null
chmod +x decrypt
if [[ -e "$target" ]]; then mv "$target" "$build/previous.app"; fi
mv "$bundle" "$target"
echo "已构建 $target"
