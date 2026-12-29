import AudioToolbox
import CoreAudio
import CoreGraphics
import Foundation

/// Output volume through CoreAudio. Needs no permission.
enum SystemVolume {
    private static func address(
        _ selector: AudioObjectPropertySelector,
        _ scope: AudioObjectPropertyScope = kAudioDevicePropertyScopeOutput
    ) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    private static func read<T>(
        _ object: AudioObjectID, _ address: AudioObjectPropertyAddress, _ initial: T
    ) -> T? {
        var address = address
        var value = initial
        var size = UInt32(MemoryLayout<T>.size)
        let status = withUnsafeMutablePointer(to: &value) {
            AudioObjectGetPropertyData(object, &address, 0, nil, &size, $0)
        }
        return status == noErr ? value : nil
    }

    private static func write<T>(
        _ object: AudioObjectID, _ address: AudioObjectPropertyAddress, _ value: T
    ) -> Bool {
        var address = address
        var value = value
        return withUnsafePointer(to: &value) {
            AudioObjectSetPropertyData(
                object, &address, 0, nil, UInt32(MemoryLayout<T>.size), $0) == noErr
        }
    }

    static var output: AudioObjectID? {
        let device = read(
            AudioObjectID(kAudioObjectSystemObject),
            address(kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal),
            AudioObjectID(0))
        return device == 0 ? nil : device
    }

    private static let level = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume)
    private static let muted = address(kAudioDevicePropertyMute)

    static var current: Float? { output.flatMap { read($0, level, Float(0)) } }

    /// Returns the new level, or `nil` if the output has no software volume.
    static func adjust(by delta: Float) -> Float? {
        guard let value = current else { return nil }
        let target = min(max(value + delta, 0), 1)
        return set(target) ? target : nil
    }

    /// Unless it is lowered, it also unmutes. Takes tens of milliseconds with some outputs.
    static func set(_ target: Float) -> Bool {
        guard let output, let value = read(output, level, Float(0)),
            write(output, level, target)
        else { return false }
        if target >= value, read(output, muted, UInt32(0)) == 1 {
            _ = write(output, muted, UInt32(0))
        }
        return true
    }

    /// Returns whether the output is now muted, or `nil` if it cannot be.
    static func toggleMute() -> Bool? {
        guard let output, let value = read(output, muted, UInt32(0)) else { return nil }
        return write(output, muted, UInt32(value == 0 ? 1 : 0)) ? value == 0 : nil
    }
}

/// Built-in display brightness through the private DisplayServices framework,
/// resolved at runtime. Needs no permission.
enum DisplayBrightness {
    private typealias Get =
        @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias Set = @convention(c) (CGDirectDisplayID, Float) -> Int32

    private static let functions: (get: Get, set: Set)? = {
        let path = "/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices"
        guard let handle = dlopen(path, RTLD_LAZY),
            let get = dlsym(handle, "DisplayServicesGetBrightness"),
            let set = dlsym(handle, "DisplayServicesSetBrightness")
        else { return nil }
        return (unsafeBitCast(get, to: Get.self), unsafeBitCast(set, to: Set.self))
    }()

    private static var displays: [CGDirectDisplayID] {
        var displays = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(16, &displays, &count) == .success else { return [] }
        return Array(displays.prefix(Int(count)))
    }

    static var builtInDisplay: CGDirectDisplayID? { displays.first { CGDisplayIsBuiltin($0) != 0 } }

    /// With several, macOS and other apps decide which one the keys change.
    static var isOnlyDisplay: Bool { displays.count == 1 && builtInDisplay != nil }

    static var current: Float? {
        guard let functions, let display = builtInDisplay else { return nil }
        var value: Float = 0
        return functions.get(display, &value) == 0 && value.isFinite ? value : nil
    }

    /// Returns the new level, or `nil` if it could not be changed.
    static func adjust(by delta: Float) -> Float? {
        guard let value = current else { return nil }
        let target = min(max(value + delta, 0), 1)
        return set(target) ? target : nil
    }

    static func set(_ target: Float) -> Bool {
        guard let functions, let display = builtInDisplay else { return false }
        return functions.set(display, target) == 0
    }
}
