// swift-tools-version:6.2
import PackageDescription

// What NotchApp on the Mac and on iPhone share: the things that sync, how they're written to
// iCloud (end-to-end encrypted fields in the private database), and the sync engine around them.
let package = Package(
    name: "NotchSync",
    platforms: [.macOS("14.2"), .iOS("26.0")],
    products: [.library(name: "NotchSync", targets: ["NotchSync"]),
               // Drawing both apps share (the Duo).
               .library(name: "NotchDesign", targets: ["NotchDesign"])],
    targets: [
        .target(name: "NotchSync", swiftSettings: [.swiftLanguageMode(.v6)]),
        .target(name: "NotchDesign", dependencies: ["NotchSync"], swiftSettings: [.swiftLanguageMode(.v6)]),
        .testTarget(name: "NotchSyncTests", dependencies: ["NotchSync"], swiftSettings: [.swiftLanguageMode(.v6)]),
    ]
)
