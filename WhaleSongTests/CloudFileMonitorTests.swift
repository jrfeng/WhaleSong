import XCTest
@testable import WhaleSong

@MainActor
final class CloudFileMonitorTests: XCTestCase {
    func testLocalFileIsNotCloud() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("cloud-test-\(UUID().uuidString).wav")
        try Data().write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        XCTAssertEqual(CloudFileMonitor.shared.state(for: url), .local)
    }

    func testEnsureDownloadedReturnsImmediatelyForLocalFile() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("cloud-test-\(UUID().uuidString).wav")
        try Data().write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        let result = await CloudFileMonitor.shared.ensureDownloaded(url, timeout: 1)
        XCTAssertTrue(result)
    }

    func testCachedStateReflectsQueriedState() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("cloud-cache-\(UUID().uuidString).wav")
        try Data().write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        XCTAssertNil(CloudFileMonitor.shared.cachedState(for: url))
        XCTAssertEqual(CloudFileMonitor.shared.state(for: url), .local)
        XCTAssertEqual(CloudFileMonitor.shared.cachedState(for: url), .local)
    }

    func testClassifyMapsDownloadedICloudItem() {
        XCTAssertEqual(
            CloudFileMonitor.classify(isUbiquitous: true, isDownloading: false, status: .current),
            .downloaded
        )
        XCTAssertEqual(
            CloudFileMonitor.classify(isUbiquitous: true, isDownloading: false, status: .downloaded),
            .downloaded
        )
    }

    func testClassifyMapsCloudOnlyAndDownloading() {
        XCTAssertEqual(
            CloudFileMonitor.classify(isUbiquitous: true, isDownloading: false, status: .notDownloaded),
            .cloud
        )
        XCTAssertEqual(
            CloudFileMonitor.classify(isUbiquitous: true, isDownloading: true, status: .notDownloaded),
            .downloading
        )
    }

    func testClassifyTreatsNonUbiquitousAsLocal() {
        XCTAssertEqual(
            CloudFileMonitor.classify(isUbiquitous: false, isDownloading: false, status: nil),
            .local
        )
    }

    func testLocalFolderIsNotCloudFolder() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("cloud-folder-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: url) }

        XCTAssertFalse(CloudFileMonitor.shared.isCloudFolder(url))
    }

    func testMissingFileTreatedAsLocal() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("not-exists-\(UUID().uuidString).wav")
        XCTAssertEqual(CloudFileMonitor.shared.state(for: url), .local)
    }
}
