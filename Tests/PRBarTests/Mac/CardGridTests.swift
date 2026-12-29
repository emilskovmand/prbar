import SwiftUI
import XCTest
@testable import PRBar

final class CardGridTests: XCTestCase {
    /// The height three cards take up at a width, where the second is the tallest.
    @MainActor private func height(at width: CGFloat) -> CGFloat {
        let grid = CardGrid(rowSpacing: 24) {
            ForEach([100, 160, 80], id: \.self) { Color.clear.frame(height: CGFloat($0)) }
        }
        return NSHostingController(rootView: grid).sizeThatFits(in: CGSize(width: width, height: 5000)).height
    }

    @MainActor func testRowsAreAsTallAsTheirTallestCard() {
        XCTAssertEqual(height(at: 500), 100 + 24 + 160 + 24 + 80, "one column")
        XCTAssertEqual(height(at: 900), 160 + 24 + 80, "two")
        XCTAssertEqual(height(at: 1400), 160, "three")
    }
}
