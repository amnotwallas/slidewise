import Foundation

public struct Profile: Codable, Hashable, Identifiable, Sendable {
    public static let maximumZones = 64

    public var id: UUID
    public var name: String
    /// `nil` for the Global profile.
    public var bundleIdentifier: String?
    public var isEnabled: Bool
    public var zones: [Zone]
    /// `nil` to use the menu of the Global profile.
    public var radialMenu: [RadialItem]?

    public init(
        id: UUID = UUID(), name: String, bundleIdentifier: String?, isEnabled: Bool = true,
        zones: [Zone], radialMenu: [RadialItem]? = nil
    ) {
        self.id = id
        self.name = name
        self.bundleIdentifier = bundleIdentifier
        self.isEnabled = isEnabled
        self.zones = zones
        self.radialMenu = radialMenu
    }

    public var isGlobal: Bool { bundleIdentifier == nil }

    /// Swipes for the tracks, a double tap to play or pause and a slide for
    /// the volume, together in a strip along a side edge. A plain volume slider
    /// that the strip covers is turned off, not deleted, and lends it its place.
    public mutating func addMediaControls(named name: String) -> Zone.ID {
        let slider = zones.firstIndex { zone in
            zone.isEnabled && zone.gestures.count == 1 && zone.gestures[0].gesture == .slideVertical
                && zone.gestures[0].action.kind == .volume && zone.gestures[0].fingers == 1
                && zone.gestures[0].modifiers.isEmpty
        }
        let width = 0.15
        var frame = ZoneFrame(x: 1 - width, y: 0.15, width: width, height: 0.7)
        var volume = GestureBinding(gesture: .slideVertical, action: Action(.volume))
        if let slider {
            let old = zones[slider]
            zones[slider].isEnabled = false
            frame.y = old.frame.y
            frame.height = old.frame.height
            if old.frame.x + old.frame.width / 2 < 0.5 { frame.x = 0 }
            volume.sensitivity = old.gestures[0].sensitivity
            volume.hapticFeedback = old.gestures[0].hapticFeedback
        }
        // Less travel than usual, so that a swipe also fits towards the edge.
        let zone = Zone(
            name: name, frame: frame,
            gestures: [
                volume,
                GestureBinding(gesture: .swipeRight, sensitivity: 1.5, action: Action(.nextTrack)),
                GestureBinding(
                    gesture: .swipeLeft, sensitivity: 1.5, action: Action(.previousTrack)),
                GestureBinding(gesture: .doubleTap, action: Action(.playPause)),
            ])
        zones.append(zone)
        return zone.id
    }

    /// Removes a zone. A plain volume slider that had been turned off for a set
    /// of gestures comes back if nothing else changes the volume.
    public mutating func removeZone(_ id: Zone.ID) {
        guard let index = zones.firstIndex(where: { $0.id == id }) else { return }
        let removed = zones.remove(at: index)
        guard removed.gestures.count > 1, removed.gestures.contains(where: \.slidesVolume),
            !zones.contains(where: { $0.isEnabled && $0.gestures.contains(where: \.slidesVolume) }),
            let slider = zones.firstIndex(where: {
                !$0.isEnabled && $0.gestures.count == 1 && $0.gestures[0].slidesVolume
            })
        else { return }
        zones[slider].isEnabled = true
    }

    /// A copy whose identifiers cannot collide with existing ones.
    public var withNewIdentifiers: Profile {
        var copy = self
        copy.id = UUID()
        for index in copy.zones.indices {
            copy.zones[index].id = UUID()
            for gesture in copy.zones[index].gestures.indices {
                copy.zones[index].gestures[gesture].id = UUID()
            }
        }
        for index in copy.radialMenu?.indices ?? 0..<0 { copy.radialMenu?[index].id = UUID() }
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
        copy.radialMenu = radialMenu.map(RadialItem.sanitized)
        return copy
    }
}

public struct Preferences: Codable, Hashable, Sendable {
    public var isPaused = false
    public var showsGrid = true
    public var snapsZones = true
    /// Spacing of the editor's grid in millimeters.
    public var gridSpacing = Self.gridSpacings[0]
    public var ignoresTouchesWhileTyping = true
    /// Opens the radial menu from the keyboard.
    public var radialShortcut: Shortcut?
    /// Opens the radial menu from a button of the mouse, numbered from 0.
    public var radialMouseButton: Int?

    /// The left and right buttons cannot be taken.
    public static let mouseButtons = 2...31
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
        ignoresTouchesWhileTyping = try read(.ignoresTouchesWhileTyping, true)
        radialShortcut = try values.decodeIfPresent(Shortcut.self, forKey: .radialShortcut)
        let button = try values.decodeIfPresent(Int.self, forKey: .radialMouseButton)
        radialMouseButton = button.flatMap { Self.mouseButtons.contains($0) ? $0 : nil }
    }
}

public struct Configuration: Codable, Hashable, Sendable {
    /// Increase when a change cannot be read by older versions.
    /// Version 2 gave zones several gestures and added the radial menu.
    public static let currentVersion = 2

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

    /// The radial menu in effect: that of the active profile, or of Global.
    public func radialMenu(for bundleIdentifier: String?) -> [RadialItem] {
        activeProfile(for: bundleIdentifier)?.radialMenu
            ?? profiles.first(where: \.isGlobal)?.radialMenu ?? RadialItem.standard
    }

    /// Exactly one Global profile, first, and one profile per application.
    var sanitized: Configuration {
        var copy = self
        copy.schemaVersion = Self.currentVersion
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

extension GestureBinding {
    fileprivate var slidesVolume: Bool {
        gesture == .slideVertical && action.kind == .volume
    }
}
