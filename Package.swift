// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Wingman",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "Wingman",
            path: "Sources/Wingman",
            swiftSettings: [.unsafeFlags(["-Osize"], .when(configuration: .release))],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("Carbon"),
                .linkedFramework("ServiceManagement"),
            ]
        )
    ]
)
