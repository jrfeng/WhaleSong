import Foundation

/// 检测 iCloud Drive 的「云端文件」，并在播放前触发下载
@MainActor
@Observable
final class CloudFileMonitor {
    static let shared = CloudFileMonitor()

    enum State: Equatable {
        case local        // 普通本地文件
        case downloaded   // iCloud 文件，已下载到本地，可以直接播放
        case cloud        // iCloud 文件，尚未下载
        case downloading  // 正在下载
    }

    private var cache: [String: State] = [:]
    private var folderCache: [String: Bool] = [:]
    private let keys: Set<URLResourceKey> = [
        .isUbiquitousItemKey,
        .ubiquitousItemIsDownloadingKey,
        .ubiquitousItemDownloadingStatusKey
    ]

    func state(for url: URL) -> State {
        let key = url.path
        if let cached = cache[key] { return cached }
        let state = computeState(url)
        store(state, for: url)
        return state
    }

    func refresh(_ url: URL) {
        store(computeState(url), for: url)
    }

    /// 只读缓存，不触发磁盘查询；视图读它来订阅状态变化
    func cachedState(for url: URL) -> State? {
        cache[url.path]
    }

    /// 文件夹本身是否位于 iCloud（目录也会是 ubiquitous item）
    func isCloudFolder(_ url: URL) -> Bool {
        let key = url.path
        if let cached = folderCache[key] { return cached }
        let isCloud = (try? url.resourceValues(forKeys: [.isUbiquitousItemKey]))?.isUbiquitousItem == true
        folderCache[key] = isCloud
        return isCloud
    }

    private func store(_ state: State, for url: URL) {
        guard cache[url.path] != state else { return }
        cache[url.path] = state
    }

    /// 播放前调用：如果是云端文件就触发下载并等待完成
    func ensureDownloaded(_ url: URL, timeout: TimeInterval = 120) async -> Bool {
        let initial = computeState(url)
        if initial == .local || initial == .downloaded {
            store(initial, for: url)
            return true
        }
        try? FileManager.default.startDownloadingUbiquitousItem(at: url)
        store(.downloading, for: url)

        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            try? await Task.sleep(nanoseconds: 300_000_000)
            let state = computeState(url)
            store(state, for: url)
            if state == .local || state == .downloaded { return true }
        }
        return false
    }

    private func computeState(_ url: URL) -> State {
        guard let values = try? url.resourceValues(forKeys: keys) else { return .local }
        return Self.classify(
            isUbiquitous: values.isUbiquitousItem == true,
            isDownloading: values.ubiquitousItemIsDownloading == true,
            status: values.ubiquitousItemDownloadingStatus
        )
    }

    /// 纯函数，便于测试：把资源值映射成展示状态
    static func classify(
        isUbiquitous: Bool,
        isDownloading: Bool,
        status: URLUbiquitousItemDownloadingStatus?
    ) -> State {
        guard isUbiquitous else { return .local }
        if isDownloading { return .downloading }
        switch status {
        case .current, .downloaded:
            return .downloaded
        default:
            return .cloud
        }
    }
}
