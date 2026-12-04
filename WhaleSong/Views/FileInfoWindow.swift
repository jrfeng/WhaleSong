import AppKit
import SwiftData
import SwiftUI

/// 当前要展示文件信息的曲目
@Observable
final class FileInfoSelection {
    var trackID: UUID?
}

/// 文件信息窗口：由 Window scene 承载，出现后进入应用模态，关闭前主窗口不可交互
struct FileInfoWindow: View {
    @Environment(FileInfoSelection.self) private var selection
    @Environment(\.modelContext) private var context

    @State private var track: Track?
    @State private var closeObserver: NSObjectProtocol?

    var body: some View {
        Group {
            if let track {
                FileInfoView(track: track, onClose: closeWindow)
                    .id(track.uid)
            } else {
                ContentUnavailableView {
                    Label("曲目不存在", systemImage: "music.note")
                } description: {
                    Text("这首歌可能已从资料库移除。")
                }
            }
        }
        .frame(width: 560, height: 640)
        .onAppear {
            loadTrack()
            presentAsModal()
        }
        .onChange(of: selection.trackID) { _, _ in
            loadTrack()
        }
        .onDisappear {
            if let closeObserver {
                NotificationCenter.default.removeObserver(closeObserver)
                self.closeObserver = nil
            }
            if NSApp.modalWindow != nil {
                NSApp.stopModal()
            }
        }
    }

    private func loadTrack() {
        guard let id = selection.trackID else {
            track = nil
            return
        }
        let descriptor = FetchDescriptor<Track>(predicate: #Predicate { $0.uid == id })
        track = try? context.fetch(descriptor).first
    }

    private func presentAsModal() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
            guard let window = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("fileInfo") == true }) else {
                return
            }
            window.level = .modalPanel
            window.styleMask.remove([.resizable, .miniaturizable])
            window.standardWindowButton(.zoomButton)?.isHidden = true
            window.standardWindowButton(.miniaturizeButton)?.isHidden = true
            window.makeKeyAndOrderFront(nil)
            closeObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.willCloseNotification,
                object: window,
                queue: .main
            ) { _ in
                if NSApp.modalWindow != nil {
                    NSApp.stopModal()
                }
            }
            NSApp.runModal(for: window)
        }
    }

    private func closeWindow() {
        if NSApp.modalWindow != nil {
            NSApp.stopModal()
        }
        NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("fileInfo") == true })?.close()
    }
}

private enum MetadataTitleResult {
    case title(String)
    case empty
    case failed
}

private final class MetadataTitleResultBox: @unchecked Sendable {
    private let lock = NSLock()
    private var result: MetadataTitleResult?

    func resolve(_ result: MetadataTitleResult) {
        lock.lock()
        self.result = result
        lock.unlock()
    }

    func current() -> MetadataTitleResult? {
        lock.lock()
        defer { lock.unlock() }
        return result
    }
}

/// 文件信息内容
struct FileInfoView: View {
    private enum MetadataTitleState: Equatable {
        case loading
        case loaded(String)
        case empty
        case failed
        case unavailable
    }

    let track: Track
    let onClose: () -> Void

    @Environment(\.modelContext) private var context
    @State private var repairMessage: String?
    @State private var metadataTitleState: MetadataTitleState = .loading
    @State private var metadataTitleTimer: Timer?
    @State private var metadataTitleTask: Task<Void, Never>?
    @State private var createdAt: Date?
    @State private var modifiedAt: Date?
    @State private var diskSize: Int64?
    @State private var fileExists = false
    @State private var fileReadable = false

    var body: some View {
        VStack(spacing: 0) {
            header
            titleActions
            Divider()
            ScrollView {
                VStack(spacing: 14) {
                    if !fileExists {
                        Label("文件不存在或已被移动", systemImage: "exclamationmark.triangle.fill")
                            .font(.callout)
                            .foregroundStyle(.orange)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                            .background(.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }

                    card("音频") {
                        detailRow("格式", track.fileFormat.isEmpty ? "—" : track.fileFormat.uppercased())
                        detailRow("时长", track.durationText)
                        detailRow("采样率", NumberFormatting.sampleRate(track.sampleRate))
                        detailRow("声道", track.channels > 0 ? "\(track.channels)" : "—")
                        detailRow("比特率", track.bitrate > 0 ? "\(track.bitrate) kbps" : "—")
                        detailRow("文件大小", NumberFormatting.bytes(Int(diskSize ?? Int64(track.fileSize))))
                    }

                    card("文件") {
                        pathRow
                        detailRow("创建时间", createdAt?.formatted(date: .abbreviated, time: .shortened) ?? "—")
                        detailRow("修改时间", modifiedAt?.formatted(date: .abbreviated, time: .shortened) ?? "—")
                        detailRow("添加到资料库", track.addedAt.formatted(date: .abbreviated, time: .shortened))
                    }
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 18)
            }
            Divider()
            footer
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear {
            loadFileAttributes()
            loadMetadataTitle()
        }
        .onExitCommand(perform: onClose)
        .onDisappear {
            metadataTitleTask?.cancel()
            metadataTitleTask = nil
            metadataTitleTimer?.invalidate()
            metadataTitleTimer = nil
        }
        .alert("修复歌曲元数据", isPresented: Binding(
            get: { repairMessage != nil },
            set: { if !$0 { repairMessage = nil } }
        )) {
            Button("好") { repairMessage = nil }
        } message: {
            Text(repairMessage ?? "")
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 16) {
            ArtworkImage(data: track.artworkData, size: 72, title: track.artworkPlaceholderSeed)
            VStack(alignment: .leading, spacing: 5) {
                Text(track.displayTitle)
                    .font(.title2.weight(.semibold))
                    .lineLimit(2)
                Text(track.displayArtist)
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if !track.displayAlbum.isEmpty {
                    Text(track.displayAlbum)
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            Button("修复歌曲元数据") {
                let count = LibraryActions.repairMetadata([track], context: context)
                repairMessage = count > 0
                    ? String(localized: "已修复 \(count) 首歌曲的元数据。")
                    : String(localized: "没有发现可修复的乱码。")
            }
            .controlSize(.small)
            .help("修复当前曲目的乱码元数据")
            .padding(.top, 2)
        }
        .padding(.horizontal, 22)
        .padding(.top, 20)
        .padding(.bottom, 16)
    }

    private var fileNameTitle: String {
        track.fileURL.deletingPathExtension().lastPathComponent
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var titleActions: some View {
        VStack(spacing: 10) {
            HStack(spacing: 12) {
                Text("元数据标题")
                    .foregroundStyle(.secondary)
                    .frame(width: 108, alignment: .leading)
                Text(metadataTitleText)
                    .textSelection(.enabled)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundStyle(metadataTitleIsPlaceholder ? .secondary : .primary)
                Spacer(minLength: 8)
                metadataTitleControl
                    .frame(width: 56)
            }
            HStack(spacing: 12) {
                Text("文件名")
                    .foregroundStyle(.secondary)
                    .frame(width: 108, alignment: .leading)
                Text(fileNameTitle)
                    .textSelection(.enabled)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .contextMenu {
                        Button("设为标题") { useFileNameTitle() }
                            .disabled(fileNameTitle.isEmpty)
                        Button("设为艺术家") { setFileNameAsArtist() }
                            .disabled(fileNameTitle.isEmpty)
                    }
                Spacer(minLength: 8)
                if fileReadable {
                    Button("使用") { useFileNameTitle() }
                        .controlSize(.small)
                        .frame(width: 56)
                        .disabled(fileNameTitle.isEmpty)
                }
            }
        }
        .padding(.horizontal, 22)
        .padding(.bottom, 16)
    }

    private var metadataTitleText: String {
        switch metadataTitleState {
        case .loading: String(localized: "读取中…")
        case .loaded(let title): title
        case .empty: String(localized: "无")
        case .failed: String(localized: "读取失败")
        case .unavailable: String(localized: "文件不存在或无法读取")
        }
    }

    private var metadataTitleIsPlaceholder: Bool {
        if case .loaded = metadataTitleState { return false }
        return true
    }

    @ViewBuilder
    private var metadataTitleControl: some View {
        switch metadataTitleState {
        case .loading:
            ProgressView()
                .controlSize(.small)
        case .loaded(let title):
            Button("使用") { useMetadataTitle(title) }
                .controlSize(.small)
        case .failed:
            Button {
                loadMetadataTitle()
            } label: {
                Image(systemName: "arrow.trianglehead.clockwise.rotate.90")
            }
            .buttonStyle(.borderless)
            .help("重新读取元数据标题")
            .accessibilityLabel("重新读取元数据标题")
        case .empty, .unavailable:
            EmptyView()
        }
    }

    private func loadMetadataTitle() {
        metadataTitleTask?.cancel()
        metadataTitleTask = nil
        metadataTitleTimer?.invalidate()
        metadataTitleTimer = nil

        let url = track.fileURL
        guard fileReadable else {
            metadataTitleState = .unavailable
            return
        }
        metadataTitleState = .loading
        let resultBox = MetadataTitleResultBox()
        metadataTitleTask = Task.detached(priority: .userInitiated) {
            guard !Task.isCancelled else { return }
            let result = await AudioMetadataReader.readTitleResult(url: url)
            guard !Task.isCancelled else { return }
            switch result {
            case .title(let raw):
                let repaired = MetadataTextRepair.repair(raw.trimmingCharacters(in: .whitespacesAndNewlines))
                resultBox.resolve(repaired.isEmpty ? .empty : .title(repaired))
            case .noTitle:
                resultBox.resolve(.empty)
            case .failed:
                resultBox.resolve(.failed)
            }
        }

        // NSApp.runModal 使用 NSModalPanelRunLoopMode，主队列/并发回调不会执行；
        // 用模态 run loop 里的 Timer 轮询后台结果。
        let timer = Timer(timeInterval: 0.05, repeats: true) { timer in
            pollMetadataTitle(resultBox, timer: timer)
        }
        RunLoop.main.add(timer, forMode: .modalPanel)
        metadataTitleTimer = timer
    }

    private func pollMetadataTitle(_ box: MetadataTitleResultBox, timer: Timer) {
        guard let result = box.current() else { return }
        timer.invalidate()
        if metadataTitleTimer === timer { metadataTitleTimer = nil }
        metadataTitleTask = nil
        switch result {
        case .title(let title):
            metadataTitleState = .loaded(title)
        case .empty:
            metadataTitleState = .empty
        case .failed:
            metadataTitleState = .failed
        }
    }

    private func useMetadataTitle(_ title: String) {
        track.title = title
        try? context.save()
    }

    private func useFileNameTitle() {
        track.title = fileNameTitle
        try? context.save()
    }

    private func setFileNameAsArtist() {
        track.artist = fileNameTitle
        try? context.save()
    }

    private var footer: some View {
        HStack {
            Button("在访达中显示") {
                NSWorkspace.shared.activateFileViewerSelecting([track.fileURL])
            }
            .disabled(!fileExists)
            Spacer()
            Button("关闭", action: onClose)
                .keyboardShortcut(.cancelAction)
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 16)
    }

    private func card<Content: View>(_ title: LocalizedStringKey, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 8) {
                content()
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(.separator, lineWidth: 0.5)
        }
    }

    private func detailRow(_ label: LocalizedStringKey, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label)
                .foregroundStyle(.secondary)
                .frame(width: 92, alignment: .leading)
            Text(value)
                .textSelection(.enabled)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 0)
        }
    }

    private var pathRow: some View {
        HStack(alignment: .top, spacing: 12) {
            Text("路径")
                .foregroundStyle(.secondary)
                .frame(width: 92, alignment: .leading)
            Text(track.filePath)
                .font(.body.monospaced())
                .textSelection(.enabled)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func loadFileAttributes() {
        let url = track.fileURL
        fileExists = FileManager.default.fileExists(atPath: url.path)
        fileReadable = fileExists && FileManager.default.isReadableFile(atPath: url.path)
        guard fileExists,
              let attributes = try? FileManager.default.attributesOfItem(atPath: url.path) else { return }
        createdAt = attributes[.creationDate] as? Date
        modifiedAt = attributes[.modificationDate] as? Date
        diskSize = attributes[.size] as? Int64
    }
}
