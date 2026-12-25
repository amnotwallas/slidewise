import Foundation
import Testing

@testable import SlidewiseCore

private let size = TrackpadSize.fallback

private func temporaryStore() -> ConfigurationStore {
    ConfigurationStore(
        directory: .temporaryDirectory.appending(path: "slidewise-tests-\(UUID().uuidString)"))
}

@Suite struct ConfigurationTests {
    @Test func roundTripKeepsEverything() throws {
        let store = temporaryStore()
        defer { try? FileManager.default.removeItem(at: store.fileURL.deletingLastPathComponent()) }
        var configuration = Configuration.standard
        configuration.preferences.isPaused = true
        configuration.profiles.append(
            Profile(
                name: "Editor", bundleIdentifier: "com.example.editor",
                zones: [
                    Zone(
                        name: "Save", frame: ZoneFrame(x: 0.2, y: 0.2, width: 0.2, height: 0.2),
                        gesture: .doubleTap, fingers: 2, modifiers: [.command, .shift],
                        sensitivity: 2,
                        action: Action(
                            .shortcut, shortcut: Shortcut(keyCode: 1, modifiers: .command)),
                        reverseAction: Action(.openApplication, application: "com.example.app"))
                ]))
        guard case .firstLaunch = store.load() else {
            Issue.record("expected a first launch")
            return
        }
        try store.save(configuration)
        #expect(store.load() == .loaded(configuration))
    }

    @Test func damagedAndNewerFilesAreBackedUp() throws {
        for contents in ["{ not json", #"{"schemaVersion": 99, "profiles": "future"}"#] {
            let store = temporaryStore()
            let directory = store.fileURL.deletingLastPathComponent()
            defer { try? FileManager.default.removeItem(at: directory) }
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try contents.write(to: store.fileURL, atomically: true, encoding: .utf8)
            guard case .recovered(_, let backup?) = store.load() else {
                Issue.record("expected a recovery")
                continue
            }
            #expect(try String(contentsOf: backup, encoding: .utf8) == contents)
        }
    }

    @Test func outOfRangeValuesAreCorrected() throws {
        var configuration = Configuration.standard
        let id = configuration.profiles[0].zones[0].id
        configuration.profiles[0].zones[0].frame = ZoneFrame(x: 5, y: -3, width: 9, height: 0)
        configuration.profiles[0].zones[0].gestures[0].fingers = 40
        configuration.profiles[0].zones[0].gestures[0].sensitivity = 0
        configuration.profiles[0].zones[1].id = id
        configuration.profiles.append(configuration.profiles[0])
        let fixed = try ConfigurationStore.decode(JSONEncoder().encode(configuration))
        let zone = fixed.profiles[0].zones[0]
        #expect(fixed.profiles.count == 1)
        #expect(zone.frame == ZoneFrame(x: 0, y: 0, width: 1, height: ZoneFrame.minimumSize))
        #expect(zone.gestures[0].fingers == 4 && zone.gestures[0].sensitivity == 0.25)
        #expect(Set(fixed.profiles[0].zones.map(\.id)).count == 5)
    }

    @Test func missingPreferencesUseDefaults() throws {
        let json = #"{"schemaVersion": 1, "preferences": {"showsGrid": false}, "profiles": []}"#
        let value = try ConfigurationStore.decode(Data(json.utf8))
        #expect(!value.preferences.showsGrid && value.preferences.snapsZones)
        #expect(value.profiles.first?.isGlobal == true)
    }

    @Test func profilesAreExportedAndImported() throws {
        let profile = Configuration.standard.profiles[0]
        let imported = try ConfigurationStore.importProfile(ConfigurationStore.export(profile))
        #expect(imported.id != profile.id)
        #expect(imported.zones.map(\.frame) == profile.zones.map(\.frame))
        #expect(Set(imported.zones.map(\.id)).isDisjoint(with: profile.zones.map(\.id)))
        #expect(throws: ConfigurationError.notAProfile) {
            try ConfigurationStore.importProfile(Data(#"{"schemaVersion": 1}"#.utf8))
        }
        #expect(throws: ConfigurationError.newerVersion(3)) {
            try ConfigurationStore.importProfile(Data(#"{"schemaVersion": 3}"#.utf8))
        }
    }

    @Test func applicationProfilesReplaceGlobalOnlyWhileEnabled() {
        var configuration = Configuration.standard
        configuration.profiles.append(Profile(name: "A", bundleIdentifier: "a", zones: []))
        #expect(configuration.activeProfile(for: "a")?.name == "A")
        #expect(configuration.activeProfile(for: "b")?.isGlobal == true)
        configuration.profiles[1].isEnabled = false
        #expect(configuration.activeProfile(for: "a")?.isGlobal == true)
        configuration.profiles[0].isEnabled = false
        #expect(configuration.activeProfile(for: nil) == nil)
    }
}

/// Exercises the C interface with the zones the app actually ships.
@Suite struct EngineBridgeTests {
    private func slide(_ engine: GestureEngine, x: Double, from: Double, to: Double) -> EngineOutput
    {
        var output = EngineOutput()
        var events: [GestureEvent] = []
        for frame in 0...40 {
            let y = from + (to - from) * Double(frame) / 40
            output = engine.frame(
                time: 10 + Double(frame) * 0.008,
                contacts: [TouchContact(id: 1, x: x, y: y, sizeInMillimeters: 8)],
                modifiers: [], isSuppressed: false)
            events += output.events
        }
        output.events = events
        return output
    }

    private func level(_ events: [GestureEvent]) -> Int {
        events.reduce(0) { if case .slideStepped(_, let steps) = $1 { $0 + steps } else { $0 } }
    }

    @Test func edgesMapToTheirActions() throws {
        let zones = Configuration.standard.profiles[0].zones
        for (x, action) in [(0.03, Action.Kind.brightness), (0.97, .volume)] {
            let engine = GestureEngine(size: size)
            _ = engine.setZones(zones)
            let output = slide(engine, x: x, from: 0.8, to: 0.2)
            guard case .slideBegan(let zone) = try #require(output.events.first) else {
                Issue.record("expected a slide")
                return
            }
            #expect(zone.binding.action.kind == action)
            #expect(output.isCapturing && output.isArmed && !output.hasFailed)
            // Most of the zone's height covers most of the range (64 steps).
            #expect((35...48).contains(level(output.events)))
            let lift = engine.frame(time: 11, contacts: [], modifiers: [], isSuppressed: false)
            #expect(lift.events == [.slideEnded(zone)] && !lift.isCapturing)
        }
    }

    @Test func theCenterStaysNative() {
        let engine = GestureEngine(size: size)
        _ = engine.setZones(Configuration.standard.profiles[0].zones)
        let output = slide(engine, x: 0.5, from: 0.7, to: 0.3)
        #expect(output == EngineOutput())
    }

    @Test func sensitivityScalesTheResult() {
        var zone = Configuration.standard.profiles[0].zones[1]
        let engine = GestureEngine(size: size)
        _ = engine.setZones([zone])
        let normal = level(slide(engine, x: 0.97, from: 0.8, to: 0.2).events)
        zone.gestures[0].sensitivity = 2
        let fast = GestureEngine(size: size)
        _ = fast.setZones([zone])
        let doubled = level(slide(fast, x: 0.97, from: 0.8, to: 0.2).events)
        #expect(abs(doubled - normal * 2) <= 2)
    }

    @Test func disabledAndEmptyZonesAreIgnored() {
        var zones = Configuration.standard.profiles[0].zones
        zones[0].isEnabled = false
        zones[1].gestures[0].action = .none
        let engine = GestureEngine(size: size)
        _ = engine.setZones(zones)
        #expect(slide(engine, x: 0.03, from: 0.8, to: 0.2).events.isEmpty)
    }

    @Test func clickZonesDecideButtons() {
        var zones = Configuration.standard.profiles[0].zones
        zones[4].isEnabled = true
        let engine = GestureEngine(size: size)
        _ = engine.setZones(zones)
        let touch = TouchContact(id: 1, x: 0.8, y: 0.95, sizeInMillimeters: 8)
        let output = engine.frame(time: 1, contacts: [touch], modifiers: [], isSuppressed: false)
        #expect(output.isArmed)
        let expected = Trigger(zone: zones[4].id, binding: zones[4].gestures[0])
        #expect(engine.buttonDown(time: 1.1, modifiers: []).0 == .trigger(expected))
        #expect(engine.buttonDown(time: 1.2, modifiers: .shift).0 == .pass)
    }

    @Test func issuesReferToZoneIdentifiers() {
        var zones = Configuration.standard.profiles[0].zones
        let all = NativeGestures(rawValue: .max)
        #expect(ZoneIssue.find(in: zones, native: all, size: size).isEmpty)
        var copy = zones[1]
        copy.id = UUID()
        zones.append(copy)
        let issues = ZoneIssue.find(in: zones, native: all, size: size)
        #expect(issues == [ZoneIssue(kind: .overlap, zone: zones[1].id, other: copy.id)])
    }
}

@Suite struct SnappingTests {
    private let frame = ZoneFrame(x: 0.31, y: 0.4, width: 0.2, height: 0.2)
    private let other = ZoneFrame(x: 0.1, y: 0.7, width: 0.2, height: 0.1)

    @Test func movingAlignsWithNeighbors() {
        let (result, guides) = Snapping.move(frame, others: [other], tolerance: (0.02, 0.02))
        #expect(abs(result.x - 0.3) < 1e-9 && abs(guides.x! - 0.3) < 1e-9)
        #expect(result.width == frame.width)
    }

    @Test func movingStaysInside() {
        let outside = ZoneFrame(x: 0.95, y: -0.4, width: 0.2, height: 0.2)
        let (result, _) = Snapping.move(outside, others: [], tolerance: (0, 0))
        #expect(result == ZoneFrame(x: 0.8, y: 0, width: 0.2, height: 0.2))
    }

    @Test func resizingKeepsTheOppositeEdge() {
        let (wide, guides) = Snapping.resize(
            frame, edges: [.left, .bottom], dx: -0.02, dy: 0.09, others: [other],
            tolerance: (0.015, 0.015))
        #expect(abs(wide.x - 0.3) < 1e-9 && abs(wide.maxX - frame.maxX) < 1e-9)
        #expect(abs(wide.maxY - 0.7) < 1e-9 && wide.y == frame.y)
        #expect(abs(guides.x! - 0.3) < 1e-9 && abs(guides.y! - 0.7) < 1e-9)
    }

    @Test func theGridIsUsedOnlyWithoutACloserNeighbor() {
        let free = ZoneFrame(x: 0.612, y: 0.33, width: 0.1, height: 0.1)
        let (aligned, guides) = Snapping.move(
            free, others: [other], tolerance: (0.015, 0.015), grid: (0.05, 0.05))
        #expect(abs(aligned.x - 0.6) < 1e-9 && abs(aligned.y - 0.35) < 1e-9)
        #expect(guides == Snapping.Guides())
        let (neighbor, _) = Snapping.move(
            frame, others: [other], tolerance: (0.02, 0.02), grid: (0.32, 0.32))
        #expect(abs(neighbor.x - 0.3) < 1e-9)
        let (resized, _) = Snapping.resize(
            free, edges: .right, dx: 0.085, dy: 0, others: [], tolerance: (0.015, 0.015),
            grid: (0.05, 0.05))
        #expect(abs(resized.maxX - 0.8) < 1e-9)
    }

    @Test func theMinimumSizeStaysOnTheGrid() {
        let start = ZoneFrame(x: 0.6, y: 0.6, width: 0.3, height: 0.3)
        let (small, _) = Snapping.resize(
            start, edges: [.right, .top], dx: -0.29, dy: 0.29, others: [],
            tolerance: (0.001, 0.001), grid: (0.03, 0.03))
        #expect(abs(small.maxX - 0.66) < 1e-9 && abs(small.y - 0.84) < 1e-9)
        #expect(small.isLargeEnough)
    }

    @Test func drawingWorksInAnyDirectionAndStaysInside() {
        let (drawn, guides) = Snapping.draw(
            from: (0.912, 0.688), to: (0.703, 1.2), others: [], tolerance: (0.01, 0.01),
            grid: (0.05, 0.05))
        #expect(abs(drawn.x - 0.7) < 1e-9 && abs(drawn.maxX - 0.9) < 1e-9)
        #expect(abs(drawn.y - 0.7) < 1e-9 && abs(drawn.maxY - 1) < 1e-9)
        #expect(guides == Snapping.Guides(x: nil, y: 1))
    }

    @Test func resizingRespectsTheMinimumSize() {
        let (small, _) = Snapping.resize(
            frame, edges: .right, dx: -5, dy: 0, others: [], tolerance: nil)
        #expect(abs(small.width - ZoneFrame.minimumSize) < 1e-9 && small.x == frame.x)
    }
}
