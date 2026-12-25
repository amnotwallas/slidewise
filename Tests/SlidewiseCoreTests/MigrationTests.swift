import Foundation
import Testing

@testable import SlidewiseCore

/// A file as version 0.1.0 wrote it, with every field away from its default.
private let versionOne = """
    {
      "schemaVersion" : 1,
      "preferences" : {
        "gridSpacing" : 2, "ignoresTouchesWhileTyping" : false, "isPaused" : true,
        "showsGrid" : false, "snapsZones" : false
      },
      "profiles" : [
        {
          "id" : "11111111-1111-1111-1111-111111111111", "isEnabled" : true, "name" : "Global",
          "zones" : [
            {
              "action" : { "kind" : "volume" },
              "fingers" : 2,
              "frame" : { "height" : 0.5, "width" : 0.1, "x" : 0.9, "y" : 0.2 },
              "gesture" : "slideVertical",
              "hapticFeedback" : false,
              "id" : "22222222-2222-2222-2222-222222222222",
              "isEnabled" : true,
              "modifiers" : ["control", "command"],
              "name" : "Loud",
              "reverseAction" : { "kind" : "none" },
              "sensitivity" : 2.5
            }
          ]
        },
        {
          "bundleIdentifier" : "com.example.editor",
          "id" : "33333333-3333-3333-3333-333333333333", "isEnabled" : false, "name" : "Editor",
          "zones" : [
            {
              "action" : { "kind" : "shortcut", "shortcut" : { "keyCode" : 1, "modifiers" : ["command"] } },
              "fingers" : 1,
              "frame" : { "height" : 0.2, "width" : 0.2, "x" : 0.4, "y" : 0.4 },
              "gesture" : "swipeLeft",
              "hapticFeedback" : true,
              "id" : "44444444-4444-4444-4444-444444444444",
              "isEnabled" : false,
              "modifiers" : [],
              "name" : "",
              "reverseAction" : { "application" : "com.example.app", "kind" : "openApplication" },
              "sensitivity" : 1
            }
          ]
        }
      ]
    }
    """

private func temporaryStore() -> ConfigurationStore {
    ConfigurationStore(
        directory: .temporaryDirectory.appending(path: "slidewise-migration-\(UUID().uuidString)"))
}

@Suite struct MigrationTests {
    private let expected: [Zone] = [
        Zone(
            id: UUID(uuidString: "22222222-2222-2222-2222-222222222222")!, name: "Loud",
            frame: ZoneFrame(x: 0.9, y: 0.2, width: 0.1, height: 0.5), gesture: .slideVertical,
            fingers: 2, modifiers: [.control, .command], sensitivity: 2.5, action: Action(.volume),
            hapticFeedback: false),
        Zone(
            id: UUID(uuidString: "44444444-4444-4444-4444-444444444444")!, isEnabled: false,
            frame: ZoneFrame(x: 0.4, y: 0.4, width: 0.2, height: 0.2), gesture: .swipeLeft,
            action: Action(.shortcut, shortcut: Shortcut(keyCode: 1, modifiers: .command)),
            reverseAction: Action(.openApplication, application: "com.example.app")),
    ]

    @Test func aVersionOneFileKeepsEverythingAndIsBackedUp() throws {
        let store = temporaryStore()
        let directory = store.fileURL.deletingLastPathComponent()
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try versionOne.write(to: store.fileURL, atomically: true, encoding: .utf8)

        guard case .loaded(let configuration) = store.load() else {
            Issue.record("expected the file to load")
            return
        }
        #expect(configuration.schemaVersion == 2)
        #expect(configuration.profiles.map(\.name) == ["Global", "Editor"])
        #expect(configuration.profiles[1].bundleIdentifier == "com.example.editor")
        #expect(!configuration.profiles[1].isEnabled)
        #expect(configuration.profiles.flatMap(\.zones) == expected)
        #expect(configuration.preferences.gridSpacing == 2 && configuration.preferences.isPaused)
        #expect(!configuration.preferences.ignoresTouchesWhileTyping)
        #expect(configuration.preferences.radialShortcut == nil)
        #expect(configuration.profiles.allSatisfy { $0.radialMenu == nil })

        let backup = directory.appending(path: "configuration.v1-backup.json")
        #expect(try String(contentsOf: backup, encoding: .utf8) == versionOne)

        // Saved in the new format, it reads the same, and the backup stays.
        try store.save(configuration)
        #expect(store.load() == .loaded(configuration))
        #expect(try String(contentsOf: backup, encoding: .utf8) == versionOne)
    }

    @Test func aVersionOneProfileCanBeImported() throws {
        let zone = """
            {"action": {"kind": "mute"}, "fingers": 1,
             "frame": {"height": 0.2, "width": 0.2, "x": 0, "y": 0}, "gesture": "longPress",
             "hapticFeedback": true, "id": "55555555-5555-5555-5555-555555555555",
             "isEnabled": true, "modifiers": [], "name": "", "reverseAction": {"kind": "none"},
             "sensitivity": 1}
            """
        let file = """
            {"format": "slidewise-profile", "schemaVersion": 1, "profile": {
             "id": "66666666-6666-6666-6666-666666666666", "name": "A", "isEnabled": true,
             "bundleIdentifier": "a", "zones": [\(zone)]}}
            """
        let profile = try ConfigurationStore.importProfile(Data(file.utf8))
        #expect(profile.zones[0].gestures.map(\.gesture) == [.longPress])
        #expect(profile.zones[0].gestures[0].action == Action(.mute))
    }
}
