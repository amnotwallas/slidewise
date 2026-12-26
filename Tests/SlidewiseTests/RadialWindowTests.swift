import AppKit
import Testing

@testable import Slidewise

/// The window of the radial menu. Nothing is put on screen.
@MainActor
@Suite struct RadialWindowTests {
    private let controller = RadialMenuController()

    @Test func isKeptUntilTheMenuChanges() {
        var built = 0
        func entries() -> [RadialEntry] {
            built += 1
            return (0..<4).map {
                RadialEntry(
                    title: "Item \($0)", problem: nil, symbol: "circle", applicationIcon: nil,
                    tint: .systemBlue)
            }
        }
        let first = controller.prepare("menu", entries: entries)
        #expect(controller.prepare("menu", entries: entries) === first)
        #expect(built == 1)
        #expect(controller.prepare("edited menu", entries: entries) !== first)
        #expect(built == 2)
        #expect(!controller.isOpen)
        #expect(!first.isVisible)
    }
}
