import Foundation
import SlidewiseCore

/// Reads, and never writes, the trackpad preferences chosen by the user.
enum NativeGestureSettings {
    static func current() -> NativeGestures {
        let domain = "com.apple.AppleMultitouchTrackpad" as CFString
        CFPreferencesAppSynchronize(domain)
        // Unknown values count as enabled: a spare warning beats a missing one.
        func isOn(_ key: String) -> Bool {
            let value = CFPreferencesCopyAppValue(key as CFString, domain) as? Int
            return value.map { $0 != 0 } ?? true
        }
        var result: NativeGestures = []
        let keys: [(NativeGestures, [String])] = [
            (.scroll, ["TrackpadScroll"]),
            (.notificationCenter, ["TrackpadTwoFingerFromRightEdgeSwipeGesture"]),
            (
                .threeFingerSwipe,
                [
                    "TrackpadThreeFingerHorizSwipeGesture", "TrackpadThreeFingerVertSwipeGesture",
                    "TrackpadThreeFingerDrag",
                ]
            ),
            (
                .fourFingerSwipe,
                ["TrackpadFourFingerHorizSwipeGesture", "TrackpadFourFingerVertSwipeGesture"]
            ),
            (.secondaryClick, ["TrackpadRightClick"]),
            (.smartZoom, ["TrackpadTwoFingerDoubleTapGesture"]),
            (.lookUp, ["TrackpadThreeFingerTapGesture"]),
            (.tapToClick, ["Clicking"]),
        ]
        for (gesture, names) in keys where names.contains(where: isOn) { result.insert(gesture) }
        return result
    }
}
