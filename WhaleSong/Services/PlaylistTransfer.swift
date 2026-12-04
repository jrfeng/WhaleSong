import Foundation
import SwiftData

/// 歌单导入 / 导出（JSON）。导出内容包含曲目标签与文件路径，
/// 导入时按「文件路径 → 文件名 → 标题/艺术家/专辑」的顺序在资料库里匹配曲目。
enum PlaylistTransfer {
    static let formatIdentifier = "WhaleSongPlaylist"
    static let currentVersion = 1

    struct Archive: Codable, Sendable {
        var format: String
        var version: Int
        var name: String
        var exportedAt: Date
        var tracks: [Entry]
    }

    struct Entry: Codable, Sendable {
        var title: String
        var artist: String
        var album: String
        var fileName: String
        var filePath: String
    }

    struct ImportResult {
        let playlist: Playlist
        let matched: Int
        let unmatched: Int
    }

    enum TransferError: LocalizedError {
        case invalidFormat

        var errorDescription: String? {
            switch self {
            case .invalidFormat: String(localized: "不是有效的 Whale Song 歌单 JSON 文件。")
            }
        }
    }

    struct FavoritesImportResult {
        let name: String
        let matched: Int
        let unmatched: Int
    }

    // MARK: - 导出

    static func exportData(playlist: Playlist, tracks: [Track]) throws -> Data {
        try exportData(name: playlist.name, tracks: tracks)
    }

    static func exportData(name: String, tracks: [Track]) throws -> Data {
        let archive = Archive(
            format: formatIdentifier,
            version: currentVersion,
            name: name,
            exportedAt: .now,
            tracks: tracks.map { track in
                Entry(
                    title: track.title,
                    artist: track.artist,
                    album: track.album,
                    fileName: track.fileName,
                    filePath: track.filePath
                )
            }
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(archive)
    }

    // MARK: - 导入

    @MainActor
    static func importPlaylist(data: Data, context: ModelContext) async throws -> ImportResult {
        let archive = try decodeArchive(data)
        if context.hasChanges { try? context.save() }
        let matcher = PlaylistTrackMatcher(modelContainer: context.container)
        let matchedIDs = try await matcher.match(archive)

        let playlist = try LibraryActions.createPlaylist(
            name: uniqueName(archive.name, context: context),
            trackIDs: matchedIDs,
            context: context
        )
        return ImportResult(
            playlist: playlist,
            matched: matchedIDs.count,
            unmatched: archive.tracks.count - matchedIDs.count
        )
    }

    @MainActor
    static func importFavorites(data: Data, context: ModelContext) async throws -> FavoritesImportResult {
        let archive = try decodeArchive(data)
        if context.hasChanges { try? context.save() }
        let matcher = PlaylistTrackMatcher(modelContainer: context.container)
        let matchedIDs = try await matcher.match(archive)
        let idSet = Set(matchedIDs)
        let matchedTracks = (try? context.fetch(FetchDescriptor<Track>(
            predicate: #Predicate<Track> { idSet.contains($0.uid) }
        ))) ?? []
        for track in matchedTracks { track.isFavorite = true }
        try? context.save()
        return FavoritesImportResult(
            name: archive.name,
            matched: matchedIDs.count,
            unmatched: archive.tracks.count - matchedIDs.count
        )
    }

    private static func decodeArchive(_ data: Data) throws -> Archive {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let archive = try decoder.decode(Archive.self, from: data)
        guard archive.format == formatIdentifier else {
            throw TransferError.invalidFormat
        }
        return archive
    }

    nonisolated fileprivate static func canonicalPath(_ path: String) -> String {
        URL(fileURLWithPath: path).standardizedFileURL.path
    }

    nonisolated fileprivate static func metadataKey(title: String, artist: String, album: String) -> String {
        [title, artist, album].joined(separator: "\u{1F}")
    }

    private static func uniqueName(_ base: String, context: ModelContext) -> String {
        let trimmed = base.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = trimmed.isEmpty ? String(localized: "导入的歌单") : trimmed
        let existing = Set(((try? context.fetch(FetchDescriptor<Playlist>())) ?? []).map(\.name))
        guard existing.contains(name) else { return name }
        var index = 2
        while existing.contains("\(name) \(index)") { index += 1 }
        return "\(name) \(index)"
    }
}


@ModelActor
private actor PlaylistTrackMatcher {
    func match(_ archive: PlaylistTransfer.Archive) throws -> [UUID] {
        var descriptor = FetchDescriptor<Track>()
        descriptor.propertiesToFetch = [\.uid, \.filePath, \.title, \.artist, \.album]
        let allTracks = try modelContext.fetch(descriptor)
        var byPath: [String: Track] = [:]
        var byName: [String: [Track]] = [:]
        var byMetadata: [String: [Track]] = [:]
        for track in allTracks {
            byPath[PlaylistTransfer.canonicalPath(track.filePath)] = track
            byName[track.fileName, default: []].append(track)
            byMetadata[PlaylistTransfer.metadataKey(title: track.title, artist: track.artist, album: track.album), default: []].append(track)
        }

        var matchedIDs: [UUID] = []
        var seen: Set<UUID> = []
        for entry in archive.tracks {
            let match = byPath[PlaylistTransfer.canonicalPath(entry.filePath)]
                ?? byName[entry.fileName]?.first
                ?? byMetadata[PlaylistTransfer.metadataKey(title: entry.title, artist: entry.artist, album: entry.album)]?.first
            if let match, seen.insert(match.uid).inserted {
                matchedIDs.append(match.uid)
            }
        }
        return matchedIDs
    }
}
