#!/usr/bin/env python3
"""Copy this Mac's Homebrew ffmpeg and ffprobe and relocate their private libraries."""
from pathlib import Path
import os
import shutil
import subprocess
import sys

bundle = Path(sys.argv[1]).resolve() / "Contents"
helpers = bundle / "Helpers"
frameworks = bundle / "Frameworks"
licenses = bundle / "Resources" / "Notices"
for folder in (helpers, frameworks, licenses):
    folder.mkdir(parents=True, exist_ok=True)

def linked(path):
    lines = subprocess.check_output(["/usr/bin/otool", "-L", str(path)], text=True)
    return [line.strip().split(" (compatibility version")[0] for line in lines.splitlines()
            if "(compatibility version" in line]

def system(name):
    return name.startswith(("/usr/lib/", "/System/Library/"))

def find(name):
    path = shutil.which(name)
    if not path:
        sys.exit(f"未找到 {name}，请先通过 Homebrew 安装 ffmpeg。")
    return Path(path).resolve()

queue = [find("ffmpeg"), find("ffprobe")]
installed = {}
packages = {}
while queue:
    source = queue.pop()
    real = source.resolve(strict=True)
    name = source.name
    if name in installed:
        if installed[name][0] != real:
            raise RuntimeError("库名冲突 " + name)
        continue
    islib = name.endswith(".dylib")
    target = (frameworks if islib else helpers) / name
    installed[name] = (real, target)
    shutil.copyfile(real, target)
    target.chmod(0o755)
    origin = real.parents[1]
    package = origin.parent.name + "-" + origin.name
    if package not in packages:
        packages[package] = []
        for file in origin.iterdir():
            if file.is_file() and file.name.upper().startswith(("COPYING", "LICENSE", "NOTICE", "PATENTS")):
                (licenses / package).mkdir(exist_ok=True)
                shutil.copyfile(file, licenses / package / file.name)
    packages[package].append(name)
    changes = []
    if islib:
        changes += ["-id", "@rpath/" + name]
    for dep in linked(real):
        if system(dep):
            continue
        path = Path(dep)
        if not path.is_absolute():
            raise RuntimeError("需要使用 Homebrew 的绝对库路径版媒体组件 " + dep)
        if path.resolve() == real:
            continue
        prefix = "@loader_path/" if islib else "@loader_path/../Frameworks/"
        changes += ["-change", dep, prefix + path.name]
        queue.append(path)
    if changes:
        subprocess.run(["/usr/bin/codesign", "--remove-signature", str(target)],
                       stderr=subprocess.DEVNULL, check=False)
        subprocess.run(["/usr/bin/install_name_tool", *changes, str(target)], check=True)
    subprocess.run(["/usr/bin/codesign", "--force", "--sign", "-", "--timestamp=none", str(target)],
                   check=True, stderr=subprocess.PIPE)

for name, (_, path) in installed.items():
    for dep in linked(path):
        if system(dep) or dep == "@rpath/" + name:
            continue
        if not dep.startswith("@loader_path/") or not (path.parent / dep[13:]).is_file():
            raise RuntimeError(f"未封装依赖 {path.name} → {dep}")
for name in ["ffmpeg", "ffprobe"]:
    subprocess.run([str(helpers / name), "-version"], env={"PATH": "/usr/bin:/bin"},
                   stdout=subprocess.DEVNULL, check=True)
manifest = ["本机媒体组件与许可文件", "",
            "以下文件复制自本机 Homebrew。仅修改了库引用路径和本地签名。", ""]
for package, files in sorted(packages.items()):
    manifest.append(package + "    " + ", ".join(sorted(files)))
(licenses / "Components.txt").write_text("\n".join(manifest) + "\n", encoding="utf-8")
print(f"媒体组件检查通过，共 {len(installed)} 个文件。")
