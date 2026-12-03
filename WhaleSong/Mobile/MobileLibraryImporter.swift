import Foundation
import Observation
import SwiftData

@MainActor
@Observable
final class MobileLibraryImporter {
    private let context: ModelContext
    private(set) var isImporting = false
    var lastError: String?

    init(context: ModelContext) {
        self.context = context
    }

    static var importsDirectory: URL {
        let base = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = base.appendingPathComponent("Imports", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @discardableResult
    func importFiles(_ urls: [URL]) async -> [Track] {
        guard !urls.isEmpty else { return [] }
        isImporting = true
        defer { isImporting = false }

        let directory = Self.importsDirectory
        let folder = ensureFolder(at: directory)
        var imported: [Track] = []

        for source in urls {
            let scoped = source.startAccessingSecurityScopedResource()
            defer { if scoped { source.stopAccessingSecurityScopedResource() } }

            do {
                let destination = try uniqueDestination(for: source, in: directory)
                try FileManager.default.copyItem(at: source, to: destination)
                let metadata = await MobileMetadataReader.read(url: destination)
                let fallbackTitle = destination.deletingPathExtension().lastPathComponent
                    .trimmingCharacters(in: .whitespacesAndNewlines)

                let track = Track(
                    title: metadata.title.isEmpty ? fallbackTitle : metadata.title,
                    artist: metadata.artist,
                    album: metadata.album,
                    genre: metadata.genre,
                    composer: metadata.composer,
                    year: metadata.year,
                    duration: metadata.duration,
                    fileSize: metadata.fileSize,
                    fileFormat: metadata.fileFormat,
                    sampleRate: metadata.sampleRate,
                    channels: metadata.channels,
                    bitrate: metadata.bitrate,
                    filePath: destination.path,
                    artworkData: metadata.artworkData
                )
                track.folder = folder
                context.insert(track)
                imported.append(track)
            } catch {
                lastError = error.localizedDescription
            }
        }

        if !imported.isEmpty { try? context.save() }
        return imported
    }

    private func ensureFolder(at directory: URL) -> LibraryFolder {
        let folders = (try? context.fetch(FetchDescriptor<LibraryFolder>())) ?? []
        if let existing = folders.first(where: { $0.path == directory.path }) {
            return existing
        }
        let folder = LibraryFolder(path: directory.path, name: "导入", includesSubfolders: false)
        context.insert(folder)
        return folder
    }

    private func uniqueDestination(for source: URL, in directory: URL) throws -> URL {
        let base = source.deletingPathExtension().lastPathComponent
        let ext = source.pathExtension
        var candidate = directory.appendingPathComponent(source.lastPathComponent)
        var index = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            let name = ext.isEmpty ? "\(base) \(index)" : "\(base) \(index).\(ext)"
            candidate = directory.appendingPathComponent(name)
            index += 1
        }
        return candidate
    }
}
