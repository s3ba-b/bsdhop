// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "bsdhop",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(
            name: "bsdhop",
            linkerSettings: [.linkedFramework("Virtualization")]
        )
    ]
)
