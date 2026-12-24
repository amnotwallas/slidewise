// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "PadKeys",
    defaultLocalization: "en",
    platforms: [.macOS(.v14)],
    targets: [
        // C interface of the Rust engine. Run `scripts/build-engine.sh` first.
        .target(
            name: "CPadKeysEngine",
            linkerSettings: [
                .unsafeFlags(["-L\(Context.packageDirectory)/engine/target/release"]),
                .linkedLibrary("padkeys_engine"),
            ]
        ),
        // Data layouts of the private MultitouchSupport framework. Nothing is linked.
        .target(name: "CMultitouch"),
        .target(name: "PadKeysCore", dependencies: ["CPadKeysEngine"]),
        .executableTarget(name: "PadKeys", dependencies: ["PadKeysCore", "CMultitouch"]),
        .testTarget(name: "PadKeysCoreTests", dependencies: ["PadKeysCore"]),
        .testTarget(name: "PadKeysTests", dependencies: ["PadKeys"]),
    ]
)
