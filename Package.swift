// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "Flono",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "Flono", targets: ["FloatingNotes"])],
    targets: [
        .executableTarget(name: "FloatingNotes"),
        .testTarget(name: "FloatingNotesTests", dependencies: ["FloatingNotes"])
    ]
)
