# EV4 转换器 · macOS

在 Mac 上将本地 `.ev4` 视频转换为 MP4。**推荐[方式三](#方式三-下载预编译命令行工具推荐)**，下载轻量版，安装 FFmpeg 即可在终端转换。

- [方式一 构建并使用 App](#方式一-构建并使用-app)。在访达中打开应用，拖入文件或文件夹。
- [方式二 使用独立命令行工具](#方式二-使用独立命令行工具)。从源码编译命令行工具，适合希望自行构建的用户。
- [方式三 下载预编译命令行工具（推荐）](#方式三-下载预编译命令行工具推荐)。[直接下载 ZIP](https://github.com/jerodji/ev4-tool-macos/releases/latest/download/ev4-tool-macos-arm64.zip)，无需编译。

双击 **EV4 转换器.app**，把本地 `.ev4` 文件或整个文件夹拖进窗口，点 **开始转换**。结果默认放在应用旁的 **输出** 文件夹。点击 **打开输出目录** 或完成项右侧的放大镜，即可在访达中找到结果。

三种方式均适用于 Apple 芯片 Mac（arm64）。方式一构建的 App 内含 FFmpeg 和 FFprobe，方式二和方式三共用本机安装的媒体工具。所有处理均在本机进行。请仅处理你有权转换的文件。

## 方式一 构建并使用 App

### 系统和版本要求

| 项目 | 要求或已验证版本 |
| --- | --- |
| 芯片 | Apple 芯片（M 系列，`arm64`）。请使用原生终端。运行 `uname -m` 应输出 `arm64`。 |
| macOS | 建议使用 **macOS 26 或更新版本**。下文流程在 **macOS 27.2.1** 验证。 |
| Swift 工具链 | 已验证完整 Xcode **27.3（Swift 6.4.4）**，也验证了独立 Command Line Tools **27.2（Swift 6.4.2）** 搭配 **macOS 26.5 SDK**。脚本使用 Swift 5 语言模式。 |
| Python | **Python 3**。验证版本为 **3.14.5**。 |
| FFmpeg / FFprobe | 安装 Homebrew 的 `ffmpeg`，它同时提供两条命令。验证版本为 **9.0.2**。脚本会把它们和依赖库一起复制进应用包。 |

Swift 主程序的部署目标是 macOS 14.0。完整应用的最低运行版本还取决于构建时内置的 FFmpeg、FFprobe 和动态库。本次验证使用的媒体组件以 **macOS 26.0** 为最低部署目标。较早的 macOS 版本尚未验证整套构建和转换流程。

### 1. 安装构建工具

使用完整 Xcode 构建时，首次打开 Xcode 并按提示完成初始化。选择与自己的 macOS 兼容的版本。可查阅 [Apple 的 Xcode 下载和系统要求](https://developer.apple.com/support/xcode/)。

在准备构建的终端里执行以下命令，让当前会话使用 Xcode 提供的 Swift 工具链。如果 Xcode 安装在其他位置，修改路径后再执行。

```sh
export DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer"
xcodebuild -version
xcrun --find swiftc
```

如果只安装了独立 Command Line Tools，且本机已有 `MacOSX26.5.sdk`，可改用下面这组设置。我在本机验证了这套组合能生成 App。独立工具默认选用 macOS 27.2 SDK 时，图形界面的编译会报 `SwiftUIMacros` 缺失。

```sh
export DEVELOPER_DIR="/Library/Developer/CommandLineTools"
export SDKROOT="$DEVELOPER_DIR/SDKs/MacOSX26.5.sdk"
xcrun --show-sdk-path
```

如果还没有 Homebrew，先按 [Homebrew 官方安装说明](https://brew.sh/) 安装，并执行安装程序显示的 Shell 环境设置。随后安装 Python 和媒体工具。

```sh
brew install python ffmpeg
```

运行下面的命令确认当前终端可以找到所需工具。若出现 `brew: command not found`，且 Homebrew 已安装在 Apple 芯片默认路径，可先执行 `eval "$(/opt/homebrew/bin/brew shellenv)"`。

```sh
uname -m
sw_vers -productVersion
swiftc --version
python3 --version
command -v ffmpeg ffprobe
ffmpeg -version | head -n 1
```

### 从源码构建

```sh
git clone https://github.com/jerodji/ev4-tool-macos.git
cd ev4-tool-macos
./Scripts/build.sh
```

构建成功后，终端会打印「已构建」，仓库根目录会生成 **EV4 转换器.app** 和 **输出/**。构建脚本会完成本地签名。日常使用可直接打开生成的应用，运行时所需的媒体工具已经打包。

### 验证并打开

```sh
codesign --verify --deep --strict "EV4 转换器.app"
./decrypt --help
open "EV4 转换器.app"
```

签名校验成功时通常没有输出。`./decrypt --help` 应显示中文命令行帮助。也可以在访达中双击 **EV4 转换器.app**。在图形界面中转换时，结果默认保存到应用旁的 **输出/** 目录。

### 在 App 中转换

1. 点击 **选择文件或文件夹**（⌘O），或直接拖放。可以多选。添加文件夹时会递归查找 `.ev4` 和 `.EV4`，跳过隐藏项、应用包及目录内的符号链接。
2. 默认选中 **兼容 MP4**。如果只想取出原始媒体，可改选 **保留原格式**。
3. 确认 **保存位置**。点击 **更改…** 可以指定其他目录。默认路径为 `ev4-tool-macos/输出/`。
4. 点击 **开始转换**（⌘↩）。任务按顺序执行。可以停止后继续未完成的任务，也可以单独移除列表项。

| 模式       | 输出与适用场景                                                                                                                                        |
| ---------- | ----------------------------------------------------------------------------------------------------------------------------------------------------- |
| 兼容 MP4   | 已兼容的 MP4 直接保留。其他容器按需重新封装或转码。例如 WMV 会转换成 H.264 视频和 AAC 音频，便于用 QuickTime 打开。重新编码时画质和文件大小可能变化。 |
| 保留原格式 | 保存解码得到的媒体，保留原始编码。扩展名由实际容器决定，可能是 `.wmv`、`.mp4`、`.mov` 或 `.mkv` 等。某些格式需要支持该编码的播放器。          |

**文件保护**

- 只读打开源文件。同一队列内按路径去重。批量选择 `课程/第1章/示例.ev4` 的上级文件夹 `课程` 时，默认生成 `输出/课程/第1章/示例.mp4`。
- 如果已有 `示例.mp4`，新结果会自动命名为 `示例 (2).mp4`，依此类推。
- 正常停止或失败时，自动清理当前文件的临时数据，已完成结果保留。清空列表不会删除磁盘文件。
- 转码阶段会同时存放原始视频和 MP4，请预留足够空间。强制退出或断电后，输出目录可能留下以 `.ev4-` 开头的临时文件夹。

## 方式二 使用独立命令行工具

这条路径直接编译 Swift 命令行程序，无需生成 `.app`。在 Apple 芯片 Mac 上，构建只需要 Swift 命令行工具。转换时使用 `PATH` 中的 `ffmpeg` 和 `ffprobe`。已在 **macOS 27.2.1** 上使用独立 Command Line Tools **27.2（Swift 6.4.2）** 的默认 SDK 和 FFmpeg **9.0.2** 验证。Python 仅用于运行测试。

### 安装并构建 CLI

如果尚未安装 Apple 工具链，运行 `xcode-select --install`，按系统提示完成安装。已安装 Xcode 或独立 Command Line Tools 的读者可跳过这一步。安装 [Homebrew](https://brew.sh/) 后，在终端运行下列命令。已经克隆仓库的读者可跳过 `git clone`。

```sh
brew install ffmpeg
git clone https://github.com/jerodji/ev4-tool-macos.git
cd ev4-tool-macos
./Scripts/build-cli.sh
./.build/decrypt --help
```

看到中文命令行帮助后，即可开始转换。如果找不到 `ffmpeg` 或 `ffprobe`，先运行 `command -v ffmpeg ffprobe` 检查当前终端的 `PATH`。

### 转换示例

```sh
# 转换单个文件，默认保存到视频所在目录
./.build/decrypt "/路径/视频 01.ev4"

# 递归处理文件夹，并指定保存位置
./.build/decrypt -o "./输出/课程" "/路径/课程文件夹"

# 仅读取文件信息
./.build/decrypt --info "/路径/视频 01.ev4"

# 保留原始封装及编码，例如 WMV
./.build/decrypt --original -o "./输出/原格式" "/路径/视频 01.ev4"
```

在终端中输入命令和一个空格后，也可以把文件或文件夹拖进终端来补全路径。已按方式一构建 App 的读者仍可使用原来的 `./decrypt`，它会调用 App 内的命令行入口。所有命令行入口都默认将结果保存在对应源文件旁，递归转换时也一样。指定 `-o` 后会在目标目录下保留输入文件夹的目录结构。图形界面的默认保存位置仍为应用旁的「输出」目录。

`--info` 和 `--viewMeta` 只读文件元数据。尺寸和时长取自 EV4 描述字段，可能被取整。转换完成后的摘要来自实际媒体流。`-o` 和 `--output` 指定目录。按 Control-C 可停止批处理。文件名以短横线开头时，在路径前加 `--`。

退出码 `0` 表示成功，`1` 表示存在失败项，`2` 表示参数有误，`130` 表示用户停止。

## 方式三 下载预编译命令行工具（推荐）

**[下载轻量版 ZIP](https://github.com/jerodji/ev4-tool-macos/releases/latest/download/ev4-tool-macos-arm64.zip)** · [SHA-256 校验文件](https://github.com/jerodji/ev4-tool-macos/releases/latest/download/ev4-tool-macos-arm64.zip.sha256) · [所有版本](https://github.com/jerodji/ev4-tool-macos/releases)

适合希望下载后直接在终端转换的用户。压缩包内有 `decrypt` 和使用说明，无需克隆仓库、编译源码或构建 App。请仅处理你有权转换的本地文件。

### 1. 确认环境并安装 FFmpeg

- **电脑**需要 Apple 芯片（M 系列，`arm64`）。此版本不支持 Intel Mac。
- **系统**的最低编译目标为 macOS 14.0。已在 macOS 27.2.1 和 FFmpeg 9.0.2 上验证。较早的系统还需选择兼容的 FFmpeg 版本。
- **转换依赖**为 `ffmpeg` 和 `ffprobe`，终端应能通过 `PATH` 找到这两条命令。转码需要 `libx264` 和 `aac` 编码器。只运行 `--help` 或 `--info` 无需 FFmpeg。

已有可用的 FFmpeg 可跳过安装。使用 [Homebrew](https://brew.sh/zh-cn/) 时，安装 [ffmpeg](https://formulae.brew.sh/formula/ffmpeg) 会同时提供两条命令。

```sh
brew install ffmpeg
command -v ffmpeg ffprobe
```

最后一条命令应输出两个可执行文件的路径。运行预编译工具无需 Xcode、Swift 编译器、Python 或开发者账号。Homebrew 安装过程中可能会另行提示安装 Apple 命令行工具。

### 2. 下载、校验并解压

在 [GitHub Releases](https://github.com/jerodji/ev4-tool-macos/releases/latest) 的 **Assets** 中下载 `ev4-tool-macos-arm64.zip` 和对应的 `.zip.sha256`。GitHub 自动生成的 `Source code` 压缩包只包含源码。

假设两个文件都保存在「下载」目录，运行以下命令校验压缩包。

```sh
cd "$HOME/Downloads"
shasum -a 256 -c ev4-tool-macos-arm64.zip.sha256
```

确认显示 `ev4-tool-macos-arm64.zip: OK` 后，在访达中双击 ZIP 解压。若校验失败，请停止使用并从同一版本重新下载。打开终端，进入解压后的文件夹并查看帮助。

```sh
cd "$HOME/Downloads/ev4-tool-macos-arm64"
./decrypt --help
```

如果解压到了其他位置，将上面的目录替换为实际路径。看到中文帮助后即可开始转换。

### 3. 首次运行遇到 macOS 拦截时

轻量版使用本机临时签名（Ad Hoc），未使用 Developer ID 签名，也未经过 Apple 公证。首次运行时，macOS 可能提示无法验证开发者。仅在确认来源可信且校验通过后，为 `decrypt` 单独授权。

1. 先在解压目录运行一次 `./decrypt --help`。若系统拦截，请关闭提示。
2. 打开 **系统设置 → 隐私与安全性**，向下滚动到 **安全性**，找到与 `decrypt` 对应的提示。
3. 点击 **仍要打开**，按提示验证身份并确认打开。回到终端，重新运行 `./decrypt --help`。

无需关闭系统安全保护。如果没有「仍要打开」选项，可按仓库 README 中的方式二从源码构建。受管理的 Mac 请联系管理员。若系统报告恶意软件或文件损坏，请停止运行。详见 [Apple 官方说明](https://support.apple.com/zh-cn/102445)。

### 4. 转换文件

在解压目录中运行命令。把示例路径换成实际路径，也可以输入 `./decrypt ` 后将文件或文件夹拖进终端，再按回车。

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

源文件保持不变。已有同名结果时，自动生成 `第一讲 (2).mp4` 等新文件。源目录只读时，请用 `-o` 指定可写目录。

## 兼容性与排错

- 原项目提供的是已编译的 Windows 程序。本目录用 Swift 重新实现了本机文件解析、单文件和递归批量转换。没有联网取证书、删除源文件或覆盖已有文件的功能。
- 已在这台 Mac 上使用一段版本 102、类型 4 的实际 EV4 验证。原始 WMV3 / WMA 音视频转换后为 1428 × 868 的 H.264 / AAC，视频时长 243.5 秒。通过了完整音视频解码及 AVFoundation 播放能力、分段取帧和音轨读取检查。
- 其他编码路径由合成测试数据覆盖，尚未逐一用真实版本验证。无法识别元数据时检查文件是否下载完整、是否属于兼容的 EV4 格式。单个文件失败不会阻断后面的文件。
- 若遇到 MP4 封装或编码错误，试用 **保留原格式**。输出目录不可写时，选择一个有写入权限的位置。
- 应用使用本机临时签名，未做 Developer ID 公证。移动程序时建议整体移动 `ev4-tool-macos`，以便命令行入口继续找到应用。请保留应用包内部结构。

## 源码与复测

| 位置                                           | 内容                                                |
| ---------------------------------------------- | --------------------------------------------------- |
| `Sources/`                                   | Swift 解码、批处理、媒体处理、命令行和 SwiftUI 界面 |
| `Resources/`                                 | 应用描述与文件关联声明                              |
| `Scripts/`                                   | 构建、图标生成及媒体依赖封装                        |
| `Tests/`                                     | 合成样本、批处理、界面队列和 macOS 播放检查         |
| `EV4 转换器.app/Contents/Resources/Notices/` | 本机媒体组件清单及随附许可文本                      |

重新构建时，先退出正在运行的应用，再执行 `./Scripts/build.sh`。构建完成后，可在仓库根目录执行以下测试。

```sh
./Tests/run.sh
./Tests/run.sh "/路径/已转换的视频.mp4"
```

测试会在当前目录内临时生成短片并自动清理。传入路径时会额外使用 AVFoundation 检查指定视频。构建独立命令行工具后，可执行 `python3 -B Tests/integration.py --standalone` 验证其转换功能。

发布轻量版时，运行 `./Scripts/package-cli.sh`。脚本会重建命令行工具，打包后解压并执行集成测试，验证通过后将 ZIP 和 SHA-256 校验文件放在 `.build/release/`。打包测试需要 Python 3 和 FFmpeg。
