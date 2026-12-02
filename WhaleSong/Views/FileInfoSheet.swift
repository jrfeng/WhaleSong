import AppKit
import SwiftUI

/// 曲目文件信息弹窗：展示元数据、文件属性与文件系统时间
struct FileInfoSheet: View {
    let track: Track

    @Environment(\.dismiss) private var dismiss
    @State private var createdAt: Date?
    @State private var modifiedAt: Date?
    @State private var diskSize: Int64?
    @State private var fileExists = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("文件信息")
                    .font(.headline)
                Spacer()
                Button("关闭") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if !fileExists {
                        Label("文件不存在或已被移动", systemImage: "exclamationmark.triangle")
                            .font(.callout)
                            .foregroundStyle(.orange)
                    }

                    section("曲目") {
                        row("标题", track.displayTitle)
                        row("艺术家", track.displayArtist)
                        row("专辑", track.displayAlbum)
                        row("时长", track.durationText)
                    }

                    section("文件") {
                        row("格式", track.fileFormat.isEmpty ? "—" : track.fileFormat.uppercased())
                        row("文件大小", NumberFormatting.bytes(Int(diskSize ?? Int64(track.fileSize))))
                        row("采样率", NumberFormatting.sampleRate(track.sampleRate))
                        row("声道", track.channels > 0 ? "\(track.channels)" : "—")
                        row("比特率", track.bitrate > 0 ? "\(track.bitrate) kbps" : "—")
                        row("路径", track.filePath, selectable: true)
                    }

                    section("时间") {
                        row("添加到资料库", track.addedAt.formatted(date: .abbreviated, time: .shortened))
                        row("创建时间", createdAt?.formatted(date: .abbreviated, time: .shortened) ?? "—")
                        row("修改时间", modifiedAt?.formatted(date: .abbreviated, time: .shortened) ?? "—")
                    }
                }
                .padding(18)
            }

            Divider()

            HStack {
                Spacer()
                Button("在访达中显示") {
                    NSWorkspace.shared.activateFileViewerSelecting([track.fileURL])
                }
                .disabled(!fileExists)
            }
            .padding(12)
        }
        .frame(width: 480, height: 460)
        .onAppear(perform: loadFileAttributes)
    }

    private func section<Content: View>(_ title: LocalizedStringKey, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 6) {
                content()
            }
        }
    }

    private func row(_ label: LocalizedStringKey, _ value: String, selectable: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label)
                .foregroundStyle(.secondary)
                .frame(width: 96, alignment: .leading)
            Text(value)
                .textSelection(.enabled)
                .lineLimit(selectable ? 3 : 1)
                .truncationMode(selectable ? .middle : .tail)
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
