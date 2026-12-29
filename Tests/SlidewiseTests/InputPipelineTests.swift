import CoreGraphics
import Foundation
import SlidewiseCore
import Testing

@testable import Slidewise

/// Feeds contacts and native events by hand. No event tap is installed, so
/// these tests need no permission and never affect real input.
@Suite(.serialized) struct InputPipelineTests {
    private final class Recorder: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: [GestureEvent] = []
        var events: [GestureEvent] { lock.withLock { stored } }
        func add(_ event: GestureEvent) { lock.withLock { stored.append(event) } }
    }

    private let recorder = Recorder()
    private let pipeline: InputPipeline

    init() {
        pipeline = InputPipeline(modifiers: { [] }) { [recorder] in recorder.add($0) }
        pipeline.setTrackpads([Trackpad(id: 1, size: .fallback)])
        var zones = Configuration.standard.profiles[0].zones
        for index in zones.indices { zones[index].isEnabled = true }
        zones.append(
            Zone(
                frame: ZoneFrame(x: 0.4, y: 0.4, width: 0.2, height: 0.2), gesture: .click,
                action: Action(.playPause)))
        pipeline.setZones(zones, ignoresTouchesWhileTyping: false)
    }

    private func touch(_ x: Double, _ y: Double, on trackpad: Trackpad.ID = 1) {
        usleep(4000)
        pipeline.receive([TouchContact(id: 1, x: x, y: y, sizeInMillimeters: 8)], from: trackpad)
    }

    private func lift(on trackpad: Trackpad.ID = 1) {
        usleep(4000)
        pipeline.receive([], from: trackpad)
    }

    private func slideOnLeftEdge(on trackpad: Trackpad.ID = 1) {
        for step in 0...20 { touch(0.03, 0.8 - Double(step) * 0.02, on: trackpad) }
    }

    private func connectBothTrackpads() {
        pipeline.setTrackpads([
            Trackpad(id: 1, size: .fallback),
            Trackpad(id: 2, size: TrackpadSize(width: 156, height: 110.4)),
        ])
    }

    private var slidesBegan: Int {
        recorder.events.count { if case .slideBegan = $0 { true } else { false } }
    }

    private var slidesEnded: Int {
        recorder.events.count { if case .slideEnded = $0 { true } else { false } }
    }

    private func mouse(_ type: CGEventType, _ button: CGMouseButton = .left) throws -> CGEvent {
        let event = try #require(
            CGEvent(
                mouseEventSource: nil, mouseType: type, mouseCursorPosition: .zero,
                mouseButton: button))
        event.flags = []
        return event
    }

    /// The type that would be delivered, or `nil` if the event is withheld.
    private func deliver(_ type: CGEventType, _ button: CGMouseButton = .left) throws
        -> CGEventType?
    {
        pipeline.handle(type, try mouse(type, button))?.type
    }

    @Test func thePointerIsHeldOnlyDuringASlide() throws {
        #expect(try deliver(.mouseMoved) == .mouseMoved)
        touch(0.03, 0.8)
        #expect(try deliver(.mouseMoved) == .mouseMoved)
        slideOnLeftEdge()
        #expect(try deliver(.mouseMoved) == nil)
        lift()
        #expect(try deliver(.mouseMoved) == .mouseMoved)
        #expect(recorder.events.contains { if case .slideStepped = $0 { true } else { false } })
    }

    @Test func thePointerIsReleasedWhenContactsStopArriving() throws {
        slideOnLeftEdge()
        #expect(try deliver(.mouseMoved) == nil)
        usleep(350_000)
        #expect(try deliver(.mouseMoved) == .mouseMoved)
    }

    @Test func resettingReleasesThePointer() throws {
        slideOnLeftEdge()
        pipeline.reset()
        #expect(try deliver(.mouseMoved) == .mouseMoved)
    }

    @Test func anInterruptedTapReleasesThePointer() throws {
        slideOnLeftEdge()
        pipeline.tapWasInterrupted()
        #expect(try deliver(.mouseMoved) == .mouseMoved)
    }

    @Test func theCenterIsUntouched() throws {
        for step in 0...20 { touch(0.3 + Double(step) * 0.01, 0.5 - Double(step) * 0.01) }
        #expect(try deliver(.mouseMoved) == .mouseMoved)
        let scroll = try #require(
            CGEvent(
                scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: 7, wheel2: 0,
                wheel3: 0))
        let result = try #require(pipeline.handle(.scrollWheel, scroll))
        #expect(result.getIntegerValueField(.scrollWheelEventPointDeltaAxis1) == 7)
        #expect(recorder.events.isEmpty)
    }

    @Test func aRewrittenClickIsRewrittenUntilItsRelease() throws {
        touch(0.8, 0.95)
        #expect(try deliver(.leftMouseDown) == .rightMouseDown)
        #expect(try deliver(.leftMouseDragged) == .rightMouseDragged)
        // Zones changing halfway must not leave a button pressed.
        pipeline.setZones([], ignoresTouchesWhileTyping: false)
        #expect(try deliver(.leftMouseUp) == .rightMouseUp)
        #expect(try deliver(.leftMouseDown) == .leftMouseDown)
        #expect(try deliver(.leftMouseUp) == .leftMouseUp)
    }

    @Test func aMatchingButtonIsDeliveredUnchanged() throws {
        touch(0.2, 0.95)
        #expect(try deliver(.leftMouseDown) == .leftMouseDown)
        #expect(try deliver(.leftMouseUp) == .leftMouseUp)
    }

    @Test func aClickWithAnotherActionIsWithheldAsAPair() throws {
        touch(0.5, 0.5)
        #expect(try deliver(.leftMouseDown) == nil)
        #expect(try deliver(.leftMouseUp) == nil)
        #expect(recorder.events.count == 1)
        lift()
        #expect(try deliver(.leftMouseDown) == .leftMouseDown)
    }

    @Test func ourOwnEventsAreIgnored() throws {
        touch(0.8, 0.95)
        let event = try mouse(.leftMouseDown)
        event.setIntegerValueField(.eventSourceUserData, value: EventPoster.signature)
        #expect(pipeline.handle(.leftMouseDown, event)?.type == .leftMouseDown)
    }

    @Test func testModeReportsWithoutPerformingOrChangingInput() throws {
        let observed = Recorder()
        pipeline.setObserver { $0.events.forEach(observed.add) }
        slideOnLeftEdge()
        #expect(try deliver(.mouseMoved) == .mouseMoved)
        lift()
        touch(0.8, 0.95)
        #expect(try deliver(.leftMouseDown) == .leftMouseDown)
        #expect(try deliver(.leftMouseUp) == .leftMouseUp)
        #expect(recorder.events.isEmpty)
        #expect(observed.events.contains { if case .slideBegan = $0 { true } else { false } })
        #expect(observed.events.contains { if case .triggered = $0 { true } else { false } })
    }

    @Test func oneSwipeInASharedZoneRunsOneActionOnce() {
        var profile = Profile(name: "Global", bundleIdentifier: nil, zones: [])
        _ = profile.addMediaControls(named: "Media")
        pipeline.setZones(profile.zones, ignoresTouchesWhileTyping: false)
        for step in 0...20 { touch(0.96 - Double(step) * 0.015, 0.5) }
        lift()
        usleep(400_000)
        #expect(recorder.events.count == 1)
        guard case .triggered(let trigger)? = recorder.events.first else {
            Issue.record("expected one swipe")
            return
        }
        #expect(trigger.binding.action.kind == .previousTrack)
    }

    /// While the radial menu is open, the trackpad only moves the pointer.
    @Test func nothingIsRecognizedWhileSuspended() throws {
        pipeline.setSuspended(true)
        slideOnLeftEdge()
        lift()
        touch(0.5, 0.5)
        #expect(try deliver(.leftMouseDown) == .leftMouseDown)
        #expect(try deliver(.leftMouseUp) == .leftMouseUp)
        lift()
        #expect(recorder.events.isEmpty)
        pipeline.setSuspended(false)
        slideOnLeftEdge()
        #expect(!recorder.events.isEmpty)
    }

    /// The tap is off between the two touches, which must not end the gesture.
    @Test func aDoubleTapInACornerIsRecognized() {
        pipeline.setZones(
            [
                Zone(
                    frame: ZoneFrame(x: 0.836, y: 0, width: 0.164, height: 0.135),
                    gesture: .doubleTap, action: Action(.nextTrack))
            ], ignoresTouchesWhileTyping: false)
        for _ in 0..<2 {
            for _ in 0..<8 { touch(0.93, 0.06) }
            lift()
            usleep(60_000)
        }
        #expect(recorder.events.count == 1)
    }

    // MARK: Two trackpads

    /// Both use the same contact number. Merged, the finger would jump between
    /// the trackpads and nothing would be recognized.
    @Test func contactsFromTwoTrackpadsStaySeparate() throws {
        connectBothTrackpads()
        for step in 0...20 {
            touch(0.5, 0.5, on: 1)
            touch(0.03, 0.8 - Double(step) * 0.02, on: 2)
        }
        #expect(slidesBegan == 1)
        #expect(slidesEnded == 0)
        #expect(try deliver(.mouseMoved) == nil)
        // The finger resting on the other one does not end the slide.
        lift(on: 1)
        #expect(slidesEnded == 0)
        lift(on: 2)
        #expect(slidesEnded == 1)
        #expect(try deliver(.mouseMoved) == .mouseMoved)
    }

    @Test func bothTrackpadsCanSlideAtOnce() {
        connectBothTrackpads()
        for step in 0...20 {
            touch(0.03, 0.8 - Double(step) * 0.02, on: 1)
            touch(0.03, 0.8 - Double(step) * 0.02, on: 2)
        }
        lift(on: 1)
        lift(on: 2)
        #expect(slidesBegan == 2)
        #expect(slidesEnded == 2)
    }

    /// 2.6 % of the width is 3.2 mm on the built-in trackpad, too far for a
    /// tap, and the same share of a narrower one is within it.
    @Test func movementIsMeasuredOnTheTrackpadItHappensOn() {
        pipeline.setTrackpads([
            Trackpad(id: 1, size: .fallback),
            Trackpad(id: 2, size: TrackpadSize(width: 50, height: 40)),
        ])
        pipeline.setZones(
            [
                Zone(
                    frame: ZoneFrame(x: 0.4, y: 0.4, width: 0.2, height: 0.2), gesture: .tap,
                    action: Action(.nextTrack))
            ], ignoresTouchesWhileTyping: false)
        for trackpad: Trackpad.ID in [1, 2] {
            touch(0.5, 0.5, on: trackpad)
            touch(0.526, 0.5, on: trackpad)
            lift(on: trackpad)
            #expect(recorder.events.count == (trackpad == 1 ? 0 : 1))
        }
    }

    /// Losing a trackpad halfway must not leave the pointer held.
    @Test func disconnectingATrackpadEndsOnlyItsGesture() throws {
        connectBothTrackpads()
        slideOnLeftEdge(on: 2)
        #expect(try deliver(.mouseMoved) == nil)
        pipeline.setTrackpads([Trackpad(id: 1, size: .fallback)])
        #expect(slidesEnded == 1)
        #expect(try deliver(.mouseMoved) == .mouseMoved)
        // A last frame may still arrive from it.
        slideOnLeftEdge(on: 2)
        #expect(slidesBegan == 1)
    }

    @Test func connectingATrackpadKeepsTheGestureOnTheOther() throws {
        slideOnLeftEdge()
        connectBothTrackpads()
        #expect(slidesEnded == 0)
        #expect(try deliver(.mouseMoved) == nil)
    }

    /// The zones set before a trackpad connected apply to it as well.
    @Test func aClickBelongsToTheLastTrackpadTouched() throws {
        connectBothTrackpads()
        touch(0.3, 0.3, on: 1)
        touch(0.8, 0.95, on: 2)
        touch(0.3, 0.3, on: 1)
        #expect(try deliver(.leftMouseDown) == .rightMouseDown)
        #expect(try deliver(.leftMouseUp) == .rightMouseUp)
        lift(on: 2)
        #expect(try deliver(.leftMouseDown) == .leftMouseDown)
        #expect(try deliver(.leftMouseUp) == .leftMouseUp)
    }

    /// With Tap to Click the button arrives after the lift. The finger resting
    /// in a click zone of the other trackpad must not take it.
    @Test func aTapToClickBelongsToTheTrackpadJustLifted() throws {
        connectBothTrackpads()
        touch(0.8, 0.95, on: 1)
        touch(0.3, 0.3, on: 2)
        touch(0.8, 0.95, on: 1)
        lift(on: 2)
        #expect(try deliver(.leftMouseDown) == .leftMouseDown)
        #expect(try deliver(.leftMouseUp) == .leftMouseUp)
        usleep(400_000)
        #expect(try deliver(.leftMouseDown) == .rightMouseDown)
        #expect(try deliver(.leftMouseUp) == .rightMouseUp)
    }

    @Test func testModeShowsOneTrackpadAtATime() {
        final class Shown: @unchecked Sendable {
            let lock = NSLock()
            var x: [Double] = []
        }
        let shown = Shown()
        connectBothTrackpads()
        pipeline.setObserver { snapshot in
            shown.lock.withLock { shown.x += (snapshot.contacts ?? []).map(\.x) }
        }
        touch(0.3, 0.3, on: 1)
        touch(0.7, 0.3, on: 2)
        touch(0.3, 0.3, on: 1)
        touch(0.7, 0.3, on: 2)
        #expect(shown.lock.withLock { shown.x } == [0.3, 0.7, 0.7])
    }
}
