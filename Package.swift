// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Lindero",
    defaultLocalization: "en",
    platforms: [.macOS(.v14)],
    targets: [
        // C interface of the Rust engine. Run `scripts/build-engine.sh` first.
        .target(
            name: "CLinderoEngine",
            linkerSettings: [
                .unsafeFlags(["-L\(Context.packageDirectory)/engine/target/release"]),
                .linkedLibrary("lindero_engine"),
            ]
        ),
        // Data layouts of the private MultitouchSupport framework. Nothing is linked.
        .target(name: "CMultitouch"),
        .target(name: "LinderoCore", dependencies: ["CLinderoEngine"]),
        .executableTarget(name: "Lindero", dependencies: ["LinderoCore", "CMultitouch"]),
        .testTarget(name: "LinderoCoreTests", dependencies: ["LinderoCore"]),
        .testTarget(name: "LinderoTests", dependencies: ["Lindero"]),
    ]
)
