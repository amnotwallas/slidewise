import Foundation
import Testing

@testable import SlidewiseCore

private let size = TrackpadSize.fallback

/// Feeds a straight movement of one finger and lifts it.
private func stroke(
    _ engine: GestureEngine, from: (Double, Double), to: (Double, Double), frames: Int = 30,
    at start: Double = 10
) -> [GestureEvent] {
    var events: [GestureEvent] = []
    for frame in 0...frames {
        let progress = Double(frame) / Double(frames)
        let contact = TouchContact(
            id: 1, x: from.0 + (to.0 - from.0) * progress, y: from.1 + (to.1 - from.1) * progress,
            sizeInMillimeters: 8)
        events += engine.frame(
            time: start + Double(frame) * 0.008, contacts: [contact], modifiers: [],
            isSuppressed: false
        ).events
    }
    events += engine.frame(
        time: start + Double(frames + 1) * 0.008, contacts: [], modifiers: [], isSuppressed: false
    ).events
    return events
}

private func actions(_ events: [GestureEvent]) -> [Action.Kind] {
    events.compactMap {
        switch $0 {
        case .triggered(let trigger), .slideBegan(let trigger): trigger.binding.action.kind
        default: nil
        }
    }
}

@Suite struct MediaControlsTests {
    @Test func removingTheSetBringsBackTheVolumeSliderItTurnedOff() {
        var profile = Profile(
            name: "Global", bundleIdentifier: nil,
            zones: [
                Zone(
                    frame: ZoneFrame(x: 0.94, y: 0.15, width: 0.06, height: 0.7),
                    gesture: .slideVertical, action: Action(.volume))
            ])
        let id = profile.addMediaControls(named: "Media")
        #expect(!profile.zones[0].isEnabled)
        profile.removeZone(id)
        #expect(profile.zones.count == 1 && profile.zones[0].isEnabled)
    }

    @Test func removingAnotherZoneLeavesASliderThatIsOff() {
        var slider = Zone(
            frame: ZoneFrame(x: 0.94, y: 0.15, width: 0.06, height: 0.7),
            gesture: .slideVertical, action: Action(.volume))
        slider.isEnabled = false
        let button = Zone(
            frame: ZoneFrame(x: 0.4, y: 0.4, width: 0.2, height: 0.2), gesture: .doubleTap,
            action: Action(.copy))
        var profile = Profile(name: "Global", bundleIdentifier: nil, zones: [slider, button])
        profile.removeZone(button.id)
        #expect(profile.zones.count == 1 && !profile.zones[0].isEnabled)
    }

    private func mediaZone() -> Zone {
        var profile = Profile(name: "Global", bundleIdentifier: nil, zones: [])
        _ = profile.addMediaControls(named: "Media")
        return profile.zones[0]
    }

    @Test(arguments: [
        ((0.87, 0.5), (0.99, 0.5), [Action.Kind.nextTrack]),
        ((0.95, 0.5), (0.70, 0.5), [.previousTrack]),
        ((0.95, 0.7), (0.95, 0.3), [.volume]),
        ((0.95, 0.3), (0.95, 0.7), [.volume]),
        ((0.95, 0.7), (0.75, 0.3), []),
        ((0.50, 0.5), (0.20, 0.5), []),
    ])
    func eachMovementRunsItsOwnAction(
        from: (Double, Double), to: (Double, Double), expected: [Action.Kind]
    ) {
        let engine = GestureEngine(size: size)
        _ = engine.setZones([mediaZone()])
        #expect(actions(stroke(engine, from: from, to: to)) == expected)
    }

    @Test func aDoubleTapPlaysOrPauses() {
        let engine = GestureEngine(size: size)
        _ = engine.setZones([mediaZone()])
        let first = stroke(engine, from: (0.93, 0.5), to: (0.93, 0.5), frames: 6, at: 10)
        let second = stroke(engine, from: (0.93, 0.5), to: (0.93, 0.5), frames: 6, at: 10.15)
        #expect(actions(first) == [] && actions(second) == [.playPause])
        #expect(engine.tick(time: 12).events.isEmpty)
    }

    /// The standard volume slider lends its place, and is kept, turned off.
    @Test func itTakesThePlaceOfThePlainVolumeSlider() {
        var profile = Configuration.standard.profiles[0]
        let before = profile.zones
        let id = profile.addMediaControls(named: "Media")
        let added = profile.zones.last!
        #expect(added.id == id && profile.zones.count == before.count + 1)
        #expect(added.frame == ZoneFrame(x: 0.85, y: 0.12, width: 0.15, height: 0.7))
        var slider = before[1]
        slider.isEnabled = false
        #expect(profile.zones[1] == slider)
        #expect(profile.zones[0] == before[0] && profile.zones[2] == before[2])
        #expect(
            ZoneIssue.find(in: profile.zones, native: NativeGestures(rawValue: .max), size: size)
                .isEmpty)
    }

    @Test func gesturesOfOneZoneThatCompeteAreReportedOnce() {
        var zone = mediaZone()
        zone.gestures.append(GestureBinding(gesture: .swipeLeft, action: Action(.mute)))
        zone.gestures.append(GestureBinding(gesture: .swipeLeft, action: Action(.paste)))
        let issues = ZoneIssue.find(in: [zone], native: [], size: size)
        #expect(issues == [ZoneIssue(kind: .overlap, zone: zone.id, other: zone.id)])
    }
}
