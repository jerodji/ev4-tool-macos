#!/bin/bash
# Assemble only the standalone executable and its user guide, then test the extracted copy.
set -euo pipefail
cd "$(dirname "$0")/.."
./Scripts/build-cli.sh
name="ev4-tool-macos-arm64"
dest="$PWD/.build/release"
stage="$(mktemp -d "$PWD/.build/package-XXXXXXXX")"
trap '/bin/rm -rf -- "$stage"' EXIT
mkdir "$stage/$name"
install -m 755 .build/decrypt "$stage/$name/decrypt"
cp Resources/EV4A-LICENSE.txt "$stage/$name/"

# Keep the offline guide in sync with the download instructions.
awk '
    /^## [0-9]+ .*下载预编译命令行工具/ { copy = 1; print "# EV4 转换器 · macOS 轻量命令行版"; next }
    /^## / && copy { exit }
    # The standalone guide starts at section 1, without the repository chapter prefix.
    copy { sub(/^### [0-9]+\./, "## "); print }
    END { if (!copy) exit 1 }
' README.md > "$stage/$name/README.md"

(
    cd "$stage"
    /usr/bin/zip -Xq "$name.zip" "$name/decrypt" "$name/README.md" "$name/EV4A-LICENSE.txt"
    /usr/bin/shasum -a 256 "$name.zip" > "$name.zip.sha256"
    /usr/bin/shasum -a 256 -c "$name.zip.sha256"
    /usr/bin/ditto -x -k "$name.zip" unpacked
    cd "unpacked/$name"
    test -x decrypt
    grep -q -- "--trash" README.md
    grep -q -- "--ev4a-params" README.md
    test -s EV4A-LICENSE.txt
    codesign --verify --strict ./decrypt
    ./decrypt --help >/dev/null
)
python3 -B -u Tests/integration.py --standalone "$stage/unpacked/$name/decrypt"

mkdir -p "$dest"
mv "$stage/$name.zip" "$stage/$name.zip.sha256" "$dest/"
printf '已验证轻量版，发布文件位于 %s\n' "$dest"
