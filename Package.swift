// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "caps-pulse",
    platforms: [.macOS(.v12)],
    targets: [
        .executableTarget(
            name: "capspulse",
            path: "Sources/capspulse",
            linkerSettings: [
                .linkedFramework("IOKit"),
                .linkedFramework("CoreGraphics"),
            ]
        )
    ]
)
