import Testing

@testable import SlidewiseCore

private let size = TrackpadSize.fallback

/// A strip along the top edge, 9 mm tall.
private let strip = ZoneFrame(
    x: 10 / size.width, y: 0, width: 100 / size.width, height: 9 / size.height)

@Suite struct GestureRoomTests {
    @Test func theTopEdgeLimitsWhatGoesUp() {
        func fit(_ gesture: Gesture) -> GestureRoom.Fit {
            GestureRoom(of: gesture, in: strip, size: size).fit
        }
        #expect(fit(.swipeDown) == .fits)
        #expect(fit(.swipeUp) == .none)
        #expect(fit(.slideVertical) == .onlyForward)
        #expect(fit(.slideHorizontal) == .fits)
        #expect(fit(.doubleTap) == .fits)
    }

    @Test func anActionDroppedThereDoesNotGetAGestureWithoutRoom() {
        let zone = Zone(frame: strip, gesture: .doubleTap, action: Action(.playPause))
        let placement = Placement.drop(
            Action(.volumeUp), x: 0.5, y: 0.05, zones: [zone], trackpad: size)
        guard case .addGesture(let binding, _) = placement else {
            Issue.record("\(placement)")
            return
        }
        #expect(binding.gesture != .swipeUp)
        #expect(GestureRoom(binding, in: strip, size: size).fit != .none)
    }

    @Test func zonesWithoutRoomAreReported() {
        let slider = Zone(frame: strip, gesture: .slideVertical, action: Action(.volume))
        let issues = ZoneIssue.find(in: [slider], native: [], size: size)
        #expect(issues.map(\.kind) == [.onlyForward])
        #expect(issues.first?.gesture == .slideVertical)
    }

    @Test func theStandardZonesHaveRoom() {
        let zones = Configuration.standard.profiles[0].zones.map { zone in
            var zone = zone
            zone.isEnabled = true
            return zone
        }
        let outOfRoom = ZoneIssue.find(in: zones, native: [], size: size).filter {
            [.noRoom, .onlyForward, .onlyBackward].contains($0.kind)
        }
        #expect(outOfRoom.isEmpty)
    }
}
