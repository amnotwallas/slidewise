import Foundation
import Testing

@testable import SlidewiseCore

@Suite struct RadialMenuTests {
    private let center = CGPoint(x: 500, y: 500)

    private func session(count: Int = 6) -> RadialSession {
        RadialSession(center: center, pointer: center, count: count)
    }

    private func point(_ index: Int, of count: Int = 6, distance: Double = 96) -> CGPoint {
        let offset = RadialLayout.position(of: index, count: count, radius: distance)
        return CGPoint(x: center.x + offset.x, y: center.y + offset.y)
    }

    @Test(arguments: 4...8)
    func everyItemIsFoundInItsDirection(count: Int) {
        let top = RadialLayout.position(of: 0, count: count, radius: 10)
        #expect(abs(top.x) < 1e-9 && abs(top.y - 10) < 1e-9)
        for index in 0..<count {
            #expect(session(count: count).item(at: point(index, of: count)) == index)
        }
        // Clockwise: the second item is to the right of the first.
        #expect(RadialLayout.position(of: 1, count: count, radius: 10).x > 0)
    }

    @Test func theCenterAndTheOutsideHoldNoItem() {
        #expect(session().item(at: center) == nil)
        #expect(session().item(at: point(2, distance: 39)) == nil)
        #expect(session().item(at: point(2, distance: 171)) == nil)
        #expect(session().item(at: point(2, distance: 150)) == 2)
    }

    @Test func clickingChoosesOrCancels() {
        #expect(session().clicked(at: point(3), after: 0.1) == .choose(3))
        #expect(session().clicked(at: center, after: 1) == .cancel)
        #expect(session().clicked(at: point(3, distance: 300), after: 0.1) == .cancel)
        // The tap that opened the menu may arrive as a click right after, also
        // over an item when the menu had to move away from the edge of a screen.
        #expect(session().clicked(at: center, after: 0.1) == .stay)
        let shifted = RadialSession(center: center, pointer: point(2), count: 6)
        #expect(shifted.clicked(at: point(2), after: 0.1) == .stay)
        #expect(shifted.clicked(at: point(2), after: 1) == .choose(2))
    }

    @Test func releasingChoosesOnlyAfterPointing() {
        var short = session()
        #expect(short.buttonReleased(at: center) == .stay)
        var held = session()
        #expect(held.pointerMoved(to: point(1)) == 1)
        #expect(held.buttonReleased(at: point(1)) == .choose(1))
        var returned = session()
        _ = returned.pointerMoved(to: point(1))
        #expect(returned.buttonReleased(at: center) == .stay)
        // Near the edge of a screen the menu opens with an item under the
        // pointer: a short press must not choose it.
        var shifted = RadialSession(center: center, pointer: point(0), count: 6)
        #expect(shifted.buttonReleased(at: point(0)) == .stay)
    }

    @Test func aProfileHasFourToEightItems() throws {
        var configuration = Configuration.standard
        configuration.profiles[0].radialMenu = [RadialItem(action: Action(.copy))]
        let item = RadialItem(action: Action(.paste))
        configuration.profiles.append(
            Profile(
                name: "A", bundleIdentifier: "a", zones: [],
                radialMenu: Array(repeating: item, count: 12)))
        let read = try ConfigurationStore.decode(JSONEncoder().encode(configuration))
        let global = try #require(read.profiles[0].radialMenu)
        #expect(global.map(\.action.kind) == [.copy, .none, .none, .none])
        let other = try #require(read.profiles[1].radialMenu)
        #expect(other.count == 8 && Set(other.map(\.id)).count == 8)
    }

    @Test func applicationProfilesInheritTheGlobalMenu() {
        var configuration = Configuration.standard
        #expect(configuration.radialMenu(for: nil) == RadialItem.standard)
        let custom = [Action.Kind.mute, .copy, .paste, .playPause].map { RadialItem(action: Action($0)) }
        configuration.profiles[0].radialMenu = custom
        configuration.profiles.append(Profile(name: "A", bundleIdentifier: "a", zones: []))
        #expect(configuration.radialMenu(for: "a") == custom)
        let own = Array(custom.reversed())
        configuration.profiles[1].radialMenu = own
        #expect(configuration.radialMenu(for: "a") == own)
        configuration.profiles[1].isEnabled = false
        #expect(configuration.radialMenu(for: "a") == custom)
        #expect(RadialItem.standard == RadialItem.standard)
    }

    @Test func triggersAreRememberedAndUnusableButtonsDropped() throws {
        var preferences = Preferences()
        preferences.radialShortcut = Shortcut(keyCode: 49, modifiers: [.control, .option])
        preferences.radialMouseButton = 3
        let read = try JSONDecoder().decode(
            Preferences.self, from: JSONEncoder().encode(preferences))
        #expect(read == preferences)
        let left = try JSONDecoder().decode(
            Preferences.self, from: Data(#"{"radialMouseButton": 0}"#.utf8))
        #expect(left.radialMouseButton == nil)
    }

    @Test func theNewActionsAskOnlyForWhatTheyNeed() {
        #expect(Action(.copy).needsAccessibility && Action(.paste).needsAccessibility)
        #expect(!Action(.radialMenu).needsAccessibility)
        #expect(Action.kinds(for: .tap).contains(.radialMenu))
        #expect(!Action.kinds(for: .slideVertical).contains(.radialMenu))
        #expect(!Action.radialKinds.contains(.radialMenu) && !Action.radialKinds.contains(.volume))
    }
}
