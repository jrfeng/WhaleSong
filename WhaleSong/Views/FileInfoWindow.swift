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

/// 文件信息内容
struct FileInfoView: View {
    let track: Track
    let onClose: () -> Void

    @Environment(\.modelContext) private var context
    @State private var repairMessage: String?
    @State private var titleMessage: String?
    @State private var metadataTitle: String?
    @State private var isLoadingMetadataTitle = true
    @State private var createdAt: Date?
    @State private var modifiedAt: Date?
    @State private var diskSize: Int64?
    @State private var fileExists = false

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
        .alert("修复歌曲元数据", isPresented: Binding(
            get: { repairMessage != nil },
            set: { if !$0 { repairMessage = nil } }
        )) {
            Button("好") { repairMessage = nil }
        } message: {
            Text(repairMessage ?? "")
        }
        .alert("歌曲标题", isPresented: Binding(
            get: { titleMessage != nil },
            set: { if !$0 { titleMessage = nil } }
        )) {
            Button("好") { titleMessage = nil }
        } message: {
            Text(titleMessage ?? "")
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
        VStack(spacing: 8) {
            titleCandidateRow(
                label: "元数据中的标题",
                value: isLoadingMetadataTitle
                    ? String(localized: "读取中…")
                    : (metadataTitle?.isEmpty == false ? metadataTitle! : "—"),
                enabled: !isLoadingMetadataTitle && metadataTitle?.isEmpty == false
            ) {
                useMetadataTitle()
            }
            titleCandidateRow(
                label: "文件名标题",
                value: fileNameTitle,
                enabled: !fileNameTitle.isEmpty
            ) {
                useFileNameTitle()
            }
        }
        .padding(.horizontal, 22)
        .padding(.bottom, 16)
    }

    private func titleCandidateRow(
        label: LocalizedStringKey,
        value: String,
        enabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 12) {
            Text(label)
                .foregroundStyle(.secondary)
                .frame(width: 108, alignment: .leading)
            Text(value)
                .textSelection(.enabled)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 8)
            Button("使用", action: action)
                .controlSize(.small)
                .disabled(!enabled)
        }
    }

    private func loadMetadataTitle() {
        let url = track.fileURL
        Task { @MainActor in
            let metadata = await AudioMetadataReader.read(url: url)
            metadataTitle = (metadata?.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            isLoadingMetadataTitle = false
        }
    }

    private func useMetadataTitle() {
        guard let metadataTitle, !metadataTitle.isEmpty else {
            titleMessage = String(localized: "没有从元数据中读到标题。")
            return
        }
        track.title = metadataTitle
        try? context.save()
    }

    private func useFileNameTitle() {
        track.title = fileNameTitle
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
        guard fileExists,
              let attributes = try? FileManager.default.attributesOfItem(atPath: url.path) else { return }
        createdAt = attributes[.creationDate] as? Date
        modifiedAt = attributes[.modificationDate] as? Date
        diskSize = attributes[.size] as? Int64
    }
}
