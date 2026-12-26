import Foundation
import Testing

@testable import SlidewiseCore

/// Where an action dragged from the palette ends up.
@Suite struct PlacementTests {
    private let trackpad = TrackpadSize(width: 120, height: 75)

    private func strip(_ gestures: [GestureBinding]) -> Zone {
        Zone(frame: ZoneFrame(x: 0.85, y: 0.2, width: 0.15, height: 0.6), gestures: gestures)
    }

    private func drop(_ kind: Action.Kind, x: Double, y: Double, _ zones: [Zone]) -> Placement {
        Placement.drop(Action(kind), x: x, y: y, zones: zones, trackpad: trackpad)
    }

    private func added(_ placement: Placement) -> Gesture? {
        if case .addGesture(let binding, _) = placement { return binding.gesture }
        return nil
    }

    @Test func anEmptyPlaceGetsAZoneSuitedToTheAction() {
        guard case .newZone(let button) = drop(.playPause, x: 0.5, y: 0.5, []) else {
            Issue.record("Expected a zone")
            return
        }
        #expect(button.gestures.map(\.gesture) == [.doubleTap])
        guard case .newZone(let side) = drop(.volume, x: 0.02, y: 0.5, []) else {
            Issue.record("Expected a zone")
            return
        }
        #expect(side.gestures[0].gesture == .slideVertical)
        #expect(side.frame.x == 0)
        guard case .newZone(let top) = drop(.switchTab, x: 0.5, y: 0.03, []) else {
            Issue.record("Expected a zone")
            return
        }
        #expect(top.gestures[0].gesture == .slideHorizontal)
        guard case .newZone(let click) = drop(.leftClick, x: 0.5, y: 0.5, []) else {
            Issue.record("Expected a zone")
            return
        }
        #expect(click.gestures[0].gesture == .click)
    }

    @Test func aZoneGainsTheNaturalGestureThatIsFree() {
        let volume = GestureBinding(gesture: .slideVertical, action: Action(.volume))
        let zone = strip([volume])
        #expect(added(drop(.nextTrack, x: 0.9, y: 0.5, [zone])) == .swipeRight)
        // Up and down belong to the slide, so it does not become a swipe up.
        #expect(added(drop(.volumeUp, x: 0.9, y: 0.5, [zone])) == .doubleTap)
        let tapped = strip([volume, GestureBinding(gesture: .doubleTap, action: Action(.mute))])
        #expect(added(drop(.playPause, x: 0.9, y: 0.5, [tapped])) == .swipeRight)
    }

    @Test func aSlideTakesTheOtherDirectionAndThenReplacesOne() {
        let volume = GestureBinding(gesture: .slideVertical, action: Action(.volume))
        #expect(added(drop(.brightness, x: 0.9, y: 0.5, [strip([volume])])) == .slideHorizontal)
        let both = strip([
            volume, GestureBinding(gesture: .slideHorizontal, action: Action(.switchTab)),
        ])
        #expect(
            drop(.brightness, x: 0.9, y: 0.5, [both])
                == .replaceAction(volume.id, in: both.id, with: Action(.brightness)))
    }

    @Test func theSmallerZoneWinsAndAFullOneTakesNothing() {
        let small = Zone(
            frame: ZoneFrame(x: 0.4, y: 0.4, width: 0.2, height: 0.2), gesture: .tap,
            action: Action(.mute))
        let large = Zone(
            frame: ZoneFrame(x: 0.2, y: 0.2, width: 0.6, height: 0.6), gesture: .tap,
            action: Action(.mute))
        if case .addGesture(_, let zone) = drop(.copy, x: 0.5, y: 0.5, [large, small]) {
            #expect(zone == small.id)
        } else {
            Issue.record("Expected a gesture")
        }
        let full = strip(
            (0..<Zone.maximumGestures).map { _ in
                GestureBinding(gesture: .tap, action: Action(.mute))
            })
        #expect(drop(.copy, x: 0.9, y: 0.5, [full]) == .full(full.id))
    }

    @Test func theRingReplacesAnItemOrMakesRoom() {
        func ring(_ x: Double, _ y: Double, count: Int = 4) -> RadialPlacement? {
            RadialPlacement.drop(x: x, y: y, count: count, radius: 100, itemRadius: 30)
        }
        #expect(ring(0, 100) == .replace(0))
        #expect(ring(100, 0) == .replace(1))
        #expect(ring(70, 70) == .insert(1))
        #expect(ring(-70, 70) == .insert(4))
        #expect(ring(38, 92, count: 8) == .replace(0))
        #expect(ring(0, 200) == nil)
    }
}
