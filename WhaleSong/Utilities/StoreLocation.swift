import Foundation
import SwiftData

/// 资料库文件的存放位置：~/Library/Application Support/WhaleSong
enum StoreLocation {
    static var directory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = base.appendingPathComponent("WhaleSong", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        migrateLegacyStoreIfNeeded(in: base, to: dir)
        return dir
    }

    static var storeURL: URL {
        directory.appendingPathComponent("WhaleSong.store")
    }

    static func configuration(schema: Schema) -> ModelConfiguration {
        ModelConfiguration("WhaleSong", schema: schema, url: storeURL, allowsSave: true)
    }

    /// 旧版本（NutMusic / MusicPlayer）的资料库搬到新目录，避免改名后资料库变空
    private static func migrateLegacyStoreIfNeeded(in base: URL, to newDirectory: URL) {
        let fileManager = FileManager.default
        let newStore = newDirectory.appendingPathComponent("WhaleSong.store")
        guard !fileManager.fileExists(atPath: newStore.path) else { return }

        let candidates: [(directory: String, store: String)] = [
            ("NutMusic", "NutMusic.store"),
            ("MusicPlayer", "MusicPlayer.store")
        ]
        for candidate in candidates {
            let legacyStore = base
                .appendingPathComponent(candidate.directory, isDirectory: true)
                .appendingPathComponent(candidate.store)
            guard fileManager.fileExists(atPath: legacyStore.path) else { continue }

            for suffix in ["", "-wal", "-shm"] {
                let source = legacyStore.path + suffix
                let destination = newStore.path + suffix
                guard fileManager.fileExists(atPath: source) else { continue }
                try? fileManager.moveItem(atPath: source, toPath: destination)
            }
            return
        }
    }
}
