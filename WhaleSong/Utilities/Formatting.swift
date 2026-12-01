import Foundation

enum TimeFormatting {
    /// 0:05 / 3:05 / 1:02:05
    static func string(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let total = Int(seconds.rounded())
        let s = total % 60
        let m = (total / 60) % 60
        let h = total / 3600
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%d:%02d", m, s)
    }

    /// 4:12 / 1:02:05 —— 与 string 相同，保留语义别名
    static func clock(_ seconds: Double) -> String { string(seconds) }
}

enum NumberFormatting {
    static func bytes(_ value: Int) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter.string(fromByteCount: Int64(value))
    }

    /// 44.1 kHz / 48 kHz
    static func sampleRate(_ hz: Int) -> String {
        guard hz > 0 else { return "—" }
        if hz % 1000 == 0 { return "\(hz / 1000) kHz" }
        let khz = Double(hz) / 1000
        return String(format: "%.1f kHz", khz).replacingOccurrences(of: ".0 kHz", with: " kHz")
    }
}
