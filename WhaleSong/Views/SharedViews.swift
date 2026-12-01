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
        Group {
            if let data, let image = NSImage(data: data) {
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
    }

    private var placeholderStyle: ArtworkPlaceholderStyle {
        ArtworkPlaceholderStyle(rawValue: placeholderStyleRaw) ?? ArtworkPlaceholderStyle.defaultStyle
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
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = trimmed.first else { return nil }
        return String(first).uppercased()
    }

    /// 由标题/专辑名散列出的稳定色相，避免每次渲染都换颜色
    private var placeholderColors: [Color] {
        var hash: UInt64 = 5381
        for scalar in title.unicodeScalars {
            hash = (hash &* 33) &+ UInt64(scalar.value)
        }
        let hue = Double(hash % 360) / 360
        return [
            Color(hue: hue, saturation: 0.52, brightness: 0.84),
            Color(hue: (hue + 0.08).truncatingRemainder(dividingBy: 1), saturation: 0.64, brightness: 0.58)
        ]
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
