import SwiftUI

/// 把 SF Symbol 预先画成位图模板。
/// Mission Control 缩放窗口时，符号图标所在的矢量/特殊图层会被跳过，表现为图标消失、文字还在；
/// 栅格化成普通图片后就能跟着窗口一起缩放。
enum SymbolImage {
    private static var cache: [String: NSImage] = [:]

    static func raster(_ name: String, pointSize: CGFloat = 13, weight: NSFont.Weight = .regular) -> NSImage {
        let key = "\(name)-\(pointSize)-\(weight.rawValue)"
        if let cached = cache[key] { return cached }
        let configuration = NSImage.SymbolConfiguration(pointSize: pointSize, weight: weight)
        guard let symbol = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(configuration) else {
            return NSImage()
        }
        let image = NSImage(size: symbol.size, flipped: false) { rect in
            symbol.draw(in: rect)
            return true
        }
        image.isTemplate = true
        cache[key] = image
        return image
    }

    /// inline image 默认底部对齐基线；按图标实际高度算偏移，让视觉中心落在文字中心
    static func baselineOffset(for name: String, pointSize: CGFloat = 13) -> CGFloat {
        let height = raster(name, pointSize: pointSize).size.height
        return -(height / 2 - pointSize * 0.36)
    }
}

/// 播放界面打开时为 true，底下的浏览器视图据此清空 navigationTitle，
/// 否则窗口标题（如「专辑」「艺术家」）会残留在播放界面顶部
private struct PlaybackOverlayVisibleKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var playbackOverlayVisible: Bool {
        get { self[PlaybackOverlayVisibleKey.self] }
        set { self[PlaybackOverlayVisibleKey.self] = newValue }
    }
}

/// 从 Data? 解码封面；没有封面时使用系统占位色 + SF Symbol
struct ArtworkImage: View {
    var data: Data?
    var size: CGFloat
    var symbol: String = "music.note"
    /// 无封面时用它的首字母做占位图，并据此生成稳定的随机背景色
    var title: String = ""

    @AppStorage(ArtworkPlaceholderStyle.defaultsKey) private var placeholderStyleRaw =
        ArtworkPlaceholderStyle.defaultStyle.rawValue

    var body: some View {
        ArtworkImageContent(
            data: data,
            size: size,
            symbol: symbol,
            title: title,
            placeholderStyle: placeholderStyle
        )
        .equatable()
    }

    private var placeholderStyle: ArtworkPlaceholderStyle {
        ArtworkPlaceholderStyle(rawValue: placeholderStyleRaw) ?? ArtworkPlaceholderStyle.defaultStyle
    }
}

/// 封面内容单独成 Equatable 视图：父视图因为显示/隐藏按钮而重绘时，
/// 只要输入没变就跳过重建 Image，避免封面在过渡动画里闪一下。
private struct ArtworkImageContent: View, Equatable {
    let data: Data?
    let size: CGFloat
    let symbol: String
    let title: String
    let placeholderStyle: ArtworkPlaceholderStyle

    /// 缓存解码后的图片，避免每次重绘都重新 NSImage(data:)
    @State private var cachedImage: NSImage?
    @State private var cachedData: Data?

    static func == (lhs: ArtworkImageContent, rhs: ArtworkImageContent) -> Bool {
        lhs.data == rhs.data
            && lhs.size == rhs.size
            && lhs.symbol == rhs.symbol
            && lhs.title == rhs.title
            && lhs.placeholderStyle == rhs.placeholderStyle
    }

    var body: some View {
        Group {
            if let image = resolvedImage {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.medium)
                    .aspectRatio(contentMode: .fill)
            } else if placeholderStyle == .initial {
                initialPlaceholder
            } else {
                symbolPlaceholder
            }
        }
        .frame(width: size, height: size)
        .clipShape(.rect(cornerRadius: size * 0.12))
        .onAppear(perform: cacheImageIfNeeded)
        .onChange(of: data) { _, _ in cacheImageIfNeeded() }
    }

    private var resolvedImage: NSImage? {
        if cachedData == data { return cachedImage }
        return data.flatMap(NSImage.init(data:))
    }

    private func cacheImageIfNeeded() {
        guard cachedData != data else { return }
        cachedData = data
        cachedImage = data.flatMap(NSImage.init(data:))
    }

    private var symbolPlaceholder: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.42))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.quaternary)
    }

    private var initialPlaceholder: some View {
        ZStack {
            LinearGradient(
                colors: placeholderColors,
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            if let initial = placeholderInitial {
                Text(initial)
                    .font(.system(size: size * 0.42, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.95))
            } else {
                Image(systemName: symbol)
                    .font(.system(size: size * 0.42))
                    .foregroundStyle(.white.opacity(0.85))
            }
        }
    }

    private var placeholderInitial: String? {
        ArtworkPlaceholder.initial(for: title)
    }

    private var placeholderColors: [Color] {
        ArtworkPlaceholder.colors(for: title)
    }
}

/// 空状态：使用原生 ContentUnavailableView
struct EmptyStateView: View {
    var title: LocalizedStringKey
    var message: LocalizedStringKey
    var symbol: String = "music.note.list"
    var actionLabel: LocalizedStringKey? = "导入音乐文件夹…"
    var onAction: (() -> Void)?

    var body: some View {
        if let actionLabel, let onAction {
            ContentUnavailableView {
                Label(title, systemImage: symbol)
            } description: {
                Text(message)
            } actions: {
                Button(actionLabel, action: onAction)
                    .buttonStyle(.borderedProminent)
            }
        } else {
            ContentUnavailableView {
                Label(title, systemImage: symbol)
            } description: {
                Text(message)
            }
        }
    }
}

/// 导入进度：悬浮在播放条上方的小面板
struct ImportProgressOverlay: View {
    @Environment(LibraryImporter.self) private var importer

    var body: some View {
        if importer.isImporting {
            VStack(spacing: 4) {
                HStack(spacing: 10) {
                    ProgressView(value: importer.progress.percent)
                        .progressViewStyle(.linear)
                    Text("\(importer.progress.scanned)/\(importer.progress.total)")
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                    Text("新增 \(importer.progress.added)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button("取消") { importer.cancelImport() }
                        .font(.caption)
                        .buttonStyle(.borderless)
                }
                if !importer.progress.currentFile.isEmpty {
                    Text(importer.progress.currentFile)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .modifier(GlassPanelSurface(cornerRadius: 14))
        }
    }
}

/// 小面板外观：macOS 26 起用液态玻璃，旧系统用系统材质
struct GlassPanelSurface: ViewModifier {
    var cornerRadius: CGFloat
    var interactive = false

    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: 0) {
                content
                    .glassEffect(
                        interactive ? .regular.interactive() : .regular,
                        in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    )
            }
        } else {
            content
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(.separator, lineWidth: 0.5)
                }
        }
    }
}

/// 播放列表搜索框：内容区样式，避免走 toolbar search。
struct QueueSearchField: View {
    @Binding var text: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("搜索标题 / 艺术家 / 专辑", text: $text)
                .textFieldStyle(.plain)
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .help("清除搜索")
                .accessibilityLabel("清除搜索")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            Color(nsColor: .controlBackgroundColor),
            in: RoundedRectangle(cornerRadius: 7, style: .continuous)
        )
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }
}

/// 进度条只在松手时 seek；拖动过程中只更新本地位置，避免连续 seek。
struct SeekSlider: View {
    let currentTime: Double
    let duration: Double
    var onEditingChanged: ((Bool) -> Void)?
    let onSeek: (Double) -> Void

    @Binding var scrubTime: Double?
    @State private var isScrubbing = false

    init(
        currentTime: Double,
        duration: Double,
        scrubTime: Binding<Double?>,
        onEditingChanged: ((Bool) -> Void)? = nil,
        onSeek: @escaping (Double) -> Void
    ) {
        self.currentTime = currentTime
        self.duration = duration
        self._scrubTime = scrubTime
        self.onEditingChanged = onEditingChanged
        self.onSeek = onSeek
    }

    var body: some View {
        Slider(
            value: Binding(
                get: { scrubTime ?? currentTime },
                set: { newValue in
                    guard isScrubbing else { return }
                    scrubTime = newValue
                }
            ),
            in: 0...max(duration, 1),
            onEditingChanged: { editing in
                if editing {
                    isScrubbing = true
                    scrubTime = currentTime
                } else {
                    isScrubbing = false
                    if let target = scrubTime {
                        if abs(target - currentTime) < 0.05 {
                            scrubTime = nil
                        } else {
                            onSeek(target)
                        }
                    }
                }
                onEditingChanged?(editing)
            }
        )
        .onChange(of: currentTime) { _, newValue in
            guard !isScrubbing, let target = scrubTime else { return }
            if abs(newValue - target) < 0.25 {
                scrubTime = nil
            }
        }
    }
}

#Preview("封面占位") {
    HStack(spacing: 16) {
        ArtworkImage(data: nil, size: 96, title: "Whale Song")
        ArtworkImage(data: nil, size: 48, symbol: "music.mic", title: "Aurora")
    }
    .padding()
}

#Preview("空状态") {
    EmptyStateView(
        title: "资料库是空的",
        message: "把音乐文件夹拖到窗口，或点下方的「导入音乐文件夹…」开始建立资料库。",
        symbol: "music.note.list",
        actionLabel: "导入音乐文件夹…",
        onAction: {}
    )
    .frame(width: 640, height: 420)
}
