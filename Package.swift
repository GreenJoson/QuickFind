// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "QuickFind",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "QuickFind", targets: ["QuickFind"])
    ],
    targets: [
        .executableTarget(
            name: "QuickFind",
            path: "Sources/QuickFind",
            linkerSettings: [
                .linkedFramework("Carbon"),
                .linkedFramework("Cocoa"),
                .linkedFramework("Quartz"),
                .linkedFramework("CoreServices"),
                .linkedFramework("ServiceManagement"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("AVKit"),
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("QuickLookThumbnailing")
            ]
        ),
        .testTarget(
            name: "QuickFindTests",
            dependencies: ["QuickFind"],
            path: "Tests/QuickFindTests"
        )
    ],
    swiftLanguageModes: [.v5]
)
