import AVFoundation
import Foundation
import UniformTypeIdentifiers

/// 系统支持的音频扩展名。
///
/// 以 AVFoundation 当前能力为准，并把结果按系统版本 + App 构建号缓存；
/// 系统升级或 App 更新后自动重新获取。缓存失败时退回最小兜底名单。
enum AudioFormatSupport {
    /// 最小兜底：不包含 Ogg 等依赖新系统能力的格式。
    static let fallbackExtensions: Set<String> = [
        "mp3", "mp2", "m4a", "m4b", "aac", "wav", "wave", "aif", "aiff", "aifc",
        "caf", "alac", "flac", "au", "snd", "mp4", "m4p", "act", "amr", "3gp", "sdd"
    ]

    private static let cacheKey = "audioFormatSupport.cache.v1"
    private static let cacheSchemaVersion = 1
    private static let lock = NSLock()
    private static var cachedExtensions: Set<String>?

    private struct Cache: Codable {
        var schemaVersion: Int
        var osVersion: String
        var appBuild: String
        var systemExtensions: [String]
    }

    static var supportedExtensions: Set<String> {
        lock.lock()
        defer { lock.unlock() }

        if let cachedExtensions { return cachedExtensions }

        if let system = loadValidCache() {
            cachedExtensions = system.union(fallbackExtensions)
            return cachedExtensions!
        }

        let system = fetchSystemExtensions()
        guard !system.isEmpty else {
            // 只做本次进程内的兜底，不写缓存；下次启动仍会重试系统能力。
            cachedExtensions = fallbackExtensions
            return cachedExtensions!
        }
        saveCache(system)
        cachedExtensions = system.union(fallbackExtensions)
        return cachedExtensions!
    }

    /// 用户手动刷新：强制重新询问系统，并覆盖当前版本的缓存。
    @discardableResult
    static func refresh() -> Set<String> {
        lock.lock()
        defer { lock.unlock() }

        let system = fetchSystemExtensions()
        guard !system.isEmpty else {
            cachedExtensions = cachedExtensions ?? fallbackExtensions
            return cachedExtensions!
        }
        saveCache(system)
        cachedExtensions = system.union(fallbackExtensions)
        return cachedExtensions!
    }

    private static func fetchSystemExtensions() -> Set<String> {
        let types: [UTType]
        if #available(macOS 26.0, iOS 26.0, *) {
            types = AVURLAsset.audiovisualContentTypes
        } else {
            types = AVURLAsset.audiovisualTypes().compactMap { UTType($0.rawValue) }
        }

        var extensions = Set<String>()
        for type in types where type.conforms(to: .audio) {
            for ext in type.tags[.filenameExtension] ?? [] {
                extensions.insert(ext.lowercased())
            }
        }
        return extensions
    }

    private static var currentOSVersion: String {
        ProcessInfo.processInfo.operatingSystemVersionString
    }

    private static var currentAppBuild: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String) ?? "0"
    }

    private static func loadValidCache() -> Set<String>? {
        guard let data = UserDefaults.standard.data(forKey: cacheKey),
              let cache = try? JSONDecoder().decode(Cache.self, from: data),
              cache.schemaVersion == cacheSchemaVersion,
              cache.osVersion == currentOSVersion,
              cache.appBuild == currentAppBuild,
              !cache.systemExtensions.isEmpty else {
            return nil
        }
        return Set(cache.systemExtensions)
    }

    private static func saveCache(_ systemExtensions: Set<String>) {
        let cache = Cache(
            schemaVersion: cacheSchemaVersion,
            osVersion: currentOSVersion,
            appBuild: currentAppBuild,
            systemExtensions: systemExtensions.sorted()
        )
        guard let data = try? JSONEncoder().encode(cache) else { return }
        UserDefaults.standard.set(data, forKey: cacheKey)
    }
}
