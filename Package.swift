// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Slidewise",
    defaultLocalization: "en",
    platforms: [.macOS(.v14)],
    targets: [
        // C interface of the Rust engine. Run `scripts/build-engine.sh` first.
        .target(
            name: "CSlidewiseEngine",
            linkerSettings: [
                .unsafeFlags(["-L\(Context.packageDirectory)/engine/target/release"]),
                .linkedLibrary("slidewise_engine"),
            ]
        ),
        // Data layouts of the private MultitouchSupport framework. Nothing is linked.
        .target(name: "CMultitouch"),
        .target(name: "SlidewiseCore", dependencies: ["CSlidewiseEngine"]),
        .executableTarget(name: "Slidewise", dependencies: ["SlidewiseCore", "CMultitouch"]),
        .testTarget(name: "SlidewiseCoreTests", dependencies: ["SlidewiseCore"]),
        .testTarget(name: "SlidewiseTests", dependencies: ["Slidewise"]),
    ]
)
