import XCTest
@testable import WhaleSong

final class SpectrumAnalyzerTests: XCTestCase {
    private func sine(frequency: Double, sampleRate: Double = 48000, count: Int = 1024) -> [Float] {
        (0..<count).map { index in
            Float(sin(2 * Double.pi * frequency * Double(index) / sampleRate)) * 0.5
        }
    }

    private func peakIndex(_ analyzer: SpectrumAnalyzer) -> Int {
        let levels = analyzer.currentLevels()
        let maxLevel = levels.max() ?? 0
        return levels.firstIndex(of: maxLevel) ?? 0
    }

    func testPeakBandTracksFrequency() {
        let analyzer = SpectrumAnalyzer(frequencyRange: .defaultValue)
        analyzer.configure(sampleRate: 48000)

        analyzer.analyze(samples: sine(frequency: 100))
        let lowPeak = peakIndex(analyzer)
        XCTAssertTrue(abs(lowPeak - 3) <= 2, "100Hz 应落在低频段附近，实际 \(lowPeak)")

        analyzer.analyze(samples: sine(frequency: 6000))
        let highPeak = peakIndex(analyzer)
        XCTAssertTrue(highPeak > lowPeak + 5, "6kHz 的峰值应明显高于 100Hz 的段位，实际 \(highPeak) vs \(lowPeak)")
    }

    func testSilenceProducesZeroLevels() {
        let analyzer = SpectrumAnalyzer(frequencyRange: .defaultValue)
        analyzer.configure(sampleRate: 48000)
        analyzer.analyze(samples: [Float](repeating: 0, count: 1024))
        XCTAssertTrue(analyzer.currentLevels().allSatisfy { $0 == 0 })
    }

    func testLevelsAreNormalized() {
        let analyzer = SpectrumAnalyzer(frequencyRange: .defaultValue)
        analyzer.configure(sampleRate: 48000)
        analyzer.analyze(samples: sine(frequency: 440))
        let levels = analyzer.currentLevels()
        XCTAssertTrue(levels.allSatisfy { $0 >= 0 && $0 <= 1 })
        XCTAssertGreaterThan(levels.max() ?? 0, 0.2)
    }

    func testHighBandStaysVisibleWithLoudBass() {
        let analyzer = SpectrumAnalyzer(frequencyRange: .defaultValue)
        analyzer.configure(sampleRate: 48000)
        let bass = sine(frequency: 80, count: 2048)
        let treble = sine(frequency: 10000, count: 2048)
        let mixed = zip(bass, treble).map { $0 * 0.7 + $1 * 0.1 }
        analyzer.analyze(samples: mixed)
        let levels = analyzer.currentLevels()
        let highBand = levels[(levels.count / 2)...].max() ?? 0
        XCTAssertGreaterThan(highBand, 0.05, "高频不应被低频峰值归一化压没")
    }


    func testTopBandRespondsToHighFrequencyTone() {
        let analyzer = SpectrumAnalyzer(frequencyRange: .defaultValue)
        analyzer.configure(sampleRate: 48000)
        analyzer.analyze(samples: sine(frequency: 14000, count: 2048))
        let levels = analyzer.currentLevels()
        XCTAssertGreaterThan(levels[levels.count - 1], 0.05)
    }

    func testEveryBandCoversAtLeastOneBin() {
        let analyzer = SpectrumAnalyzer(frequencyRange: .defaultValue)
        analyzer.configure(sampleRate: 48000)
        analyzer.analyze(samples: sine(frequency: 60))
        let levels = analyzer.currentLevels()
        XCTAssertEqual(levels.count, 24)
        XCTAssertGreaterThan(levels[0], 0, "第一列应该有数据")
        XCTAssertGreaterThan(levels[1], 0, "第二列应该有数据")
        XCTAssertGreaterThan(levels[2], 0, "第三列应该有数据")
    }

    func testSpectrumStyleRoundTrip() {
        for style in SpectrumStyle.allCases {
            XCTAssertEqual(SpectrumStyle(rawValue: style.rawValue), style)
            XCTAssertFalse(style.label.isEmpty)
            XCTAssertFalse(style.symbol.isEmpty)
        }
    }
}
