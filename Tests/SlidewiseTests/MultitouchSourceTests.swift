import CMultitouch
import Foundation
import SlidewiseCore
import Testing

@testable import Slidewise

/// Stands in for the private framework. Like the real one, it makes a new
/// object for each trackpad every time they are listed.
private final class FakeMultitouch: @unchecked Sendable {
    final class Device: NSObject {
        let service: UInt64
        init(service: UInt64) { self.service = service }
    }

    struct Model {
        var service: UInt64
        var width: Int32
        var height: Int32
        var isBuiltIn = false
        var isMouse = false
        var starts = true
    }

    static let builtIn = Model(service: 10, width: 12480, height: 7680, isBuiltIn: true)
    static let external = Model(service: 20, width: 15600, height: 11040)

    var connected: [Model]
    /// Every call, in order, as "register 10".
    var calls: [String] = []
    private(set) var observers = 0
    private var changed: (@Sendable () -> Void)?
    private var registered: [UInt64: (MTDeviceRef, MTFrameCallback, UnsafeMutableRawPointer?)] = [:]

    init(_ connected: [Model]) { self.connected = connected }

    var running: Set<UInt64> { Set(registered.keys) }

    func count(_ call: String) -> Int { calls.count { $0 == call } }

    /// What IOKit does when a trackpad connects or goes away.
    func change(to models: [Model]) {
        connected = models
        changed?()
    }

    func notify() { changed?() }

    /// Delivers a frame as the framework does. `y` grows upwards.
    func send(_ contacts: [(id: Int32, x: Float, y: Float)], from service: UInt64) {
        guard let (device, callback, context) = registered[service] else { return }
        let raw = contacts.map { contact in
            var raw = MTContact()
            raw.pathIndex = contact.id
            raw.state = Int32(MTContactStateTouching)
            raw.normalized.position = MTPoint(x: contact.x, y: contact.y)
            raw.majorAxis = 8
            return raw
        }
        _ = raw.withUnsafeBufferPointer {
            callback(device, $0.baseAddress, Int32(raw.count), 0, 0, context)
        }
    }

    private func service(_ device: MTDeviceRef) -> UInt64 {
        Unmanaged<Device>.fromOpaque(device).takeUnretainedValue().service
    }

    private func model(_ device: MTDeviceRef) -> Model? {
        connected.first { $0.service == service(device) }
    }

    var library: MultitouchLibrary {
        MultitouchLibrary(
            createList: { [self] in
                let devices = connected.map { Device(service: $0.service) }
                return Unmanaged.passRetained(devices as CFArray)
            },
            serviceID: { [self] in service($0) },
            isBuiltIn: { [self] in model($0)?.isBuiltIn ?? false },
            isMouse: { [self] in model($0)?.isMouse ?? false },
            surfaceSize: { [self] device, width, height in
                guard let model = model(device) else { return -1 }
                (width.pointee, height.pointee) = (model.width, model.height)
                return 0
            },
            register: { [self] device, callback, context in
                calls.append("register \(service(device))")
                registered[service(device)] = (device, callback, context)
            },
            unregister: { [self] device, _ in
                calls.append("unregister \(service(device))")
                registered[service(device)] = nil
            },
            start: { [self] device, _ in
                calls.append("start \(service(device))")
                return model(device)?.starts == true ? 0 : -1
            },
            stop: { [self] device in
                calls.append("stop \(service(device))")
                return 0
            },
            observeChanges: { [self] in
                observers += 1
                changed = $0
            })
    }
}

@Suite struct MultitouchSourceTests {
    private final class Received: @unchecked Sendable {
        var frames: [(trackpad: Trackpad.ID, contacts: [TouchContact])] = []
        var changes: [[Trackpad]] = []
        var incompatible = 0
    }

    private let received = Received()

    private func source(_ fake: FakeMultitouch) -> MultitouchSource {
        MultitouchSource(
            library: fake.library,
            onFrame: { [received] in received.frames.append(($0, $1)) },
            onChange: { [received] in received.changes.append($0) },
            onIncompatible: { [received] in received.incompatible += 1 })
    }

    private let builtIn = Trackpad(id: 10, size: TrackpadSize(width: 124.8, height: 76.8))
    private let external = Trackpad(id: 20, size: TrackpadSize(width: 156, height: 110.4))

    @Test func everyTrackpadIsStartedWithItsOwnSize() {
        let fake = FakeMultitouch([FakeMultitouch.external, FakeMultitouch.builtIn])
        // The built-in one goes first, since the editor draws it.
        #expect(source(fake).start() == [builtIn, external])
        #expect(fake.running == [10, 20])
        for call in ["register 10", "start 10", "register 20", "start 20"] {
            #expect(fake.count(call) == 1)
        }
    }

    /// The whole way from the framework to a gesture: the same movement, as a
    /// share of the surface, is a tap or not depending on the size of each one.
    @Test func framesAreMeasuredByTheSizeOfTheirTrackpad() {
        final class Events: @unchecked Sendable { var count = 0 }
        let events = Events()
        let small = FakeMultitouch.Model(service: 20, width: 5000, height: 4000)
        let fake = FakeMultitouch([FakeMultitouch.builtIn, small])
        let pipeline = InputPipeline(modifiers: { [] }) { _ in events.count += 1 }
        let source = MultitouchSource(
            library: fake.library, onFrame: { pipeline.receive($1, from: $0) },
            onChange: { pipeline.setTrackpads($0) }, onIncompatible: {})
        pipeline.setZones(
            [
                Zone(
                    frame: ZoneFrame(x: 0.4, y: 0.4, width: 0.2, height: 0.2), gesture: .tap,
                    action: Action(.nextTrack))
            ], ignoresTouchesWhileTyping: false)
        pipeline.setTrackpads(source.start())
        for (service, expected) in [(UInt64(10), 0), (20, 1)] {
            fake.send([(1, 0.5, 0.5)], from: service)
            usleep(4000)
            fake.send([(1, 0.526, 0.5)], from: service)
            usleep(4000)
            fake.send([], from: service)
            #expect(events.count == expected)
        }
    }

    @Test func framesSayWhichTrackpadTheyComeFrom() {
        let fake = FakeMultitouch([FakeMultitouch.builtIn, FakeMultitouch.external])
        let source = source(fake)
        _ = source.start()
        fake.send([(1, 0.25, 0.25)], from: 10)
        fake.send([(1, 0.75, 0.5)], from: 20)
        #expect(received.frames.map(\.trackpad) == [10, 20])
        #expect(received.frames.map { $0.contacts.map(\.x) } == [[0.25], [0.75]])
        #expect(received.frames.map { $0.contacts.map(\.y) } == [[0.75], [0.5]])
    }

    @Test func aTrackpadThatConnectsLaterIsStartedOnce() {
        let fake = FakeMultitouch([FakeMultitouch.builtIn])
        let source = source(fake)
        #expect(source.start() == [builtIn])
        fake.change(to: [FakeMultitouch.builtIn, FakeMultitouch.external])
        #expect(received.changes == [[builtIn, external]])
        for _ in 0..<3 { fake.notify() }
        #expect(source.start() == [builtIn, external])
        #expect(fake.calls == ["register 10", "start 10", "register 20", "start 20"])
        #expect(received.changes.count == 1)
        #expect(fake.observers == 1)
    }

    @Test func aTrackpadThatDisconnectsIsStopped() {
        let fake = FakeMultitouch([FakeMultitouch.builtIn, FakeMultitouch.external])
        let source = source(fake)
        _ = source.start()
        fake.change(to: [FakeMultitouch.builtIn])
        #expect(fake.running == [10])
        #expect(fake.count("unregister 20") == 1)
        #expect(fake.count("stop 20") == 1)
        #expect(fake.count("unregister 10") == 0)
        #expect(received.changes == [[builtIn]])
        // It comes back as a new service.
        var again = FakeMultitouch.external
        again.service = 21
        fake.change(to: [FakeMultitouch.builtIn, again])
        #expect(fake.running == [10, 21])
        #expect(fake.count("register 10") == 1)
    }

    @Test func aTrackpadCanConnectWhenThereWasNone() {
        let fake = FakeMultitouch([])
        let source = source(fake)
        #expect(source.start().isEmpty)
        fake.change(to: [FakeMultitouch.external])
        #expect(received.changes == [[external]])
    }

    @Test func stoppingStopsEveryTrackpadAndIgnoresChanges() {
        let fake = FakeMultitouch([FakeMultitouch.builtIn, FakeMultitouch.external])
        let source = source(fake)
        _ = source.start()
        source.stop()
        #expect(fake.running.isEmpty)
        #expect(fake.count("stop 10") == 1 && fake.count("stop 20") == 1)
        fake.notify()
        #expect(fake.running.isEmpty)
        #expect(source.start() == [builtIn, external])
    }

    @Test func aTrackpadThatDoesNotStartIsTriedAgain() {
        var asleep = FakeMultitouch.external
        asleep.starts = false
        let fake = FakeMultitouch([FakeMultitouch.builtIn, asleep])
        let source = source(fake)
        #expect(source.start() == [builtIn])
        #expect(fake.running == [10])
        fake.change(to: [FakeMultitouch.builtIn, FakeMultitouch.external])
        #expect(fake.running == [10, 20])
    }

    /// After sleep no notification follows, so the start itself tries again.
    @Test func aTrackpadThatIsNotReadyAtTheStartIsTriedAgain() async throws {
        var asleep = FakeMultitouch.external
        asleep.starts = false
        let fake = FakeMultitouch([FakeMultitouch.builtIn, asleep])
        let source = source(fake)
        #expect(source.start() == [builtIn])
        fake.connected = [FakeMultitouch.builtIn, FakeMultitouch.external]
        try await Task.sleep(for: .milliseconds(1500))
        #expect(received.changes == [[builtIn, external]])
        #expect(fake.running == [10, 20])
    }

    @Test func aMouseIsNotATrackpad() {
        let mouse = FakeMultitouch.Model(service: 30, width: 5152, height: 9056, isMouse: true)
        let fake = FakeMultitouch([mouse, FakeMultitouch.external])
        #expect(source(fake).start() == [external])
        #expect(fake.running == [20])
    }

    /// Frames that make no sense turn off that trackpad, and the capture as a
    /// whole only when no other is left.
    @Test func onlyUnreadableTrackpadsAreGivenUp() {
        let fake = FakeMultitouch([FakeMultitouch.builtIn, FakeMultitouch.external])
        let source = source(fake)
        _ = source.start()
        for _ in 0..<30 { fake.send([(1, 9, 9)], from: 20) }
        #expect(received.incompatible == 0)
        received.frames = []
        fake.send([(1, 0.5, 0.5)], from: 20)
        fake.send([(1, 0.5, 0.5)], from: 10)
        #expect(received.frames.map(\.trackpad) == [10])
        for _ in 0..<30 { fake.send([(1, 9, 9)], from: 10) }
        #expect(received.incompatible == 1)
    }
}
