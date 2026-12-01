import Foundation
import SwiftData

/// 资料库文件的存放位置：~/Library/Application Support/WhaleSong
enum StoreLocation {
    static var directory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = base.appendingPathComponent("WhaleSong", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static var storeURL: URL {
        directory.appendingPathComponent("WhaleSong.store")
    }

    static func configuration(schema: Schema) -> ModelConfiguration {
        ModelConfiguration("WhaleSong", schema: schema, url: storeURL, allowsSave: true)
    }
}
