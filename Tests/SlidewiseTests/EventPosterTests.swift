import AppKit
import Testing

@testable import Slidewise

@Suite struct EventPosterTests {
    @Test func fineLevelKeysCarryShiftAndOption() throws {
        let event = try #require(EventPoster.event(.volumeDown, isDown: true, isFine: true))
        #expect(event.subtype.rawValue == 8 && event.data1 == 1 << 16 | 0xA << 8)
        #expect(event.modifierFlags.isSuperset(of: [.shift, .option]))
        let plain = try #require(EventPoster.event(.mute, isDown: false, isFine: false))
        #expect(plain.data1 == 7 << 16 | 0xB << 8)
        #expect(plain.modifierFlags.isDisjoint(with: [.shift, .option]))
    }
}
