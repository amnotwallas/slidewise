import CSlidewiseEngine
import Foundation

/// Native trackpad gestures that are currently enabled.
public struct NativeGestures: OptionSet, Sendable {
    public let rawValue: UInt32
    public init(rawValue: UInt32) { self.rawValue = rawValue }

    public static let scroll = Self(rawValue: 1 << 0)
    public static let notificationCenter = Self(rawValue: 1 << 1)
    public static let threeFingerSwipe = Self(rawValue: 1 << 2)
    public static let fourFingerSwipe = Self(rawValue: 1 << 3)
    public static let secondaryClick = Self(rawValue: 1 << 4)
    public static let smartZoom = Self(rawValue: 1 << 5)
    public static let lookUp = Self(rawValue: 1 << 6)
    public static let tapToClick = Self(rawValue: 1 << 7)
}

public struct ZoneIssue: Hashable, Sendable {
    /// Order matches `IssueKind` in the engine.
    public enum Kind: UInt8, Sendable {
        case overlap, delayedTap, tapHidesClick, tooSmall, coversPointerArea
        case nativeScroll, nativeNotificationCenter, nativeSwipe
        case nativeSecondaryClick, nativeSmartZoom, nativeLookUp
    }

    public var kind: Kind
    public var zone: Zone.ID
    public var other: Zone.ID?

    public func involves(_ id: Zone.ID) -> Bool { zone == id || other == id }

    public static func find(
        in zones: [Zone], native: NativeGestures, size: TrackpadSize
    ) -> [ZoneIssue] {
        let (active, raw) = zones.engineZones
        var buffer = [SWIssue](
            repeating: SWIssue(kind: 0, zone: 0, other: 0, has_other: false), count: 256)
        let count = sw_validate(
            raw, raw.count, native.rawValue, Float(size.width), Float(size.height),
            &buffer, buffer.count)
        // The engine sees every gesture apart: the same warning is shown once.
        var seen = Set<ZoneIssue>()
        return buffer.prefix(count).compactMap { issue in
            guard let kind = Kind(rawValue: issue.kind) else { return nil }
            let found = ZoneIssue(
                kind: kind, zone: active[Int(issue.zone)].zone,
                other: issue.has_other ? active[Int(issue.other)].zone : nil)
            return seen.insert(found).inserted ? found : nil
        }
    }
}
