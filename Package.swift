// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "PixelPet",
    platforms: [
        // Raised from .v13 for NSView.displayLink — see docs/adr/0002.
        .macOS(.v14)
    ],
    products: [
        .executable(name: "PixelPet", targets: ["PixelPet"]),
        .library(name: "PixelPetKit", targets: ["PixelPetKit"])
    ],
    targets: [
        // Testable core. Must not import AppKit outside Platform/.
        .target(
            name: "PixelPetKit",
            path: "Sources/PixelPetKit"
        ),
        // Thin app shell: AppKit, lifecycle, windows, menus.
        .executableTarget(
            name: "PixelPet",
            dependencies: ["PixelPetKit"],
            path: "Sources/PixelPet"
        ),
        // Build tool: renders the .icns from the pet's own sprites so the icon can
        // never drift from the art. A target rather than a hand-maintained
        // `swiftc` file list in build-app.sh — that list silently broke the moment
        // `PixelArtGenerator` gained a dependency, which is exactly the failure a
        // package manifest exists to prevent.
        .executableTarget(
            name: "IconGenerator",
            dependencies: ["PixelPetKit"],
            path: "Scripts/IconGenerator"
        ),
        .testTarget(
            name: "PixelPetKitTests",
            dependencies: ["PixelPetKit"],
            path: "Tests/PixelPetKitTests"
        )
    ]
)
