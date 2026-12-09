// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "DisplayLite",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(name: "DisplayLite", targets: ["DisplayLite"])
    ],
    targets: [
        .executableTarget(
            name: "DisplayLite",
            path: "Sources/DisplayLite",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("IOKit"),
                .linkedFramework("Carbon"),
                .linkedFramework("QuartzCore"),
                .linkedFramework("Metal")
            ]
        )
    ]
)
