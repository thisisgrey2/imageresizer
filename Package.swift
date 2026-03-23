// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "ImageResizer",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(name: "ImageResizer", targets: ["ImageResizer"])
    ],
    targets: [
        .executableTarget(
            name: "ImageResizer",
            path: "Sources/Resizer",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("UniformTypeIdentifiers"),
                .linkedFramework("ImageIO"),
                .linkedFramework("CoreGraphics")
            ]
        ),
        .testTarget(
            name: "ImageResizerTests",
            dependencies: ["ImageResizer"],
            path: "Tests/ResizerTests",
            linkerSettings: [
                .linkedFramework("ImageIO"),
                .linkedFramework("CoreGraphics")
            ]
        )
    ]
)
