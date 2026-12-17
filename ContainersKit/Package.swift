// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "ContainersKit",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "ContainersKit", targets: ["ContainersKit"]),
    ],
    targets: [
        .target(name: "ContainersKit"),
        .testTarget(
            name: "ContainersKitTests",
            dependencies: ["ContainersKit"],
            resources: [.copy("Fixtures")]
        ),
    ]
)
