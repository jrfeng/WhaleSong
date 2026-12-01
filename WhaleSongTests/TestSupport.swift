import Foundation

/// 测试辅助：生成合法的 PCM WAV 文件，并创建独立临时目录
enum TestAudioFiles {
    private static func le32(_ value: UInt32) -> [UInt8] {
        [UInt8(value & 0xFF), UInt8((value >> 8) & 0xFF), UInt8((value >> 16) & 0xFF), UInt8((value >> 24) & 0xFF)]
    }

    private static func le16(_ value: UInt16) -> [UInt8] {
        [UInt8(value & 0xFF), UInt8((value >> 8) & 0xFF)]
    }

    /// 创建独立的临时目录，避免测试之间互相干扰
    static func makeTempDir() throws -> URL {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("MusicPlayerTest-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }

    /// 写入一个静音 PCM WAV 文件（用于扫描、元数据与播放测试）
    static func writeWAV(to url: URL, seconds: Double, sampleRate: Int, channels: Int) throws {
        let frames = Int(seconds * Double(sampleRate))
        let bytesPerFrame = channels * 2
        let byteRate = sampleRate * bytesPerFrame
        let dataSize = frames * bytesPerFrame

        var data = Data()
        func fourCC(_ text: String) { data.append(contentsOf: Array(text.utf8)) }

        fourCC("RIFF")
        data.append(contentsOf: le32(UInt32(36 + dataSize)))
        fourCC("WAVE")
        fourCC("fmt ")
        data.append(contentsOf: le32(16))
        data.append(contentsOf: le16(1))            // PCM
        data.append(contentsOf: le16(UInt16(channels)))
        data.append(contentsOf: le32(UInt32(sampleRate)))
        data.append(contentsOf: le32(UInt32(byteRate)))
        data.append(contentsOf: le16(UInt16(bytesPerFrame)))
        data.append(contentsOf: le16(16))           // bit depth
        fourCC("data")
        data.append(contentsOf: le32(UInt32(dataSize)))
        data.append(Data(count: dataSize))          // 静音采样

        try data.write(to: url)
    }
}
