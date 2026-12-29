// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "bsdbox",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(
            name: "bsdbox",
            linkerSettings: [.linkedFramework("Virtualization")]
        )
    ]
)
