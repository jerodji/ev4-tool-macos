# EV4 转换器 · macOS

在 Mac 上将本地 `.ev4` 视频转换为 MP4。**推荐[方式二](#2-下载预编译命令行工具推荐)**，下载轻量版，安装 FFmpeg 即可在终端转换。

- [1 构建并使用 App](#1-构建并使用-app)。在访达中打开应用，拖入文件或文件夹。
- [2 下载预编译命令行工具（推荐）](#2-下载预编译命令行工具推荐)。[直接下载 ZIP](https://github.com/jerodji/ev4-tool-macos/releases/latest/download/ev4-tool-macos-arm64.zip)，无需编译。

**请仅处理你有权转换的文件**。
<a name="方式一-构建并使用-app"></a>

## 1 使用方式一: 构建并使用 App

### 1.1 系统和版本要求

| 项目             | 要求或已验证版本                                                                                                                                                         |
| ---------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| 芯片             | Apple 芯片（M 系列，`arm64`）。请使用原生终端。运行 `uname -m` 应输出 `arm64`。                                                                                    |
| macOS            | 建议使用 **macOS 26 或更新版本, 更低的版本尚未验证**。下文流程在 **macOS 27.2.1** 验证。                                                                     |
| Swift 工具链     | 已验证完整 Xcode **27.3（Swift 6.4.4）**，也验证了独立 Command Line Tools **27.2（Swift 6.4.2）** 搭配 **macOS 26.5 SDK**。脚本使用 Swift 5 语言模式。 |
| Python           | **Python 3**。验证版本为 **3.14.5**。                                                                                                                        |
| FFmpeg / FFprobe | 安装 Homebrew 的 `ffmpeg`，它同时提供两条命令。验证版本为 **9.0.2**。脚本会把它们和依赖库一起复制进应用包。                                                      |

### 1.2 安装构建工具

使用完整 Xcode 构建时，首次打开 Xcode 并按提示完成初始化。选择与自己的 macOS 兼容的版本。可查阅 [Apple 的 Xcode 下载和系统要求](https://developer.apple.com/support/xcode/)。

在准备构建的终端里执行以下命令，让当前会话使用 Xcode 提供的 Swift 工具链。如果 Xcode 安装在其他位置，修改路径后再执行。

```sh
export DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer"
xcodebuild -version
xcrun --find swiftc
```

如果只安装了独立 Command Line Tools，且本机已有 `MacOSX26.5.sdk`，可改用下面这组设置。

```sh
export DEVELOPER_DIR="/Library/Developer/CommandLineTools"
export SDKROOT="$DEVELOPER_DIR/SDKs/MacOSX26.5.sdk"
xcrun --show-sdk-path
```

如果还没有 Homebrew，先按 [Homebrew 官方安装说明](https://brew.sh/) 安装，并执行安装程序显示的 Shell 环境设置。随后安装 Python 和媒体工具。

```sh
brew install python ffmpeg
```

运行下面的命令确认当前终端可以找到所需工具。

```sh
uname -m
sw_vers -productVersion
swiftc --version
python3 --version
command -v ffmpeg ffprobe
ffmpeg -version | head -n 1
```

### 1.3 从源码构建

```sh
git clone https://github.com/jerodji/ev4-tool-macos.git
cd ev4-tool-macos
./Scripts/build.sh
```

构建成功后，终端会打印「已构建」，仓库根目录会生成 **EV4 转换器.app**。构建脚本会完成本地签名。日常使用可直接打开生成的应用，运行时所需的媒体工具已经打包。

### 1.4 在 App 中转换

![1797481818143](image/README/1797481818143.png)

1. 点击 **选择文件或文件夹**（⌘O），或拖入一个或多个文件和文件夹。工具会递归查找 EV4 文件，扩展名不区分大小写。
2. 默认使用 **兼容 MP4**。想保留媒体原来的封装和编码时，选择 **保留原格式**。
3. **保存位置**默认为「与各 EV4 原文件同目录」。点击 **更改…** 可指定统一的输出目录，点击 **恢复同目录** 可恢复默认设置。
4. **保留 EV4 原文件**默认勾选。取消勾选后，本批转换结束时，工具会把转换成功的 EV4 原文件移到系统废纸篓。该选项只对本批生效，结束或停止后会自动恢复勾选。
5. 点击 **开始转换**（⌘↩）。可以停止、重试未完成项或移除列表项。点击结果旁的放大镜可在访达中定位文件。

| 模式       | 输出与适用场景                                                                                                                                        |
| ---------- | ----------------------------------------------------------------------------------------------------------------------------------------------------- |
| 兼容 MP4   | 已兼容的 MP4 直接保留。其他容器按需重新封装或转码。例如 WMV 会转换成 H.264 视频和 AAC 音频，便于用 QuickTime 打开。重新编码时画质和文件大小可能变化。 |
| 保留原格式 | 保存解码得到的媒体，保留原始编码。扩展名由实际容器决定，可能是 `.wmv`、`.mp4`、`.mov` 或 `.mkv` 等。某些格式需要支持该编码的播放器。          |

<a name="方式二-下载预编译命令行工具推荐"></a>

## 2 使用方式二: 下载预编译命令行工具（推荐）

**[下载轻量版 ZIP](https://github.com/jerodji/ev4-tool-macos/releases/latest/download/ev4-tool-macos-arm64.zip)** · [SHA-256 校验文件](https://github.com/jerodji/ev4-tool-macos/releases/latest/download/ev4-tool-macos-arm64.zip.sha256) · [所有版本](https://github.com/jerodji/ev4-tool-macos/releases)

适合希望下载后直接在终端转换的用户。压缩包内有 `decrypt` 和使用说明，无需克隆仓库、编译源码或构建 App。

**请仅处理你有权转换的本地文件。**

### 2.1 确认环境并安装 FFmpeg

- **电脑**需要 Apple 芯片（M 系列，`arm64`）。此版本不支持 Intel Mac。
- **系统**的最低编译目标为 macOS 14.0。已在 macOS 27.2.1 和 FFmpeg 9.0.2 上验证。较早的系统还需选择兼容的 FFmpeg 版本。
- **依赖**为 `ffmpeg` 和 `ffprobe`。

已有可用的 FFmpeg 可跳过安装。否则可使用 [Homebrew](https://brew.sh/zh-cn/) 安装 [ffmpeg](https://formulae.brew.sh/formula/ffmpeg) , 会同时提供 ``ffmpeg`` 和 ``ffprobe``。

```sh
brew install ffmpeg
```

### 2.2 下载、校验并解压

在 [GitHub Releases](https://github.com/jerodji/ev4-tool-macos/releases/latest) 的 **Assets** 中下载 `ev4-tool-macos-arm64.zip` 并解压.

### 2.3 如果首次运行遇到 macOS 拦截时

首次运行时，macOS 如果提示无法验证开发者, 需要为 `decrypt` 单独授权。

1. 先在解压目录运行一次 `./decrypt --help`。若系统拦截，请关闭提示。
2. 打开 **系统设置 → 隐私与安全性**，向下滚动到 **安全性**，找到与 `decrypt` 对应的提示。
3. 点击 **仍要打开**，按提示验证身份并确认打开。回到终端，重新运行 `./decrypt --help`。

无需关闭系统安全保护。如果没有「仍要打开」选项，可按[方式一](https://github.com/jerodji/ev4-tool-macos#1-构建并使用-app)自行构建 App。

### 2.4 转换文件

```sh
# 单个文件，结果为同目录下的「第一讲.mp4」
./decrypt "/路径/第一讲.ev4"

# 递归处理，结果分别保存在每个源文件旁
./decrypt "/路径/课程文件夹"

# 统一保存到指定目录，保留输入文件夹的目录结构
./decrypt -o "$HOME/Movies/EV4" "/路径/课程文件夹"

# 仅读取文件信息
./decrypt --info "/路径/第一讲.ev4"

# 保留原始封装和编码
./decrypt --original "/路径/第一讲.ev4"
```

以上命令默认保留 EV4。文件夹会递归扫描，包含隐藏目录，跳过符号链接、应用包内部、废纸篓子目录和以 `._` 开头的系统辅助文件。已有同名结果时，自动生成 `第一讲 (2).mp4` 等新文件。源目录只读时，请用 `-o` 指定可写目录。

### 2.5 可选操作，转换后将 EV4 移到废纸篓

有显式添加 `--trash` 会在转换后将 ev4 移动到废纸篓。

```sh
./decrypt --trash "/路径/课程文件夹"
```

- 例如 `课程/第1章/第一讲.ev4` 会生成 `课程/第1章/第一讲.mp4`。整批转换结束后，工具仅把成功保存结果的 EV4 移到 macOS 废纸篓。其他文件和目录保持原样。
- 转换失败、原文件或结果在处理期间被替换、输出丢失时，工具会跳过对应原文件。若磁盘不支持废纸篓或没有移动权限，工具会报告错误，不会永久删除原文件。
- 按 Control-C 可停止。转换阶段停止会保留本批全部 EV4。移动阶段停止时，已经移走的文件仍在废纸篓中。
- `--trash` 可与 `-o` 或 `--original` 一起使用。只读选项 `--info`（别名 `--viewMeta`）不能和 `--trash` 一起使用。文件名以短横线开头时，在路径前加 `--`。

退出码 `0` 表示成功，`1` 表示扫描、转换或移动时有失败项，`2` 表示参数有误，`130` 表示用户停止。

## 3 支持的格式

### 3.1 输入文件与 EV4 版本

App 和命令行工具都只接受 `.ev4` 文件，扩展名不区分大小写。选择文件夹时，工具会递归查找其中的 EV4 文件。普通 MP4、WMV、MKV 视频以及 `.ev3`、`.ev5` 文件均无法直接导入。

| EV4 版本 | 已测试的编码类型 |
| -------- | ---------------- |
| 100      | 4                |
| 101      | 1                |
| 102      | 2、3、4          |
| 103      | 4                |

### 3.2 EV4 内部的媒体格式

| 类别             | 可识别的格式                                                                                                    |
| ---------------- | --------------------------------------------------------------------------------------------------------------- |
| 视频及多媒体封装 | MP4、MOV、3GP、ASF（WMV）、AVI、FLV、Matroska（MKV）、WebM、MPEG-PS（MPG）、MPEG-TS（TS）、RealMedia（RM）、Ogg |
| 视频裸流         | H.264（AVC）、H.265（HEVC）                                                                                     |
| 音频             | AAC、M4A、MP3、WAV、WMA、Ogg 音频                                                                               |

以上格式尚未全部用真实 EV4 样本逐一验证。实际能否转换还取决于文件是否完整，以及所用的 FFmpeg 是否支持对应的编码。

### 3.3 输出格式

- **兼容 MP4（默认）**。已兼容的 MP4 直接保留。其他视频会按需重新封装或转码，兼容的 H.264、H.265 视频轨道和 AAC 音轨可以直接复用。需要转码时，视频编码为 H.264，音频编码为 AAC。
- **保留原格式（`--original`）**。保留原始封装和编码，工具根据实际媒体内容选择扩展名。例如，EV4 内的 WMV 视频会保存为 `.wmv`。**纯音频 EV4 请使用此模式。**
