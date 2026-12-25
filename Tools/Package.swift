// swift-tools-version: 6.2
import PackageDescription

// Every target compiles with this, as the library does.
let swiftSettings: [SwiftSetting] = [.enableUpcomingFeature("ExistentialAny")]

let package = Package(
    name: "Tools",
    platforms: [
        .macOS(.v13),
    ],
    products: [
        // The product is `dmaction`. The executable TARGET must not be: its module would differ from the module
        // DMAction only in case, and the Mac file system does not tell the two apart, so the native build system fails.
        .executable(name: "dmaction", targets: ["DMActionCLI"]),
    ],
    dependencies: [
        .package(url: "https://github.com/nikolay-dementiev/DMDevKit", exact: "1.3.0"),
        // The name is explicit: without it the identity is the name of the folder, and a clone in another folder breaks.
        .package(name: "DMAction", path: ".."),
    ],
    targets: [
        .target(
            name: "DMActionCLICore",
            dependencies: [
                .product(name: "DMAction", package: "DMAction"),
                .product(name: "DevKitContract", package: "DMDevKit"),
            ],
            swiftSettings: swiftSettings
        ),
        // The composition root and nothing else.
        .executableTarget(
            name: "DMActionCLI",
            dependencies: ["DMActionCLICore"],
            swiftSettings: swiftSettings
        ),
        .testTarget(
            name: "DMActionCLITests",
            dependencies: ["DMActionCLICore"],
            swiftSettings: swiftSettings
        ),
    ]
)
