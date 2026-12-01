import AppKit
import SwiftUI
import XCTest
@testable import WhaleSong

final class ArtworkPlaceholderTests: XCTestCase {
    func testInitialUsesFirstCharacterUppercased() {
        XCTAssertEqual(ArtworkPlaceholder.initial(for: "aurora drift"), "A")
        XCTAssertEqual(ArtworkPlaceholder.initial(for: "  white space"), "W")
        XCTAssertNil(ArtworkPlaceholder.initial(for: "   "))
    }

    func testColorsAreStableAndSeedDependent() {
        let first = ArtworkPlaceholder.colors(for: "Aurora Drift")
        let second = ArtworkPlaceholder.colors(for: "Aurora Drift")
        let other = ArtworkPlaceholder.colors(for: "Glasshouse")

        XCTAssertEqual(first.count, 3)
        XCTAssertEqual(components(first), components(second))
        XCTAssertNotEqual(components(first), components(other))
    }

    private func components(_ colors: [Color]) -> [String] {
        colors.map { color in
            let nsColor = NSColor(color).usingColorSpace(.deviceRGB) ?? .black
            return String(format: "%.3f/%.3f/%.3f", nsColor.redComponent, nsColor.greenComponent, nsColor.blueComponent)
        }
    }
}
