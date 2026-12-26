import AppKit
import SlidewiseCore
import Testing

@testable import Slidewise

/// Editing gestures and the radial menu. `start()` is never called.
@MainActor
@Suite struct EditingTests {
    private let model: AppModel

    init() {
        let directory = URL.temporaryDirectory.appending(path: "slidewise-\(UUID().uuidString)")
        model = AppModel(store: ConfigurationStore(directory: directory))
        model.undoManager.groupsByEvent = false
    }

    private func step(_ body: () -> Void) {
        model.undoManager.beginUndoGrouping()
        body()
        model.undoManager.endUndoGrouping()
    }

    @Test func gesturesAreAddedAndRemovedButNeverTheLast() throws {
        let zone = try #require(model.selectedProfile?.zones.first)
        let added = GestureBinding(gesture: .doubleTap, action: Action(.playPause))
        step { model.addGesture(added, to: zone.id) }
        #expect(model.selectedProfile?.zones[0].gestures.last == added)
        step { model.deleteGesture(zone.gestures[0].id, from: zone.id) }
        #expect(model.selectedProfile?.zones[0].gestures == [added])
        model.deleteGesture(added.id, from: zone.id)
        #expect(model.selectedProfile?.zones[0].gestures == [added])
        model.undoManager.undo()
        model.undoManager.undo()
        #expect(model.selectedProfile?.zones[0] == zone)
    }

    @Test func mediaControlsAreOneUndoStep() throws {
        let original = try #require(model.selectedProfile?.zones)
        step { model.addMediaControls() }
        #expect(model.selectedZone?.gestures.count == 4)
        model.undoManager.undo()
        #expect(model.selectedProfile?.zones == original)
    }

    @Test func theRingKeepsBetweenFourAndEightItems() {
        #expect(model.radialItems == RadialItem.standard)
        for _ in 0..<5 { step { model.addRadialItem() } }
        #expect(model.radialItems.count == 8)
        for item in model.radialItems { step { model.deleteRadialItem(item.id) } }
        #expect(model.radialItems.count == 4)
    }

    @Test func droppingOntoAZoneAddsAGestureAndSelectsIt() throws {
        let zone = try #require(model.selectedProfile?.zones.first)
        let added = GestureBinding(gesture: .doubleTap, action: Action(.playPause))
        step { model.place(.addGesture(added, to: zone.id)) }
        #expect(model.selectedZoneID == zone.id)
        #expect(model.editedGestureID == added.id)
        model.undoManager.undo()
        #expect(model.selectedProfile?.zones.first == zone)
    }

    @Test func droppingOntoTheRingReplacesOrInserts() {
        let original = model.radialItems
        step { model.place(Action(.windowMaximize), in: .replace(1)) }
        #expect(model.radialItems[1].id == original[1].id)
        #expect(model.radialItems[1].action == Action(.windowMaximize))
        step { model.place(Action(.copy), in: .insert(2)) }
        #expect(model.radialItems.count == original.count + 1)
        #expect(model.selectedItemID == model.radialItems[2].id)
    }

    @Test func itemsAreReorderedAndRestored() {
        let original = model.radialItems
        step { model.moveRadialItem(original[0].id, to: 2) }
        #expect(model.radialItems.map(\.id) == [1, 2, 0, 3, 4, 5].map { original[$0].id })
        model.undoManager.undo()
        #expect(model.radialItems == original)
    }

    @Test func aDroppedShapeAsksForItsActionAndTakesTheChoice() {
        var zone = Zone.newButton
        zone.frame = ZoneFrame(x: 0.3, y: 0.3, width: 0.2, height: 0.2)
        step { model.addAndAsk(zone) }
        #expect(model.pickingZoneID == zone.id)
        step { model.choose(Action(.copy), for: zone.id) }
        #expect(model.selectedZone?.gestures[0].action.kind == .copy)
        model.editorSection = .radialMenu
        #expect(model.pickingZoneID == nil)
    }

    @Test func anApplicationUsesTheGlobalRingUntilItHasItsOwn() {
        step { model.addProfile(bundleIdentifier: "com.example.a", name: "A") }
        #expect(model.usesGlobalRadialMenu)
        // Inherited items cannot be edited from the application's profile.
        model.addRadialItem()
        #expect(model.configuration.profiles[0].radialMenu == nil)
        step { model.usesGlobalRadialMenu = false }
        let first = model.radialItems[0]
        step { model.updateRadialItem(first.id) { $0.action = Action(.mute) } }
        #expect(model.radialItems[0].action.kind == .mute)
        #expect(model.configuration.radialMenu(for: nil)[0].action.kind == .copy)
        step { model.usesGlobalRadialMenu = true }
        #expect(model.radialItems[0].action.kind == .copy)
    }
}

@MainActor
@Suite struct RadialPlacementTests {
    private let screen = CGRect(x: -1920, y: 0, width: 1920, height: 1050)

    @Test func theMenuOpensAroundThePointerAndStaysOnItsScreen() {
        let middle = CGPoint(x: -900, y: 500)
        #expect(RadialMenuController.center(for: middle, in: screen) == middle)
        let corner = RadialMenuController.center(for: CGPoint(x: -1919, y: 1049), in: screen)
        #expect(corner == CGPoint(x: -1785, y: 915))
        let other = RadialMenuController.center(for: CGPoint(x: -1, y: 1), in: screen)
        #expect(other == CGPoint(x: -135, y: 158))
    }

    @Test func aPlainKeyIsNotTakenFromEveryApplication() {
        #expect(!Shortcut(keyCode: 0, modifiers: []).isSafeGlobally)
        #expect(!Shortcut(keyCode: 0, modifiers: .shift).isSafeGlobally)
        #expect(Shortcut(keyCode: 0, modifiers: [.control, .option]).isSafeGlobally)
        #expect(Shortcut(keyCode: 105, modifiers: []).isSafeGlobally)
    }
}
