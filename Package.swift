// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "DesktopPet",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "DesktopPet"
        ),
        .testTarget(
            name: "DesktopPetTests",
            dependencies: ["DesktopPet"]
        ),
    ]
)
