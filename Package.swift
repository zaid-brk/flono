// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "FloatingNotes",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "FloatingNotes"),
        .testTarget(name: "FloatingNotesTests", dependencies: ["FloatingNotes"])
    ]
)
