import AppKit
import SlidewiseCore
import Testing

@testable import Slidewise

/// `start()` is never called, so no hardware or permission is involved.
@MainActor
@Suite struct AppModelTests {
    private let directory = URL.temporaryDirectory.appending(path: "slidewise-\(UUID().uuidString)")
    private let model: AppModel

    init() {
        model = AppModel(store: ConfigurationStore(directory: directory))
        model.undoManager.groupsByEvent = false
    }

    private func step(_ body: () -> Void) {
        model.undoManager.beginUndoGrouping()
        body()
        model.undoManager.endUndoGrouping()
    }

    @Test func mediaZonesAreMarkedWithoutThePermission() {
        var zone = Zone.newButton
        zone.gestures[0].action = Action(.nextTrack)
        #expect(zone.needsAccessibility && model.isBlocked(zone) == !model.hasAccessibility)
        zone.isEnabled = false
        #expect(!model.isBlocked(zone))
        #expect(!model.isBlocked(.newVerticalSlider))
    }

    /// The sidebar and the controls depend on it to stay still during a drag.
    @Test func movingAZoneOnlyUpdatesWhatShowsIt() throws {
        let zone = try #require(model.selectedProfile?.zones.first)
        nonisolated(unsafe) var updates = 0
        withObservationTracking {
            _ = (model.profileList, model.preferences, model.isPaused)
        } onChange: { updates += 1 }
        step { model.updateZone(zone.id) { $0.frame.y += 0.1 } }
        #expect(updates == 0)
        step { model.setProfile(model.selectedProfileID, enabled: false) }
        #expect(updates == 1 && model.profileList.first?.isEnabled == false)
        model.preferences.showsGrid.toggle()
        #expect(model.preferences == model.configuration.preferences)
    }

    @Test func zonesCanBeAddedDuplicatedAndDeletedWithUndo() throws {
        let original = try #require(model.selectedProfile?.zones)
        step { model.addZone(.newButton) }
        let added = try #require(model.selectedZone)
        step { model.duplicateZone(added.id) }
        let copy = try #require(model.selectedZone)
        #expect(copy.id != added.id && copy.frame.x > added.frame.x)
        step { model.deleteZone(added.id) }
        #expect(model.selectedProfile?.zones.count == original.count + 1)
        for _ in 0..<3 { model.undoManager.undo() }
        #expect(model.selectedProfile?.zones == original)
        for _ in 0..<3 { model.undoManager.redo() }
        #expect(model.selectedProfile?.zones.last == copy)
    }

    @Test func aDragIsASingleUndoStep() throws {
        let zone = try #require(model.selectedProfile?.zones[0])
        step {
            for offset in 1...10 {
                model.updateZone(zone.id, key: "move") { $0.frame.y = Double(offset) / 100 }
            }
        }
        #expect(model.selectedProfile?.zones[0].frame.y == 0.1)
        model.undoManager.undo()
        #expect(model.selectedProfile?.zones[0] == zone)
        #expect(!model.undoManager.canUndo)
    }

    @Test func applicationProfilesStartFromGlobalAndAreUnique() throws {
        step { model.addProfile(bundleIdentifier: "com.example.a", name: "A") }
        let profile = try #require(model.selectedProfile)
        #expect(profile.zones.count == model.configuration.profiles[0].zones.count)
        model.addProfile(bundleIdentifier: "com.example.a", name: "A")
        #expect(model.configuration.profiles.count == 2)
        step { model.deleteProfile(profile.id) }
        #expect(model.selectedProfile?.isGlobal == true)
        model.deleteProfile(model.selectedProfileID)
        #expect(model.configuration.profiles.count == 1, "Global cannot be deleted")
    }

    @Test func profilesSurviveAnExportAndImport() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        step { model.addProfile(bundleIdentifier: "com.example.a", name: "A") }
        let profile = try #require(model.selectedProfile)
        let url = directory.appending(path: "profile.json")
        model.exportProfile(profile, to: url)
        let imported = try #require(model.readProfile(from: url))
        #expect(model.existingProfile(for: imported)?.id == profile.id)
        step { model.install(imported) }
        #expect(model.configuration.profiles.count == 2)
        #expect(model.selectedProfile?.id == imported.id)

        try Data("[]".utf8).write(to: url)
        #expect(model.readProfile(from: url) == nil)
        #expect(model.alert != nil)
    }
}

@Suite struct WindowPlacerTests {
    @Test func halvesCoverTheScreenWithoutGaps() throws {
        let area = CGRect(x: 0, y: 33, width: 1471, height: 889)
        let window = CGRect(x: 10, y: 50, width: 3000, height: 400)
        func target(_ kind: Action.Kind) throws -> CGRect {
            try #require(WindowPlacer.target(for: kind, window: window, in: area))
        }
        #expect(try target(.windowLeftHalf).maxX == target(.windowRightHalf).minX)
        #expect(try target(.windowLeftHalf).union(target(.windowRightHalf)) == area)
        #expect(try target(.windowTopHalf).union(target(.windowBottomHalf)) == area)
        #expect(try target(.windowCenter).width == area.width)
        #expect(WindowPlacer.target(for: .mute, window: window, in: area) == nil)
    }
}
