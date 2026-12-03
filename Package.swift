// swift-tools-version:6.2
import PackageDescription

let package = Package(
    name: "NotchApp",
    platforms: [.macOS("14.2")],
    dependencies: [
        // Tells the voices on the other side of a call apart (speaker diarization), on this Mac.
        // Apache-2.0. No traits: without its text-normalisation engine, which only text-to-speech uses.
        .package(url: "https://github.com/FluidInference/FluidAudio.git", exact: "0.17.7", traits: []),
        // The drop-down terminal's emulator: a shell in a real pseudo-terminal, drawn natively. MIT.
        .package(url: "https://github.com/migueldeicaza/SwiftTerm.git", exact: "1.11.2"),
        // What the Mac and iPhone apps share: the synced things and the iCloud sync engine.
        .package(path: "Packages/NotchSync"),
    ],
    targets: [
        .executableTarget(
            name: "NotchApp",
            dependencies: ["NotchKit", .product(name: "FluidAudio", package: "FluidAudio"),
                           .product(name: "SwiftTerm", package: "SwiftTerm"),
                           .product(name: "NotchSync", package: "NotchSync"),
                           .product(name: "NotchDesign", package: "NotchSync")],
            path: "Sources/NotchApp",
            swiftSettings: [
                .unsafeFlags(["-Onone"], .when(configuration: .debug)),
                // Constant values the App Intents metadata is read from (build.sh), as Xcode asks for them.
                .unsafeFlags(["-emit-const-values", "-Xfrontend", "-const-gather-protocols-file",
                              "-Xfrontend", "\(Context.packageDirectory)/Resources/appintents-protocols.json"]),
            ],
            linkerSettings: [.linkedLibrary("IOReport")]
        ),
        // The `notch` command, shipped inside the app (Contents/MacOS/notch).
        .executableTarget(name: "notch", path: "Sources/notch"),
        // Logic with no UI or system state (matching names, cleaning links): kept apart so it's tested.
        .target(name: "NotchKit", swiftSettings: [.swiftLanguageMode(.v6)]),
        .testTarget(name: "NotchKitTests", dependencies: ["NotchKit"], swiftSettings: [.swiftLanguageMode(.v6)]),
        // The app's own logic that sits beside its UI (Home's tiler, the cable decoder…), tested in place.
        .testTarget(name: "NotchAppTests", dependencies: ["NotchApp"]),
    ],
    swiftLanguageModes: [.v5]
)
