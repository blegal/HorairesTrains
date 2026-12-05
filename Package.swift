// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "HorairesTrains",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "HorairesTrains",
            path: "Sources/HorairesTrains"
        )
    ]
)
