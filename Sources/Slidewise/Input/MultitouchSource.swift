import CMultitouch
import Foundation
import SlidewiseCore

/// Receives contact frames from the private MultitouchSupport framework.
///
/// This is the only file that knows about that framework. Every symbol is
/// resolved at runtime; if any is missing, or if frames stop making sense, the
/// source reports itself as unavailable and the rest of the app keeps working.
final class MultitouchSource: @unchecked Sendable {
    typealias FrameHandler = @Sendable ([TouchContact]) -> Void

    private struct Library {
        typealias CreateList = @convention(c) () -> Unmanaged<CFArray>?
        typealias IsBuiltIn = @convention(c) (MTDeviceRef) -> Bool
        typealias SurfaceSize =
            @convention(c) (MTDeviceRef, UnsafeMutablePointer<Int32>, UnsafeMutablePointer<Int32>)
            -> Int32
        typealias Register =
            @convention(c) (MTDeviceRef, MTFrameCallback, UnsafeMutableRawPointer?) -> Void
        typealias Unregister = @convention(c) (MTDeviceRef, MTFrameCallback) -> Void
        typealias Start = @convention(c) (MTDeviceRef, Int32) -> Int32
        typealias Stop = @convention(c) (MTDeviceRef) -> Int32

        let createList: CreateList
        let isBuiltIn: IsBuiltIn
        let surfaceSize: SurfaceSize
        let register: Register
        let unregister: Unregister
        let start: Start
        let stop: Stop

        static let shared: Library? = {
            let path =
                "/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport"
            guard let handle = dlopen(path, RTLD_LAZY) else { return nil }
            func symbol<T>(_ name: String, as type: T.Type) -> T? {
                dlsym(handle, name).map { unsafeBitCast($0, to: type) }
            }
            guard let createList = symbol("MTDeviceCreateList", as: CreateList.self),
                let isBuiltIn = symbol("MTDeviceIsBuiltIn", as: IsBuiltIn.self),
                let size = symbol("MTDeviceGetSensorSurfaceDimensions", as: SurfaceSize.self),
                let register = symbol(
                    "MTRegisterContactFrameCallbackWithRefcon", as: Register.self),
                let unregister = symbol("MTUnregisterContactFrameCallback", as: Unregister.self),
                let start = symbol("MTDeviceStart", as: Start.self),
                let stop = symbol("MTDeviceStop", as: Stop.self)
            else { return nil }
            return Library(
                createList: createList, isBuiltIn: isBuiltIn, surfaceSize: size,
                register: register, unregister: unregister, start: start, stop: stop)
        }()
    }

    /// Consecutive nonsensical frames after which the layout is not trusted.
    private static let invalidFrameLimit = 20

    private let onFrame: FrameHandler
    private let onIncompatible: @Sendable () -> Void
    private var device: MTDeviceRef?
    // Only touched by the framework's callback thread.
    private var invalidFrames = 0
    private var hasReceivedContact = false

    init(onFrame: @escaping FrameHandler, onIncompatible: @escaping @Sendable () -> Void) {
        self.onFrame = onFrame
        self.onIncompatible = onIncompatible
    }

    /// Prefers the built-in trackpad. Returns its size, or `nil` if unavailable.
    ///
    /// The source must stay alive for the lifetime of the process, because the
    /// framework may deliver a last frame while it is being stopped.
    func start() -> TrackpadSize? {
        guard device == nil, let library = Library.shared,
            let list = library.createList()?.takeRetainedValue()
        else { return nil }

        let devices = (0..<CFArrayGetCount(list)).compactMap {
            CFArrayGetValueAtIndex(list, $0).map { UnsafeMutableRawPointer(mutating: $0) }
        }
        guard let device = devices.first(where: library.isBuiltIn) ?? devices.first else {
            return nil
        }
        // Balances the array going away. Never released on purpose: see above.
        _ = Unmanaged<CFTypeRef>.fromOpaque(device).retain()

        library.register(device, Self.callback, Unmanaged.passUnretained(self).toOpaque())
        guard library.start(device, 0) == 0 else {
            library.unregister(device, Self.callback)
            return nil
        }
        self.device = device

        var width: Int32 = 0
        var height: Int32 = 0
        guard library.surfaceSize(device, &width, &height) == 0, width > 1000, height > 1000 else {
            return .fallback
        }
        return TrackpadSize(width: Double(width) / 100, height: Double(height) / 100)
    }

    func stop() {
        guard let device, let library = Library.shared else { return }
        library.unregister(device, Self.callback)
        _ = library.stop(device)
        self.device = nil
    }

    private static let callback: MTFrameCallback = { _, contacts, count, _, _, context in
        guard let context else { return 0 }
        let source = Unmanaged<MultitouchSource>.fromOpaque(context).takeUnretainedValue()
        source.receive(contacts, count: Int(count))
        return 0
    }

    private func receive(_ contacts: UnsafePointer<MTContact>?, count: Int) {
        guard invalidFrames < Self.invalidFrameLimit else { return }
        let frame = UnsafeBufferPointer(start: contacts, count: contacts == nil ? 0 : count)
        guard (0...32).contains(count), frame.allSatisfy(Self.isPlausible) else {
            invalidFrames += 1
            if invalidFrames == Self.invalidFrameLimit { onIncompatible() }
            // An empty frame ends any gesture in progress.
            onFrame([])
            return
        }
        invalidFrames = 0
        if !hasReceivedContact, count > 0 {
            hasReceivedContact = true
            log.notice("Receiving contacts")
        }
        onFrame(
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

    private static func isPlausible(_ contact: MTContact) -> Bool {
        let position = contact.normalized.position
        return (-0.5...1.5).contains(position.x) && (-0.5...1.5).contains(position.y)
            && (0...Int32(MTContactStateMax)).contains(contact.state)
            && (0...200).contains(contact.majorAxis)
    }
}
