// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Rephaze",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(
            name: "Rephaze",
            path: "Sources/Rephaze"
        ),
    ]
)
