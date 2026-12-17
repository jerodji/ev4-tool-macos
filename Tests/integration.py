#!/usr/bin/env python3
"""Offline integration tests with tiny, generated audio/video and artificial EV4 records."""
import ctypes
import hashlib
import json
import os
from pathlib import Path
import shutil
import signal
import struct
import subprocess
import sys
import tempfile
import time
import uuid

root = Path(__file__).resolve().parent.parent
standalone = sys.argv[1:2] == ["--standalone"]
if standalone:
    cli = Path(sys.argv[2]).resolve() if len(sys.argv) == 3 else root / ".build" / "decrypt"
    ffmpeg = shutil.which("ffmpeg")
    ffprobe = shutil.which("ffprobe")
    if not ffmpeg or not ffprobe:
        sys.exit("请先安装 FFmpeg 并将 ffmpeg、ffprobe 加入 PATH。")
    cli_env = os.environ.copy()
else:
    cli = root / "decrypt"
    helpers = root / "EV4 转换器.app" / "Contents" / "Helpers"
    ffmpeg = helpers / "ffmpeg"
    ffprobe = helpers / "ffprobe"
    cli_env = {**os.environ, "PATH": "/usr/bin:/bin"}
encrypt = ctypes.CDLL("/usr/lib/libSystem.B.dylib").CCCrypt

def ecb(data, key):
    assert len(key) == 16 and len(data) % 16 == 0
    buffer = ctypes.create_string_buffer(len(data) + 16)
    length = ctypes.c_size_t()
    assert encrypt(0, 0, 2, key, len(key), None, data, len(data), buffer, len(buffer),
                   ctypes.byref(length)) == 0
    return buffer.raw[:length.value]

def fit(text, version):
    data = text.encode("utf-8")
    if version == 100:
        return (data * 16)[:16]
    padding = bytearray()
    x = len(data)
    while len(data) + len(padding) < 16:
        x = 33 + (sum(data) + x) % 94
        padding.append(x)
    return (data + padding)[:16]

def number(text):
    h = 0
    for c in text:
        h = ((h << 4) + ord(c)) & 0xffffffff
        g = h & 0xf0000000
        h = (h ^ (g >> 24)) & ~g
    return h

def wrap_block(data, kind, text, version):
    if kind == 4:
        n = len(data) // 16 * 16
        return ecb(data[:n], fit(text, version)) + bytes(c ^ 54 for c in data[n:])
    h = number(text)
    if kind == 1:
        masks = [h % 250 + 2]
    elif kind == 2:
        start = ((h & 255) + (h >> 24) + ((h >> 16) & 255) + ((h >> 8) & 65535)) % 245
        masks = list(range(start, start + 8))
    else:
        masks = [(h >> 24) & 255, (h >> 16) & 255, (h >> 8) & 65535, (h + 2) & 255]
        avg = sum(masks) // 4
        for i, word in enumerate(masks):
            if not word:
                masks[i] = (1 + (masks[i-1] if i else 0) + avg) % 256
    output = bytearray()
    for i, b in enumerate(data):
        idx = i % len(masks)
        k = masks[idx]
        c = ((b ^ k) + k) & 255
        if kind == 2:
            masks[idx] = c
        output.append(c)
    return bytes(output)

def fixture(media, kind=4, version=102):
    text = "demo数据" if kind != 3 else "abc"
    block = text.encode("utf-8").ljust(32, b"\0")
    end = struct.pack(">I", 32) + ecb(block, fit("fenlan==ieway", version))
    values = (f"tag:www.ieway.cn|version:{version}|enctype:{kind}|passwd:{end.hex()}|next_fp:0|").encode()
    record = bytearray(2048)
    record[0] = version
    record[66:70] = b"EWAY"
    record[133:137] = struct.pack(">I", 192)
    label = "cn.ieway_ifenlan.com" if version > 102 else "ieway_ifenlan.com.cn"
    record[137:329] = ecb(values.ljust(192, b"\0"), fit(label, version))
    n = 1 << 20
    return b"".join(wrap_block(media[i:i+n], kind, text, version)
                    for i in range(0, len(media), n)) + record

def command(*args, status=0):
    result = subprocess.run([cli, *args], text=True, capture_output=True,
                            env=cli_env, timeout=45)
    assert result.returncode == status, (args, result.returncode, result.stdout, result.stderr)
    return result.stdout

def write_video(path, seconds=1, legacy=False):
    video = ["-c:v", "wmv2", "-c:a", "wmav2"] if legacy else ["-c:v", "libx264", "-pix_fmt", "yuv420p", "-c:a", "aac"]
    subprocess.run([ffmpeg, "-nostdin", "-v", "error", "-f", "lavfi", "-i", "testsrc2=s=320x180:r=15",
                    "-f", "lavfi", "-i", "sine=f=440:r=44100", "-t", str(seconds), *video, path], check=True)
    return path.read_bytes()

def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()

def verify_mp4(file):
    info = subprocess.check_output([ffprobe, "-v", "error", "-of", "json", "-show_entries",
                                    "stream=codec_name", file])
    streams = {s["codec_name"] for s in json.loads(info)["streams"]}
    assert streams == {"aac", "h264"}, streams
    subprocess.run([ffmpeg, "-nostdin", "-v", "error", "-xerror", "-i", file, "-f", "null", "-"], check=True)

def check_trash(tmp, payload, gui=None):
    # Opt-in only. Recover just our uniquely named fixtures after checking the system Trash.
    folder = tmp / ("界面批次" if gui else "命令行批次")
    nested = folder / "第二层" / "第三层"
    nested.mkdir(parents=True)
    sources = [parent / f"EV4-test-{uuid.uuid4().hex}.Ev4" for parent in (folder, nested)]
    for source in sources:
        source.write_bytes(fixture(payload))
    before = [digest(source) for source in sources]
    broken = nested / "损坏.ev4"
    broken.write_bytes(b"broken")
    other = folder / "其他文件.txt"
    other.write_bytes(b"keep")
    (folder / "链接.ev4").symlink_to(sources[1])
    existing = sources[0].with_suffix(".mp4")
    existing.write_bytes(payload)
    before_mp4 = existing.stat()
    partial = sources[1].with_suffix(".mp4")
    partial.write_bytes(payload[:len(payload)//2])
    broken.with_suffix(".mp4").write_bytes(payload)  # A namesake must not excuse a broken EV4.
    try:
        if gui:
            subprocess.run([gui, "--trash-test", folder], check=True, timeout=30)
        else:
            log = command("--trash", folder, sources[0], status=1)
            assert "已移到废纸篓 2 个" in log and "已跳过 1 个" in log and "重新转换 1 个" in log, log
        for source in sources:
            assert not source.exists()
        assert existing.read_bytes() == payload and existing.stat().st_ino == before_mp4.st_ino
        assert existing.stat().st_mtime_ns == before_mp4.st_mtime_ns
        assert not sources[0].with_name(sources[0].stem + " (2).mp4").exists()
        assert sources[1].with_suffix(".mp4").read_bytes() == payload
        assert broken.read_bytes() == b"broken" and other.read_bytes() == b"keep"
        assert (folder / "链接.ev4").is_symlink()
    finally:
        for source, expected in zip(sources, before):
            if not source.exists():
                moved = Path.home() / ".Trash" / source.name
                assert not moved.is_symlink() and digest(moved) == expected
                moved.rename(source)
    print("通过  " + ("界面" if gui else "命令行") + "递归混合批次、仅成功项移到系统废纸篓、原文件取回校验")

def check(tmp):
    src = tmp / "输入 案例"
    out = tmp / "输出 案例"
    child = src / "第二级"
    child.mkdir(parents=True)
    original = write_video(tmp / "video.mp4")
    ext = 1048576 + 29 - len(original)
    movie = original + struct.pack(">I4s", ext, b"free") + bytes(ext - 8)
    examples = []
    for i, v in [(1, 101), (2, 102), (3, 102), (4, 100), (4, 102), (4, 103)]:
        source = (child if i > 1 else src) / f"测试 {i}-{v}.EV4"
        source.write_bytes(fixture(movie, i, v))
        examples.append(source)
    hidden = child / ".子目录" / "第三级" / ".示例.Ev4"
    hidden.parent.mkdir(parents=True)
    hidden.write_bytes(fixture(movie))
    examples.append(hidden)
    fingerprints = [digest(p) for p in examples]
    (child / "隐藏循环").symlink_to(src)
    (src / "._元数据.ev4").write_bytes(b"ignored")
    (src / ".Trash").mkdir()
    (src / ".Trash" / "忽略.ev4").write_bytes(b"ignored")
    (src / "链接.ev4").symlink_to(examples[0])
    (src / "说明.txt").write_text("ignored", encoding="utf-8")
    assert "7 个" in command("--info", src, examples[0])
    assert "--trash" in command("--help")
    command("--info", "--trash", src, status=2)
    command("--trash", src / "链接.ev4", status=1)
    assert fingerprints == [digest(p) for p in examples]
    assert not out.exists() and not list(src.rglob("*.mp4"))
    command("-o", out, src, examples[0])
    assert not list(src.rglob("*.mp4"))
    for source in examples:
        target = out / source.relative_to(tmp).with_suffix(".mp4")
        assert target.read_bytes() == movie, target
    assert len(list(out.rglob("*.mp4"))) == len(examples)
    assert fingerprints == [digest(p) for p in examples]
    print("通过  递归、中文与空格、扩展名大小写、去重、防循环、分块读取、原 MP4 字节一致")

    if standalone:
        minimal = {**cli_env, "PATH": "/usr/bin:/bin"}
        for args, status in [(["--info", examples[0]], 0), ([examples[0]], 1)]:
            result = subprocess.run([cli, *args], text=True, capture_output=True, env=minimal, timeout=10)
            assert result.returncode == status, (args, result.stdout, result.stderr)
        assert "ffprobe" in result.stderr and not list(src.rglob(".ev4-*"))
        assert not examples[0].with_suffix(".mp4").exists()
        print("通过  未安装 FFmpeg 时可读取信息，转换时提示缺少 ffprobe 并清理临时文件")
    command(src, examples[0])
    for source in examples:
        assert source.with_suffix(".mp4").read_bytes() == movie
    assert len(list(src.rglob("*.mp4"))) == len(examples)
    first = examples[0].with_suffix(".mp4")
    before_mp4 = first.stat()
    assert "已跳过 7 个" in command(src)
    assert first.stat().st_ino == before_mp4.st_ino and first.stat().st_mtime_ns == before_mp4.st_mtime_ns
    assert "已跳过 7 个" in command("-o", out, src)
    first.write_bytes(b"")
    last = examples[-1].with_suffix(".mp4")
    last.write_bytes(movie[:128])
    log = command(examples[0], examples[-1])
    assert "重新转换 2 个" in log, log
    assert first.read_bytes() == movie and last.read_bytes() == movie
    assert len(list(src.rglob("*.mp4"))) == len(examples)
    print("通过  同目录及指定目录跳过完整结果、原路径修复空文件和截断 MP4、没有重复副本")
    assert fingerprints == [digest(p) for p in examples]
    assert not list(src.rglob(".ev4-*"))
    print("通过  按各源文件目录保存、递归和多路径、默认同名保护、显式指定输出目录")

    old = tmp / "旧格式.ev4"
    wmv = write_video(tmp / "video.wmv", legacy=True)
    old.write_bytes(fixture(wmv))
    command("--original", old)
    assert old.with_suffix(".wmv").read_bytes() == wmv
    assert "已跳过 1 个" in command("--original", old)
    assert not (tmp / "旧格式 (2).wmv").exists()
    command(old)
    verify_mp4(old.with_suffix(".mp4"))
    command("-o", out, "--original", old)
    assert (out / "旧格式.wmv").read_bytes() == wmv
    existing = out / "旧格式.mp4"
    existing.write_bytes(b"invalid mp4")
    assert "重新转换 1 个" in command("--output", out, old)
    verify_mp4(existing)
    assert not (out / "旧格式 (2).mp4").exists()
    # Simulate legacy output without an extended attribute by copying just the bytes.
    legacy = old.with_suffix(".mp4")
    legacy.unlink()
    legacy.write_bytes(existing.read_bytes())
    same = legacy.stat()
    assert "已跳过 1 个" in command(old)
    assert legacy.stat().st_ino == same.st_ino and legacy.stat().st_mtime_ns == same.st_mtime_ns
    existing.write_bytes(existing.read_bytes()[:existing.stat().st_size//2])
    assert "重新转换 1 个" in command("--output", out, old)
    verify_mp4(existing)
    print("通过  无标记的旧版转码结果完整性检查、可读文件头但媒体数据截断时重转")
    # Even with a readable header, a truncated MP4 extracted from an EV4 isn't a success.
    corrupt = tmp / "坏音视频.ev4"
    corrupt.write_bytes(fixture(existing.read_bytes()[:existing.stat().st_size//2]))
    corrupt_before = digest(corrupt)
    corrupt.with_suffix(".mp4").write_bytes(b"broken")
    command("--trash", corrupt, status=1)
    assert digest(corrupt) == corrupt_before and corrupt.with_suffix(".mp4").read_bytes() == b"broken"
    print("通过  重新转换时解码失败，保留 EV4 和原路径，不发布坏结果")

    different = tmp / "不同音轨"
    different.mkdir()
    alternate = different / "旧格式.mp4"
    subprocess.run([ffmpeg, "-nostdin", "-v", "error", "-i", existing, "-f", "lavfi", "-i",
                    "sine=f=1000:r=44100", "-map", "0:v", "-map", "1:a", "-c:v", "copy",
                    "-c:a", "aac", "-shortest", alternate], check=True)
    other_digest = digest(alternate)
    assert "新转换 1 个" in command("-o", different, old)
    assert digest(alternate) == other_digest
    verify_mp4(different / "旧格式 (2).mp4")
    print("通过  画面相同、音轨不同的同名视频单独保留")
    # An unrelated, playable file has the same name, dimensions, duration and streams.
    unrelated = tmp / "其他.mp4"
    subprocess.run([ffmpeg, "-nostdin", "-v", "error", "-f", "lavfi", "-i", "color=blue:s=320x180:r=15",
                    "-f", "lavfi", "-i", "sine=f=440:r=44100", "-t", "1", "-c:v", "libx264", "-c:a", "aac", unrelated], check=True)
    existing.write_bytes(unrelated.read_bytes())
    command("-o", out, old)
    assert existing.read_bytes() == unrelated.read_bytes()
    verify_mp4(out / "旧格式 (2).mp4")
    assert "已跳过 1 个" in command("-o", out, old)
    assert not (out / "旧格式 (3).mp4").exists()
    print("通过  WMV 保留原格式、转码、逐帧解码、同名保护")

    broken = tmp / "损坏.ev4"
    broken.write_bytes(b"EV4")
    command("-o", out, broken, old, status=1)
    assert not (out / "旧格式 (3).mp4").exists()
    assert not (out / "损坏.mp4").exists()
    for invalid in [bytes(5000), b"abc"*2048, fixture(b"no media here"), fixture(original, 9)]:
        broken.write_bytes(invalid)
        command("-o", out, broken, status=1)
    failed = tmp / "重试失败.ev4"
    failed.write_bytes(fixture(b"not a video"))
    failed.with_suffix(".mp4").write_bytes(b"partial")
    bad_digest = digest(failed)
    command("--trash", failed, status=1)
    assert digest(failed) == bad_digest and failed.with_suffix(".mp4").read_bytes() == b"partial"
    symlink_source = tmp / "软链接.ev4"
    symlink_source.write_bytes(fixture(original))
    symlink = symlink_source.with_suffix(".mp4")
    symlink.symlink_to(failed.with_suffix(".mp4"))
    command(symlink_source)
    assert symlink.is_symlink() and symlink.read_bytes() == b"partial"
    assert (tmp / "软链接 (2).mp4").read_bytes() == original
    command("-o", out, tmp / "不存在.ev4", status=1)
    command("-o", status=2)
    command("--unknown", status=2)
    command("--help")
    assert not list(out.rglob(".ev4-*"))
    print("通过  无效文件、未知类型、错误参数、继续处理下一项、失败后清理")

    cancel = tmp / "中止测试.ev4"
    cancel.write_bytes(fixture(write_video(tmp / "long.wmv", seconds=90, legacy=True)))
    before = digest(cancel)
    proc = subprocess.Popen([cli, "--trash", "-o", out, examples[0], cancel], env=cli_env,
                            stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    try:
        end = time.monotonic() + 15
        while not list(out.glob(".ev4-*/converted.mp4")) and proc.poll() is None and time.monotonic() < end:
            time.sleep(0.02)
        assert proc.poll() is None and list(out.glob(".ev4-*/converted.mp4")), "没有进入转码阶段"
        proc.send_signal(signal.SIGINT)
        stdout, stderr = proc.communicate(timeout=8)
        assert proc.returncode == 130, (proc.returncode, stdout, stderr)
    finally:
        if proc.poll() is None:
            proc.terminate()
            proc.wait(timeout=8)
    assert not list(out.glob(".ev4-*")) and not (out / "中止测试.mp4").exists()
    assert digest(cancel) == before and digest(examples[0]) == fingerprints[0]
    assert (out / examples[0].with_suffix(".mp4").name).read_bytes() == movie
    print("通过  转码中停止、取消后清理、源文件校验")
    real_trash = os.environ.get("EV4_TEST_TRASH") == "1"
    if real_trash:
        check_trash(tmp, original)
    if not standalone and len(sys.argv) == 2:
        if real_trash:
            check_trash(tmp, original, sys.argv[1])
        subprocess.run([sys.argv[1], old, broken, out], check=True, timeout=30)

if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix=".test-", dir=root) as folder:
        check(Path(folder))
