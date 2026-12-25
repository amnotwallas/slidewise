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
        var zones = Configuration.standard.profiles[0].zones
        for index in zones.indices { zones[index].isEnabled = true }
        zones.append(
            Zone(
                frame: ZoneFrame(x: 0.4, y: 0.4, width: 0.2, height: 0.2), gesture: .click,
                action: Action(.playPause)))
        pipeline.setZones(zones, ignoresTouchesWhileTyping: false)
    }

    private func touch(_ x: Double, _ y: Double) {
        usleep(4000)
        pipeline.receive([TouchContact(id: 1, x: x, y: y, sizeInMillimeters: 8)])
    }

    private func lift() {
        usleep(4000)
        pipeline.receive([])
    }

    private func slideOnLeftEdge() {
        for step in 0...20 { touch(0.03, 0.8 - Double(step) * 0.02) }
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
}
