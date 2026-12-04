import AppKit
import Foundation
import Observation
import SwiftData

/// 导入进度（供 UI 显示）
struct ImportProgress: Sendable {
    var total: Int = 0
    var scanned: Int = 0
    var added: Int = 0
    var updated: Int = 0
    var currentFile: String = ""

    var percent: Double { total > 0 ? Double(scanned) / Double(total) : 0 }
    var isDone: Bool { total > 0 && scanned >= total }
}

/// 把文件夹中的音频文件写入 SwiftData 资料库
@MainActor
@Observable
final class LibraryImporter {
    var isImporting = false
    var progress = ImportProgress()
    var includeHiddenFiles: Bool
    /// 卷挂载状态变化时 +1，供视图刷新网络卷提示
    private(set) var volumeRevision = 0

    private var cancelRequested = false
    private var hasRunStartupMaintenance = false
    private var volumeObserverTokens: [NSObjectProtocol] = []

    /// 导入过程中定期落盘的批次；太小会频繁 fsync，太大则崩溃时丢失更多进度。
    private static let importSaveBatchSize = 100

    private let context: ModelContext
    private let statusScanner: LibraryStatusScanner
    private let importIndexScanner: LibraryImportIndexScanner
    private let importWriter: LibraryImportWriter

    /// 单次导入期间的临时状态
    private var importIndex: [String: PersistentIdentifier] = [:]
    private var importAdded = 0
    private var importUpdated = 0

    init(context: ModelContext, includeHiddenFiles: Bool = false) {
        self.context = context
        self.statusScanner = LibraryStatusScanner(modelContainer: context.container)
        self.importIndexScanner = LibraryImportIndexScanner(modelContainer: context.container)
        self.importWriter = LibraryImportWriter(modelContainer: context.container)
        self.includeHiddenFiles = includeHiddenFiles
        installVolumeObservers()
        resolveVolumes()
    }

    /// 每个进程只执行一次的全库维护；窗口重建时不要重复扫描。
    func runStartupMaintenance() async {
        guard !hasRunStartupMaintenance else { return }
        hasRunStartupMaintenance = true
        await refreshMissingStatus()
        await backfillArtworkFromFileIcons()
    }

    /// 取消当前导入/扫描
    func cancelImport() {
        guard isImporting else { return }
        cancelRequested = true
    }

    /// 重新识别卷挂载状态、必要时重映射路径，并刷新丢失状态
    func resolveVolumes() {
        let volumes = VolumeLocator.mountedVolumes()
        let folders = (try? context.fetch(FetchDescriptor<LibraryFolder>())) ?? []
        for folder in folders {
            if folder.volumeIdentifier == nil {
                if folder.exists {
                    applyVolumeInfo(to: folder, url: folder.url)
                } else {
                    markUnmountedVolumeIfNeeded(folder)
                }
            }
            guard let identifier = folder.volumeIdentifier else { continue }
            if let volume = volumes.first(where: { $0.identifier == identifier }) {
                folder.isVolumeMounted = true
                if let oldRoot = folder.volumeRootPath,
                   oldRoot != volume.url.path,
                   let newPath = VolumeLocator.remap(path: folder.path, from: oldRoot, to: volume.url.path) {
                    let oldPath = folder.path
                    folder.path = newPath
                    for track in folder.tracks where track.filePath.hasPrefix(oldPath + "/") {
                        track.filePath = newPath + String(track.filePath.dropFirst(oldPath.count))
                    }
                    folder.volumeRootPath = volume.url.path
                } else if folder.volumeRootPath == nil {
                    folder.volumeRootPath = volume.url.path
                }
            } else if folder.isNetworkVolume {
                folder.isVolumeMounted = false
            }
        }
        if context.hasChanges { try? context.save() }
        volumeRevision += 1
    }

    private func installVolumeObservers() {
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification] {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    self?.resolveVolumes()
                    await self?.refreshMissingStatus()
                }
            }
            volumeObserverTokens.append(token)
        }
    }

    /// 旧版本创建的文件夹没有卷标识；路径在 /Volumes 下但当前不存在时，
    /// 先按“所在卷未挂载”处理，避免升级后把曲目全部标成丢失。
    private func markUnmountedVolumeIfNeeded(_ folder: LibraryFolder) {
        guard !folder.exists else { return }
        let components = URL(fileURLWithPath: folder.path).pathComponents
        guard components.count >= 3, components[1] == "Volumes" else { return }
        folder.volumeRootPath = "/" + components[1] + "/" + components[2]
        folder.isNetworkVolume = true
        folder.isVolumeMounted = false
    }

    private func applyVolumeInfo(to folder: LibraryFolder, url: URL) {
        let info = VolumeLocator.info(for: url)
        folder.volumeIdentifier = info.identifier
        folder.volumeRootPath = info.root?.path
        folder.isNetworkVolume = !info.isLocal
        folder.isVolumeMounted = true
    }

    /// 导入一批文件夹；返回新增曲目数
    /// - Parameter includeSubfolders: 传 nil 时，如果发现含音乐的子文件夹会弹窗询问
    @discardableResult
    func importFolders(_ urls: [URL], includeSubfolders: Bool? = nil) async -> Int {
        guard !urls.isEmpty, !isImporting else { return 0 }

        let decision: SubfolderDecision
        if let includeSubfolders {
            decision = SubfolderDecision(includeSubfolders: includeSubfolders, splitSubfolders: false)
        } else {
            guard let answer = promptForSubfolders(in: urls) else { return 0 }
            decision = answer
        }
        return await performImport(urls, decision: decision)
    }

    /// 直接导入（跳过弹窗，供测试与已确定选择时使用）
    @discardableResult
    func performImport(_ urls: [URL], includeSubfolders: Bool, splitSubfolders: Bool) async -> Int {
        await performImport(
            urls,
            decision: SubfolderDecision(includeSubfolders: includeSubfolders, splitSubfolders: splitSubfolders)
        )
    }

    private struct SubfolderDecision {
        var includeSubfolders: Bool
        /// true 时每个含音乐的直属子文件夹各自建立资料库文件夹
        var splitSubfolders: Bool
    }

    private func performImport(_ urls: [URL], decision: SubfolderDecision) async -> Int {
        isImporting = true
        progress = ImportProgress()
        cancelRequested = false
        defer {
            isImporting = false
            progress.currentFile = ""
            cancelRequested = false
        }

        importAdded = 0
        importUpdated = 0
        importIndex = [:]

        // 后台建立「路径 -> 持久化 ID」索引，只取路径和 ID，避免主线程加载全库。
        if context.hasChanges { try? context.save() }
        do {
            importIndex = try await importIndexScanner.scan()
        } catch {
            var descriptor = FetchDescriptor<Track>()
            descriptor.propertiesToFetch = [\.uid, \.filePath]
            for track in (try? context.fetch(descriptor)) ?? [] {
                importIndex[canonicalPath(track.filePath)] = track.persistentModelID
            }
        }

        for url in urls {
            if cancelRequested { break }
            let path = canonicalPath(url.path)
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue else { continue }
            let directoryURL = URL(fileURLWithPath: path, isDirectory: true)

            if decision.includeSubfolders && decision.splitSubfolders {
                // 当前文件夹自己的歌（不含子文件夹）
                await importDirectory(
                    directoryURL,
                    name: url.lastPathComponent,
                    includeSubfolders: false,
                    skipIfEmpty: true
                )
                // 每个含音乐的子文件夹单独建条目，各自递归导入
                let subfolders = await scanSubfolders(in: directoryURL)
                for subfolder in subfolders {
                    if cancelRequested { break }
                    await importDirectory(
                        subfolder,
                        name: subfolder.lastPathComponent,
                        includeSubfolders: true,
                        skipIfEmpty: true
                    )
                }
            } else {
                await importDirectory(
                    directoryURL,
                    name: url.lastPathComponent,
                    includeSubfolders: decision.includeSubfolders,
                    skipIfEmpty: false
                )
            }
        }

        try? context.save()
        return importAdded
    }

    private func importDirectory(
        _ directoryURL: URL,
        name: String,
        includeSubfolders: Bool,
        skipIfEmpty: Bool
    ) async {
        let path = canonicalPath(directoryURL.path)
        let files = await scanAudioFiles(in: directoryURL, includeSubfolders: includeSubfolders)
        if skipIfEmpty && files.isEmpty { return }

        let folder = findOrCreateFolder(path: path, name: name)
        folder.includesSubfolders = includeSubfolders
        progress.total += files.count
        var pending: [PendingImportTrack] = []
        var pendingUpdates: [PendingImportUpdate] = []

        for fileURL in files {
            if cancelRequested { break }
            let key = canonicalPath(fileURL.path)
            progress.scanned += 1
            progress.currentFile = fileURL.lastPathComponent

            if let existingID = importIndex[key] {
                // 已入库：元数据刷新也批量交给后台 actor。
                if let meta = await AudioMetadataReader.read(url: fileURL) {
                    pendingUpdates.append(PendingImportUpdate(
                        key: key,
                        persistentID: existingID,
                        filePath: fileURL.path,
                        metadata: meta
                    ))
                    importUpdated += 1
                    if pendingUpdates.count >= Self.importSaveBatchSize {
                        await flushPendingUpdates(&pendingUpdates, folder: folder)
                    }
                }
                progress.updated += 1
            } else {
                guard let meta = await AudioMetadataReader.read(url: fileURL) else { continue }
                pending.append(PendingImportTrack(key: key, filePath: fileURL.path, metadata: meta))
                importAdded += 1
                progress.added += 1
                if pending.count >= Self.importSaveBatchSize {
                    await flushPendingTracks(&pending, folder: folder)
                }
            }

            if progress.scanned % Self.importSaveBatchSize == 0 {
                try? context.save()
            }
        }

        await flushPendingTracks(&pending, folder: folder)
        await flushPendingUpdates(&pendingUpdates, folder: folder)
        folder.lastScanAt = .now
        try? context.save()
    }

    /// 重新扫描某个文件夹：补新增文件、标记丢失文件
    @discardableResult
    func rescan(folder: LibraryFolder) async -> Int {
        guard !isImporting, folder.exists else { return 0 }
        isImporting = true
        progress = ImportProgress()
        cancelRequested = false
        defer {
            isImporting = false
            progress.currentFile = ""
            cancelRequested = false
        }

        let dir = folder.url
        let files = await scanAudioFiles(in: dir, includeSubfolders: folder.includesSubfolders)
        progress.total = files.count

        var seenKeys = Set(folder.tracks.map { canonicalPath($0.filePath) })
        var pending: [PendingImportTrack] = []

        var added = 0
        for fileURL in files {
            if cancelRequested { break }
            let key = canonicalPath(fileURL.path)
            progress.scanned += 1
            progress.currentFile = fileURL.lastPathComponent
            if seenKeys.contains(key) { continue }
            guard let meta = await AudioMetadataReader.read(url: fileURL) else { continue }
            pending.append(PendingImportTrack(key: key, filePath: fileURL.path, metadata: meta))
            seenKeys.insert(key)
            added += 1
            progress.added += 1
            if pending.count >= Self.importSaveBatchSize {
                await flushPendingTracks(&pending, folder: folder)
            }
        }
        await flushPendingTracks(&pending, folder: folder)

        // 文件回来后也要把丢失状态清掉；文件检查放到后台 actor。
        if context.hasChanges { try? context.save() }
        let changes = (try? await statusScanner.scan(folderID: folder.uid)) ?? []
        applyMissingChanges(changes)

        folder.lastScanAt = .now
        try? context.save()
        return added
    }

    /// 标记所有已丢失的文件
    /// 有些下载器（如 QQ 音乐）把封面写进文件的资源分支图标里。
    /// 启动时对还没有封面的曲目做一次补齐，只读 xattr，开销很小。
    func backfillArtworkFromFileIcons() async {
        var descriptor = FetchDescriptor<Track>(
            predicate: #Predicate<Track> { $0.artworkData == nil && !$0.isMissing }
        )
        descriptor.propertiesToFetch = [\.uid, \.filePath, \.isMissing, \.artworkData]
        let pending = (try? context.fetch(descriptor)) ?? []
        guard !pending.isEmpty else { return }

        var changed = false
        for track in pending {
            let path = track.filePath
            let artwork = await Task.detached(priority: .utility) {
                FileIconArtwork.artworkData(from: URL(fileURLWithPath: path))
            }.value
            if let artwork {
                track.artworkData = artwork
                changed = true
            }
            await Task.yield()
        }
        if changed { try? context.save() }
    }

    func refreshMissingStatus() async {
        // 先把主上下文的未保存改动落盘，后台 ModelActor 才能看到最新数据。
        if context.hasChanges { try? context.save() }
        let changes = (try? await statusScanner.scan()) ?? []
        applyMissingChanges(changes)
    }

    private func applyMissingChanges(_ changes: [MissingStatusChange]) {
        guard !changes.isEmpty else { return }
        let status = Dictionary(uniqueKeysWithValues: changes.map { ($0.uid, $0.isMissing) })
        let ids = Array(status.keys)
        let descriptor = FetchDescriptor<Track>(
            predicate: #Predicate<Track> { ids.contains($0.uid) }
        )
        let tracks = (try? context.fetch(descriptor)) ?? []
        for track in tracks where track.modelContext != nil {
            guard let missing = status[track.uid] else { continue }
            track.isMissing = missing
        }
        try? context.save()
    }

    /// 弹出文件夹选择面板并导入
    func presentOpenPanel() {
        guard !isImporting else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.canCreateDirectories = false
        panel.prompt = String(localized: "导入")
        panel.message = String(localized: "选择要导入的音乐文件夹")
        if panel.runModal() == .OK {
            let urls = panel.urls
            guard !urls.isEmpty else { return }
            Task { await importFolders(urls) }
        }
    }

    /// 发现含音乐的子文件夹时询问；返回 nil 表示用户取消
    private func promptForSubfolders(in urls: [URL]) -> SubfolderDecision? {
        let count = urls.reduce(0) {
            $0 + AudioFileScanner.subfolderCountWithAudio(in: $1, includeHiddenFiles: includeHiddenFiles)
        }
        guard count > 0 else {
            return SubfolderDecision(includeSubfolders: true, splitSubfolders: false)
        }

        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = String(localized: "发现子文件夹")
        alert.informativeText = String(localized: "选中的文件夹里有 \(count) 个子文件夹含有音乐。勾选「合并文件夹」会并进当前文件夹；不勾选则逐个创建文件夹。")
        alert.addButton(withTitle: String(localized: "一起导入"))
        alert.addButton(withTitle: String(localized: "仅导入当前文件夹"))
        alert.addButton(withTitle: String(localized: "取消"))

        let mergeCheckbox = NSButton(
            checkboxWithTitle: String(localized: "合并文件夹"),
            target: nil,
            action: nil
        )
        mergeCheckbox.state = .on
        alert.accessoryView = mergeCheckbox

        switch alert.runModal() {
        case .alertFirstButtonReturn:
            return SubfolderDecision(
                includeSubfolders: true,
                splitSubfolders: mergeCheckbox.state == .off
            )
        case .alertSecondButtonReturn:
            return SubfolderDecision(includeSubfolders: false, splitSubfolders: false)
        default:
            return nil
        }
    }

    /// 拖拽文件夹到窗口时导入
    func importURLs(_ urls: [URL]) {
        let directories = urls.filter { url in
            var isDir: ObjCBool = false
            return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue
        }
        guard !directories.isEmpty else { return }
        Task { await importFolders(directories) }
    }

    private func nextFolderSortOrder() -> Int {
        let existing = (try? context.fetch(FetchDescriptor<LibraryFolder>())) ?? []
        return (existing.map(\.sortOrder).max() ?? -1) + 1
    }

    private func findOrCreateFolder(path: String, name: String) -> LibraryFolder {
        let descriptor = FetchDescriptor<LibraryFolder>(predicate: #Predicate<LibraryFolder> { $0.path == path })
        if let existing = try? context.fetch(descriptor), let folder = existing.first {
            if folder.volumeIdentifier == nil {
                applyVolumeInfo(to: folder, url: folder.url)
            }
            return folder
        }
        let url = URL(fileURLWithPath: path, isDirectory: true)
        let info = VolumeLocator.info(for: url)
        let folder = LibraryFolder(
            path: path,
            name: name,
            sortOrder: nextFolderSortOrder(),
            volumeIdentifier: info.identifier,
            volumeRootPath: info.root?.path,
            isNetworkVolume: !info.isLocal
        )
        context.insert(folder)
        return folder
    }

    private func apply(_ meta: AudioMetadata, to track: Track, fileURL: URL, folder: LibraryFolder) {
        track.title = meta.title
        track.artist = meta.artist
        track.album = meta.album
        track.genre = meta.genre
        track.composer = meta.composer
        track.year = meta.year
        track.trackNumber = meta.trackNumber
        track.discNumber = meta.discNumber
        track.duration = meta.duration
        track.fileSize = meta.fileSize
        track.fileFormat = meta.fileFormat
        track.sampleRate = meta.sampleRate
        track.channels = meta.channels
        track.bitrate = meta.bitrate
        track.artworkData = meta.artworkData
        track.isMissing = false
        if track.folder == nil { track.folder = folder }
        if let f = track.folder, !f.tracks.contains(where: { $0.uid == track.uid }) {
            f.tracks.append(track)
        }
    }

    private func flushPendingTracks(_ pending: inout [PendingImportTrack], folder: LibraryFolder) async {
        guard !pending.isEmpty else { return }
        let batch = pending
        pending.removeAll()
        if context.hasChanges { try? context.save() }

        do {
            let inserted = try await importWriter.insert(batch, folderID: folder.uid)
            importIndex.merge(inserted) { _, new in new }
        } catch {
            // ModelActor 写入失败时退回主线程，至少保证导入不会中断。
            for draft in batch {
                let track = makeTrack(from: draft)
                track.folder = folder
                folder.tracks.append(track)
                context.insert(track)
                importIndex[draft.key] = track.persistentModelID
            }
            try? context.save()
        }
    }

    private func flushPendingUpdates(_ pending: inout [PendingImportUpdate], folder: LibraryFolder) async {
        guard !pending.isEmpty else { return }
        let batch = pending
        pending.removeAll()
        if context.hasChanges { try? context.save() }

        do {
            try await importWriter.update(batch, folderID: folder.uid)
        } catch {
            for draft in batch {
                guard let track = context.model(for: draft.persistentID) as? Track else { continue }
                apply(draft.metadata, to: track, fileURL: URL(fileURLWithPath: draft.filePath), folder: folder)
            }
            try? context.save()
        }
    }

    private func makeTrack(from draft: PendingImportTrack) -> Track {
        let meta = draft.metadata
        return Track(
            title: meta.title,
            artist: meta.artist,
            album: meta.album,
            genre: meta.genre,
            composer: meta.composer,
            year: meta.year,
            trackNumber: meta.trackNumber,
            discNumber: meta.discNumber,
            duration: meta.duration,
            fileSize: meta.fileSize,
            fileFormat: meta.fileFormat,
            sampleRate: meta.sampleRate,
            channels: meta.channels,
            bitrate: meta.bitrate,
            filePath: draft.filePath,
            artworkData: meta.artworkData
        )
    }

    private func scanAudioFiles(in directory: URL, includeSubfolders: Bool) async -> [URL] {
        let includeHidden = includeHiddenFiles
        return await Task.detached(priority: .userInitiated) {
            AudioFileScanner.scanAudioFiles(
                in: directory,
                includeHiddenFiles: includeHidden,
                includeSubfolders: includeSubfolders
            )
        }.value
    }

    private func scanSubfolders(in directory: URL) async -> [URL] {
        let includeHidden = includeHiddenFiles
        return await Task.detached(priority: .userInitiated) {
            AudioFileScanner.subfoldersWithAudio(
                in: directory,
                includeHiddenFiles: includeHidden
            )
        }.value
    }

    nonisolated fileprivate static func canonicalPath(_ path: String) -> String {
        URL(fileURLWithPath: path).resolvingSymlinksInPath().path
    }

    private func canonicalPath(_ path: String) -> String {
        Self.canonicalPath(path)
    }
}


/// 在独立 ModelContext 中检查全部曲目的文件存在性，避免主线程做全库 fetch 和文件 I/O。
@ModelActor
private actor LibraryStatusScanner {
    func scan(folderID: UUID? = nil) throws -> [MissingStatusChange] {
        modelContext.rollback()
        var descriptor: FetchDescriptor<Track>
        if let folderID {
            descriptor = FetchDescriptor<Track>(
                predicate: #Predicate<Track> { $0.folder?.uid == folderID }
            )
        } else {
            descriptor = FetchDescriptor<Track>()
        }
        descriptor.propertiesToFetch = [\.uid, \.filePath, \.isMissing, \.folder]
        let tracks = try modelContext.fetch(descriptor)
        var changes: [MissingStatusChange] = []
        for track in tracks {
            if let folder = track.folder, folder.isNetworkVolume, !folder.isVolumeMounted {
                continue
            }
            let isMissing = !FileManager.default.fileExists(atPath: track.filePath)
            if track.isMissing != isMissing {
                changes.append(MissingStatusChange(uid: track.uid, isMissing: isMissing))
            }
        }
        return changes
    }
}

private struct MissingStatusChange: Sendable {
    let uid: UUID
    let isMissing: Bool
}


@ModelActor
private actor LibraryImportIndexScanner {
    func scan() throws -> [String: PersistentIdentifier] {
        modelContext.rollback()
        var descriptor = FetchDescriptor<Track>()
        descriptor.propertiesToFetch = [\.uid, \.filePath]
        let tracks = try modelContext.fetch(descriptor)
        var index: [String: PersistentIdentifier] = [:]
        for track in tracks {
            index[LibraryImporter.canonicalPath(track.filePath)] = track.persistentModelID
        }
        return index
    }
}


private struct PendingImportUpdate: Sendable {
    let key: String
    let persistentID: PersistentIdentifier
    let filePath: String
    let metadata: AudioMetadata
}

private struct PendingImportTrack: Sendable {
    let key: String
    let filePath: String
    let metadata: AudioMetadata
}

private enum ImportWriterError: Error {
    case folderMissing
}

@ModelActor
private actor LibraryImportWriter {
    func insert(_ drafts: [PendingImportTrack], folderID: UUID) throws -> [String: PersistentIdentifier] {
        let folder = try modelContext.fetch(FetchDescriptor<LibraryFolder>(
            predicate: #Predicate<LibraryFolder> { $0.uid == folderID }
        )).first
        guard let folder else { throw ImportWriterError.folderMissing }

        var index: [String: PersistentIdentifier] = [:]
        for draft in drafts {
            let meta = draft.metadata
            let track = Track(
                title: meta.title,
                artist: meta.artist,
                album: meta.album,
                genre: meta.genre,
                composer: meta.composer,
                year: meta.year,
                trackNumber: meta.trackNumber,
                discNumber: meta.discNumber,
                duration: meta.duration,
                fileSize: meta.fileSize,
                fileFormat: meta.fileFormat,
                sampleRate: meta.sampleRate,
                channels: meta.channels,
                bitrate: meta.bitrate,
                filePath: draft.filePath,
                artworkData: meta.artworkData
            )
            track.folder = folder
            folder.tracks.append(track)
            modelContext.insert(track)
            index[draft.key] = track.persistentModelID
        }
        try modelContext.save()
        return index
    }

    func update(_ updates: [PendingImportUpdate], folderID: UUID) throws {
        let folder = try modelContext.fetch(FetchDescriptor<LibraryFolder>(
            predicate: #Predicate<LibraryFolder> { $0.uid == folderID }
        )).first
        guard let folder else { throw ImportWriterError.folderMissing }

        for update in updates {
            guard let track = modelContext.model(for: update.persistentID) as? Track else { continue }
            let meta = update.metadata
            track.title = meta.title
            track.artist = meta.artist
            track.album = meta.album
            track.genre = meta.genre
            track.composer = meta.composer
            track.year = meta.year
            track.trackNumber = meta.trackNumber
            track.discNumber = meta.discNumber
            track.duration = meta.duration
            track.fileSize = meta.fileSize
            track.fileFormat = meta.fileFormat
            track.sampleRate = meta.sampleRate
            track.channels = meta.channels
            track.bitrate = meta.bitrate
            track.artworkData = meta.artworkData
            track.isMissing = false
            if track.folder == nil { track.folder = folder }
            if let f = track.folder, !f.tracks.contains(where: { $0.uid == track.uid }) {
                f.tracks.append(track)
            }
        }
        try modelContext.save()
    }
}
