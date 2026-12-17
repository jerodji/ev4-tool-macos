import SwiftUI
import AppKit

private let ocean = Color(red: 0.03, green: 0.48, blue: 0.66)
private let mintBlue = Color(red: 0.09, green: 0.70, blue: 0.68)

struct ConverterView: View {
    @ObservedObject var model: QueueModel
    @State private var targeted = false
    @Environment(\.colorScheme) var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            header
            Group {
                if model.items.isEmpty { emptyState }
                else { queue }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                RoundedRectangle(cornerRadius: 17, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor).opacity(scheme == .dark ? 0.6 : 0.86))
                RoundedRectangle(cornerRadius: 17, style: .continuous)
                    .fill(ocean.opacity(targeted ? 0.12 : 0))
                RoundedRectangle(cornerRadius: 17, style: .continuous)
                    .strokeBorder(targeted ? ocean : Color.secondary.opacity(0.24),
                                  style: StrokeStyle(lineWidth: targeted ? 2 : 1,
                                                     dash: model.items.isEmpty ? [7, 5] : []))
            }
            .clipShape(RoundedRectangle(cornerRadius: 17, style: .continuous))
            options
            Divider()
            footer
        }
        .padding(.horizontal, 26)
        .padding(.top, 10)
        .padding(.bottom, 22)
        .frame(minWidth: 620, minHeight: 520)
        .background(Color(nsColor: .windowBackgroundColor))
        .dropDestination(for: URL.self) { urls, _ in
            guard !model.busy, !urls.isEmpty else { return false }
            model.add(urls)
            return true
        } isTargeted: { inside in targeted = inside && !model.busy }
        .alert("EV4 转换器", isPresented: Binding(
            get: { model.message != nil },
            set: { if !$0 { model.message = nil } })) {
            Button("好", role: .cancel) { model.message = nil }
        } message: { Text(model.message ?? "") }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(nsImage: NSApplication.shared.applicationIconImage)
                .resizable().interpolation(.high).frame(width: 51, height: 51)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text("EV4 转换器").font(.system(size: 22, weight: .bold))
                if model.items.isEmpty {
                    Text("将本地 EV4、EV4A 视频转换为 MP4").font(.callout).foregroundStyle(.secondary)
                } else {
                    Text("共 \(model.items.count) 个文件  ·  已处理 \(model.finished) 个")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
            Spacer()
            if !model.items.isEmpty {
                Button("清空列表", action: model.clear).buttonStyle(.plain).foregroundStyle(.secondary)
                    .disabled(model.busy).help("只清空列表，保留所有文件")
                Button(action: model.pick) { Label("添加", systemImage: "plus") }
                    .disabled(model.busy).controlSize(.large)
            } else {
                Label("仅在本机处理", systemImage: "lock.shield")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 0) {
            if model.scanning {
                ProgressView().controlSize(.regular)
                Text("正在查找 EV4、EV4A 视频…").padding(.top, 16)
            } else {
                Image(systemName: targeted ? "tray.and.arrow.down.fill" : "film.stack")
                    .font(.system(size: 40, weight: .medium))
                    .foregroundStyle(LinearGradient(colors: [mintBlue, ocean], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(height: 54)
                    .accessibilityHidden(true)
                Text(targeted ? "松开即可添加" : "拖入 EV4、EV4A 文件或文件夹")
                    .font(.system(size: 18, weight: .semibold))
                    .padding(.top, 10)
                Text("自动扫描子目录。EV4A 仅支持模式 110，转换需授权参数。")
                    .font(.callout).foregroundStyle(.secondary).padding(.top, 6)
                Button(action: model.pick) { Label("选择文件或文件夹", systemImage: "folder") }
                    .controlSize(.large).buttonStyle(.borderedProminent).tint(ocean).padding(.top, 17)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var queue: some View {
        ScrollViewReader { scroller in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(model.items) { item in
                        itemRow(item).id(item.id)
                        if item.id != model.items.last?.id { Divider().padding(.leading, 56) }
                    }
                }
                .padding(.vertical, 4)
            }
            .onChange(of: model.active?.id) { _, id in
                if let id { scroller.scrollTo(id) }
            }
        }
    }

    private func itemRow(_ item: QueueItem) -> some View {
        HStack(spacing: 13) {
            Group {
                if item.failure != nil {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                } else if item.result?.action == .skipped {
                    Image(systemName: "forward.end.circle.fill").foregroundStyle(ocean)
                } else if item.result != nil {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                } else if item.processing {
                    ProgressView(value: item.fraction).progressViewStyle(.circular).tint(ocean)
                } else {
                    Image(systemName: "film").foregroundStyle(ocean)
                }
            }
            .font(.system(size: 19, weight: .medium)).frame(width: 25, height: 25)
            VStack(alignment: .leading, spacing: 5) {
                Text(item.result?.url.lastPathComponent ?? item.job.source.lastPathComponent)
                    .font(.body.weight(.medium)).lineLimit(1).truncationMode(.middle)
                Text(item.status)
                    .font(.callout).foregroundStyle(item.failure != nil ? Color.orange : .secondary)
                    .lineLimit(1).truncationMode(.tail)
            }
            .help(item.failure ?? item.result?.url.path ?? item.job.source.path)
            Spacer(minLength: 4)
            if item.processing {
                Text("\(Int(item.fraction * 100))%").font(.callout.monospacedDigit()).foregroundStyle(.secondary)
            } else if let result = item.result {
                if let error = item.failure {
                    Button("查看原因") { model.message = error }.buttonStyle(.link)
                }
                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([result.url])
                } label: { Image(systemName: "magnifyingglass") }
                    .buttonStyle(.borderless).help("在访达中显示").accessibilityLabel("在访达中显示")
            } else if let error = item.failure {
                Button("查看原因") { model.message = error }.buttonStyle(.link)
            }
            if !model.busy {
                Button { model.remove(item.id) } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary)
                }.buttonStyle(.plain).help("从列表移除").accessibilityLabel("从列表移除")
            }
        }
        .padding(.horizontal, 17).padding(.vertical, 13)
        .background(item.processing ? ocean.opacity(0.06) : Color.clear)
    }

    private var options: some View {
        VStack(alignment: .leading, spacing: 13) {
            if model.hasPendingEV4A {
                HStack(spacing: 14) {
                    Text("EV4A 参数").fontWeight(.medium)
                    if let params = model.ev4aParams {
                        Label(params.lastPathComponent, systemImage: "key.fill")
                            .lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 4)
                        Button("移除") { model.ev4aParams = nil }
                    } else {
                        Text("需课程方授权的 JSON 文件，不影响普通 EV4 转换")
                            .font(.callout).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.85)
                        Spacer(minLength: 4)
                    }
                    Button(model.ev4aParams == nil ? "选择参数文件…" : "更改参数…", action: model.pickEV4AParams)
                }
                .disabled(model.busy)
            }
            HStack(spacing: 14) {
                Text("输出格式").fontWeight(.medium)
                Picker("输出格式", selection: $model.mode) {
                    ForEach(OutputMode.allCases, id: \.self) { value in Text(value.rawValue).tag(value) }
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 224).disabled(model.busy)
                Spacer(minLength: 0)
                Text(model.mode == .mp4 ? "按需转码，适合 QuickTime 播放" : "不重新编码，保留原始画质")
                    .font(.callout).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.85)
            }
            HStack(spacing: 14) {
                Text("保存位置").fontWeight(.medium)
                if let folder = model.output {
                    Button(action: model.showFolder) {
                        Label((folder.path as NSString).abbreviatingWithTildeInPath, systemImage: "folder.fill")
                            .lineLimit(1).truncationMode(.middle)
                    }
                    .buttonStyle(.plain).help("在访达中打开 \(folder.path)")
                    Spacer(minLength: 6)
                    Button("恢复同目录") { model.output = nil }.disabled(model.busy)
                } else {
                    Label("与各原文件同目录", systemImage: "folder")
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 6)
                }
                Button("更改…", action: model.pickFolder).disabled(model.busy)
            }
            HStack(spacing: 14) {
                Text("原始文件").fontWeight(.medium)
                Toggle("保留原文件", isOn: $model.keepSources)
                    .toggleStyle(.checkbox).disabled(model.busy)
                Spacer(minLength: 0)
                if model.keepSources {
                    Text("取消勾选可在转换后移到废纸篓").font(.callout).foregroundStyle(.secondary)
                } else {
                    Label("成功项和已核实跳过项的原文件将移到废纸篓", systemImage: "trash")
                        .font(.callout).foregroundStyle(.orange).lineLimit(1).minimumScaleFactor(0.85)
                }
            }
        }.padding(.horizontal, 3)
    }

    private var footer: some View {
        HStack(spacing: 12) {
            if model.busy {
                if model.cancelling { Text("正在停止…").foregroundStyle(.secondary) }
                else if model.scanning { Text("正在扫描文件夹…").foregroundStyle(.secondary) }
                else if model.movingSources { Text("正在将原文件移到废纸篓…").foregroundStyle(.secondary) }
                else if let current = model.active {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(current.job.displayName).font(.callout).lineLimit(1).truncationMode(.middle)
                        ProgressView(value: current.fraction).progressViewStyle(.linear).tint(ocean)
                    }
                }
                Spacer(minLength: 0)
                Button("停止", action: model.stop).controlSize(.large).disabled(model.cancelling)
            } else {
                if !model.note.isEmpty {
                    Text(model.note).font(.callout).foregroundStyle(.secondary).lineLimit(2).help(model.note)
                } else {
                    Label("自动跳过完整 MP4，损坏的 MP4 会重新转换", systemImage: "checkmark.shield")
                        .font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                if model.output != nil || model.finished > 0 {
                    Button(action: model.showFolder) {
                        Label(model.output == nil ? "打开最近结果目录" : "打开输出目录", systemImage: "folder")
                    }.controlSize(.large)
                }
                if model.pending > 0 {
                    Button(action: model.start) {
                        Label(model.items.contains(where: { $0.failure != nil && $0.result == nil }) ? "重试未完成项" : "开始转换",
                              systemImage: "play.fill").frame(minWidth: 101)
                    }.buttonStyle(.borderedProminent).tint(ocean).controlSize(.large)
                    .keyboardShortcut(.return, modifiers: .command)
                }
            }
        }.frame(height: 34)
    }
}
