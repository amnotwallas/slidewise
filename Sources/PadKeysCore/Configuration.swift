import Foundation

public struct Profile: Codable, Hashable, Identifiable, Sendable {
    public static let maximumZones = 64

    public var id: UUID
    public var name: String
    /// `nil` for the Global profile.
    public var bundleIdentifier: String?
    public var isEnabled: Bool
    public var zones: [Zone]

    public init(
        id: UUID = UUID(), name: String, bundleIdentifier: String?, isEnabled: Bool = true,
        zones: [Zone]
    ) {
        self.id = id
        self.name = name
        self.bundleIdentifier = bundleIdentifier
        self.isEnabled = isEnabled
        self.zones = zones
    }

    public var isGlobal: Bool { bundleIdentifier == nil }

    /// A copy whose identifiers cannot collide with existing ones.
    public var withNewIdentifiers: Profile {
        var copy = self
        copy.id = UUID()
        for index in copy.zones.indices { copy.zones[index].id = UUID() }
        return copy
    }

    var sanitized: Profile {
        var copy = self
        var seen = Set<UUID>()
        copy.name = String(name.prefix(80))
        copy.zones = zones.prefix(Self.maximumZones).map { zone in
            var zone = zone.sanitized
            if !seen.insert(zone.id).inserted { zone.id = UUID() }
            return zone
        }
        return copy
    }
}

public struct Preferences: Codable, Hashable, Sendable {
    public var isPaused = false
    public var showsGrid = true
    public var snapsZones = true
    /// Spacing of the editor's grid in millimeters.
    public var gridSpacing = Self.gridSpacings[0]
    public var showsLevelIndicator = true
    public var ignoresTouchesWhileTyping = true

    public static let gridSpacings = [1, 2, 5]

    public init() {}

    // Missing keys keep their default, so adding one does not need a migration.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        func read(_ key: CodingKeys, _ fallback: Bool) throws -> Bool {
            try values.decodeIfPresent(Bool.self, forKey: key) ?? fallback
        }
        isPaused = try read(.isPaused, false)
        showsGrid = try read(.showsGrid, true)
        snapsZones = try read(.snapsZones, true)
        let spacing = try values.decodeIfPresent(Int.self, forKey: .gridSpacing)
        gridSpacing = Self.gridSpacings.first { $0 == spacing } ?? Self.gridSpacings[0]
        showsLevelIndicator = try read(.showsLevelIndicator, true)
        ignoresTouchesWhileTyping = try read(.ignoresTouchesWhileTyping, true)
    }
}

public struct Configuration: Codable, Hashable, Sendable {
    /// Increase when a change cannot be read by older versions.
    public static let currentVersion = 1

    public var schemaVersion = Self.currentVersion
    public var preferences = Preferences()
    public var profiles: [Profile]

    public init(profiles: [Profile]) { self.profiles = profiles }

    /// The profile in effect. An enabled application profile replaces Global.
    public func activeProfile(for bundleIdentifier: String?) -> Profile? {
        let specific = profiles.first {
            !$0.isGlobal && $0.isEnabled && $0.bundleIdentifier == bundleIdentifier
        }
        return specific ?? profiles.first { $0.isGlobal && $0.isEnabled }
    }

    /// Exactly one Global profile, first, and one profile per application.
    var sanitized: Configuration {
        var copy = self
        var bundles = Set<String?>()
        var identifiers = Set<UUID>()
        copy.profiles = profiles.map(\.sanitized).filter {
            bundles.insert($0.bundleIdentifier).inserted
        }.map {
            identifiers.insert($0.id).inserted ? $0 : $0.withNewIdentifiers
        }
        if let index = copy.profiles.firstIndex(where: \.isGlobal) {
            copy.profiles.insert(copy.profiles.remove(at: index), at: 0)
        } else {
            copy.profiles.insert(Configuration.standard.profiles[0], at: 0)
        }
        return copy
    }

    /// Edge controls only. The center is left to macOS.
    public static var standard: Configuration {
        Configuration(profiles: [
            Profile(
                name: "Global", bundleIdentifier: nil,
                zones: [
                    Zone(
                        frame: ZoneFrame(x: 0, y: 0.12, width: 0.08, height: 0.7),
                        gesture: .slideVertical, action: Action(.brightness)),
                    Zone(
                        frame: ZoneFrame(x: 0.92, y: 0.12, width: 0.08, height: 0.7),
                        gesture: .slideVertical, action: Action(.volume)),
                    Zone(
                        frame: ZoneFrame(x: 0.1, y: 0, width: 0.8, height: 0.1),
                        gesture: .slideHorizontal, action: Action(.switchTab)),
                    // Off until the user opts in: they change how native clicks behave.
                    Zone(
                        isEnabled: false,
                        frame: ZoneFrame(x: 0, y: 0.84, width: 0.5, height: 0.16),
                        gesture: .click, action: Action(.leftClick), hapticFeedback: false),
                    Zone(
                        isEnabled: false,
                        frame: ZoneFrame(x: 0.5, y: 0.84, width: 0.5, height: 0.16),
                        gesture: .click, action: Action(.rightClick), hapticFeedback: false),
                ])
        ])
    }
}
