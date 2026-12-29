import CMultitouch
import Foundation
import IOKit
import SlidewiseCore
import os

/// A connected trackpad.
struct Trackpad: Hashable, Identifiable, Sendable {
    /// Its IOKit service. A trackpad that reconnects gets another one.
    let id: UInt64
    let size: TrackpadSize
}

/// The functions of the private MultitouchSupport framework. Tests replace them.
struct MultitouchLibrary: Sendable {
    typealias CreateList = @Sendable () -> Unmanaged<CFArray>?
    typealias SurfaceSize =
        @Sendable (MTDeviceRef, UnsafeMutablePointer<Int32>, UnsafeMutablePointer<Int32>) -> Int32
    typealias Register =
        @Sendable (MTDeviceRef, MTFrameCallback, UnsafeMutableRawPointer?) -> Void

    /// Makes new objects every time, even for devices already listed.
    let createList: CreateList
    let serviceID: @Sendable (MTDeviceRef) -> UInt64?
    let isBuiltIn: @Sendable (MTDeviceRef) -> Bool
    let isMouse: @Sendable (MTDeviceRef) -> Bool
    let surfaceSize: SurfaceSize
    let register: Register
    let unregister: @Sendable (MTDeviceRef, MTFrameCallback) -> Void
    let start: @Sendable (MTDeviceRef, Int32) -> Int32
    let stop: @Sendable (MTDeviceRef) -> Int32
    /// Calls back on the main thread when a device may have come or gone.
    let observeChanges: @Sendable (@escaping @Sendable () -> Void) -> Void

    static let shared: MultitouchLibrary? = {
        typealias CreateList = @convention(c) () -> Unmanaged<CFArray>?
        typealias GetService = @convention(c) (MTDeviceRef) -> io_service_t
        typealias IsBuiltIn = @convention(c) (MTDeviceRef) -> Bool
        typealias SurfaceSize =
            @convention(c) (MTDeviceRef, UnsafeMutablePointer<Int32>, UnsafeMutablePointer<Int32>)
            -> Int32
        typealias Register =
            @convention(c) (MTDeviceRef, MTFrameCallback, UnsafeMutableRawPointer?) -> Void
        typealias Unregister = @convention(c) (MTDeviceRef, MTFrameCallback) -> Void
        typealias Start = @convention(c) (MTDeviceRef, Int32) -> Int32
        typealias Stop = @convention(c) (MTDeviceRef) -> Int32

        let path = "/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport"
        guard let handle = dlopen(path, RTLD_LAZY) else { return nil }
        func symbol<T>(_ name: String, as type: T.Type) -> T? {
            dlsym(handle, name).map { unsafeBitCast($0, to: type) }
        }
        guard let createList = symbol("MTDeviceCreateList", as: CreateList.self),
            let service = symbol("MTDeviceGetService", as: GetService.self),
            let isBuiltIn = symbol("MTDeviceIsBuiltIn", as: IsBuiltIn.self),
            let size = symbol("MTDeviceGetSensorSurfaceDimensions", as: SurfaceSize.self),
            let register = symbol("MTRegisterContactFrameCallbackWithRefcon", as: Register.self),
            let unregister = symbol("MTUnregisterContactFrameCallback", as: Unregister.self),
            let start = symbol("MTDeviceStart", as: Start.self),
            let stop = symbol("MTDeviceStop", as: Stop.self)
        else { return nil }
        return MultitouchLibrary(
            createList: { createList() },
            serviceID: { device in
                var id: UInt64 = 0
                let result = IORegistryEntryGetRegistryEntryID(service(device), &id)
                return result == KERN_SUCCESS ? id : nil
            },
            isBuiltIn: { isBuiltIn($0) },
            isMouse: { device in
                let type = IORegistryEntryCreateCFProperty(
                    service(device), "HIDPointerAccelerationType" as CFString, nil, 0)
                return type?.takeRetainedValue() as? String == "HIDMouseAcceleration"
            },
            surfaceSize: { size($0, $1, $2) },
            register: { register($0, $1, $2) },
            unregister: { unregister($0, $1) },
            start: { start($0, $1) },
            stop: { stop($0) },
            observeChanges: observeServices)
    }()

    /// Watches the services of multitouch devices for the rest of the process.
    @Sendable private static func observeServices(_ handler: @escaping @Sendable () -> Void) {
        final class Box {
            let handler: @Sendable () -> Void
            init(_ handler: @escaping @Sendable () -> Void) { self.handler = handler }
        }
        guard let port = IONotificationPortCreate(kIOMainPortDefault) else { return }
        IONotificationPortSetDispatchQueue(port, .main)
        let context = Unmanaged.passRetained(Box(handler)).toOpaque()
        let callback: IOServiceMatchingCallback = { context, services in
            MultitouchLibrary.drain(services)
            guard let context else { return }
            let handler = Unmanaged<Box>.fromOpaque(context).takeUnretainedValue().handler
            handler()
            // A trackpad may not be ready to start the moment it appears.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: handler)
        }
        for event in [kIOFirstMatchNotification, kIOTerminatedNotification] {
            var services: io_iterator_t = 0
            let result = IOServiceAddMatchingNotification(
                port, event, IOServiceMatching("AppleMultitouchDevice"), callback, context,
                &services)
            guard result == KERN_SUCCESS else {
                log.error("Trackpads cannot be watched: \(result)")
                continue
            }
            // Nothing is notified until the current ones have been read.
            drain(services)
        }
    }

    private static func drain(_ services: io_iterator_t) {
        while case let service = IOIteratorNext(services), service != 0 {
            IOObjectRelease(service)
        }
    }
}

/// Receives contact frames from every connected trackpad.
///
/// This is the only file that knows about the private MultitouchSupport
/// framework. Every symbol is resolved at runtime; if any is missing, or if
/// frames stop making sense, the source reports itself as unavailable and the
/// rest of the app keeps working.
///
/// Used from the main thread, except for the frames.
final class MultitouchSource: @unchecked Sendable {
    typealias FrameHandler = @Sendable (Trackpad.ID, [TouchContact]) -> Void

    /// What the framework's callback needs to know about its trackpad.
    private final class Registration {
        let source: MultitouchSource
        let device: MTDeviceRef
        let trackpad: Trackpad
        let isBuiltIn: Bool
        // Only touched by the framework's callback thread.
        var invalidFrames = 0
        var hasReceivedContact = false

        init(source: MultitouchSource, device: MTDeviceRef, trackpad: Trackpad, isBuiltIn: Bool) {
            self.source = source
            self.device = device
            self.trackpad = trackpad
            self.isBuiltIn = isBuiltIn
        }
    }

    /// Consecutive nonsensical frames after which the layout is not trusted.
    private static let invalidFrameLimit = 20

    private let library: MultitouchLibrary?
    private let onFrame: FrameHandler
    private let onChange: @Sendable ([Trackpad]) -> Void
    private let onIncompatible: @Sendable () -> Void
    private var registrations: [Trackpad.ID: Registration] = [:]
    private var isRunning = false
    private var isObserving = false
    /// The trackpads whose frames make sense.
    private let readable = OSAllocatedUnfairLock(initialState: Set<Trackpad.ID>())

    /// `onChange` receives the trackpads when one connects or disconnects.
    init(
        library: MultitouchLibrary? = .shared, onFrame: @escaping FrameHandler,
        onChange: @escaping @Sendable ([Trackpad]) -> Void,
        onIncompatible: @escaping @Sendable () -> Void
    ) {
        self.library = library
        self.onFrame = onFrame
        self.onChange = onChange
        self.onIncompatible = onIncompatible
    }

    /// Starts every trackpad and those that connect later. Returns the ones
    /// there are now, the built-in one first.
    func start() -> [Trackpad] {
        guard let library else { return [] }
        isRunning = true
        if !isObserving {
            isObserving = true
            library.observeChanges { [weak self] in self?.devicesChanged() }
        }
        if !scan(library) {
            // Nothing is notified when one is only slow to wake.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                self?.devicesChanged()
            }
        }
        return trackpads
    }

    func stop() {
        isRunning = false
        guard let library else { return }
        for id in registrations.keys { remove(id, library) }
    }

    private var trackpads: [Trackpad] {
        registrations.values
            .sorted { ($0.isBuiltIn ? 0 : 1, $0.trackpad.id) < ($1.isBuiltIn ? 0 : 1, $1.trackpad.id) }
            .map(\.trackpad)
    }

    private func devicesChanged() {
        guard isRunning, let library else { return }
        let before = trackpads
        scan(library)
        let after = trackpads
        guard after != before else { return }
        log.notice("Trackpads connected: \(after.count)")
        onChange(after)
    }

    /// Registers the devices that are new and drops the ones that are gone.
    /// Returns whether all of them started.
    @discardableResult
    private func scan(_ library: MultitouchLibrary) -> Bool {
        guard let list = library.createList()?.takeRetainedValue() else { return true }
        let devices = (0..<CFArrayGetCount(list)).compactMap { index -> (UInt64, MTDeviceRef)? in
            guard let pointer = CFArrayGetValueAtIndex(list, index) else { return nil }
            let device = MTDeviceRef(mutating: pointer)
            return library.serviceID(device).map { ($0, device) }
        }
        let connected = Set(devices.map(\.0))
        for id in registrations.keys where !connected.contains(id) { remove(id, library) }
        var haveAllStarted = true
        for (id, device) in devices where registrations[id] == nil && !library.isMouse(device) {
            if !add(id, device, library) { haveAllStarted = false }
        }
        return haveAllStarted
    }

    private func add(_ id: UInt64, _ device: MTDeviceRef, _ library: MultitouchLibrary) -> Bool {
        let registration = Registration(
            source: self, device: device,
            trackpad: Trackpad(id: id, size: Self.size(of: device, library)),
            isBuiltIn: library.isBuiltIn(device))
        // Neither is ever released, on purpose: the framework may deliver a last
        // frame while a device is being stopped.
        _ = Unmanaged<CFTypeRef>.fromOpaque(device).retain()
        let context = Unmanaged.passRetained(registration).toOpaque()

        readable.withLock { _ = $0.insert(id) }
        library.register(device, Self.callback, context)
        guard library.start(device, 0) == 0 else {
            log.error("A trackpad did not start")
            library.unregister(device, Self.callback)
            readable.withLock { _ = $0.remove(id) }
            return false
        }
        registrations[id] = registration
        let size = registration.trackpad.size
        log.notice("Trackpad ready: \(size.width) x \(size.height) mm")
        return true
    }

    private func remove(_ id: Trackpad.ID, _ library: MultitouchLibrary) {
        guard let registration = registrations.removeValue(forKey: id) else { return }
        library.unregister(registration.device, Self.callback)
        _ = library.stop(registration.device)
        readable.withLock { _ = $0.remove(id) }
    }

    private static func size(of device: MTDeviceRef, _ library: MultitouchLibrary) -> TrackpadSize {
        var width: Int32 = 0
        var height: Int32 = 0
        guard library.surfaceSize(device, &width, &height) == 0, width > 1000, height > 1000 else {
            return .fallback
        }
        return TrackpadSize(width: Double(width) / 100, height: Double(height) / 100)
    }

    private static let callback: MTFrameCallback = { _, contacts, count, _, _, context in
        guard let context else { return 0 }
        let registration = Unmanaged<Registration>.fromOpaque(context).takeUnretainedValue()
        registration.source.receive(contacts, count: Int(count), from: registration)
        return 0
    }

    private func receive(
        _ contacts: UnsafePointer<MTContact>?, count: Int, from registration: Registration
    ) {
        guard registration.invalidFrames < Self.invalidFrameLimit else { return }
        let id = registration.trackpad.id
        let frame = UnsafeBufferPointer(start: contacts, count: contacts == nil ? 0 : count)
        guard (0...32).contains(count), frame.allSatisfy(Self.isPlausible) else {
            registration.invalidFrames += 1
            // An empty frame ends any gesture in progress.
            onFrame(id, [])
            if registration.invalidFrames == Self.invalidFrameLimit { giveUp(on: id) }
            return
        }
        registration.invalidFrames = 0
        if !registration.hasReceivedContact, count > 0 {
            registration.hasReceivedContact = true
            let size = registration.trackpad.size
            log.notice("Receiving contacts from the \(size.width) x \(size.height) mm trackpad")
        }
        onFrame(
            id,
            frame.filter {
                $0.state == Int32(MTContactStateMakeTouch) || $0.state == Int32(MTContactStateTouching)
            }.map {
                TouchContact(
                    id: $0.pathIndex,
                    x: Double($0.normalized.position.x),
                    y: 1 - Double($0.normalized.position.y),
                    sizeInMillimeters: Double($0.majorAxis))
            })
    }

    /// The others keep working.
    private func giveUp(on id: Trackpad.ID) {
        log.error("The frames of a trackpad are not readable")
        let isLast = readable.withLock { $0.remove(id) != nil && $0.isEmpty }
        if isLast { onIncompatible() }
    }

    private static func isPlausible(_ contact: MTContact) -> Bool {
        let position = contact.normalized.position
        return (-0.5...1.5).contains(position.x) && (-0.5...1.5).contains(position.y)
            && (0...Int32(MTContactStateMax)).contains(contact.state)
            && (0...200).contains(contact.majorAxis)
    }
}
