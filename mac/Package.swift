// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "ExcalidrawMac",
    platforms: [.macOS(.v12)],
    targets: [
        .executableTarget(
            name: "ExcalidrawMac",
            path: "Sources/ExcalidrawMac"
        ),
        .testTarget(name: "ExportTests", dependencies: ["ExcalidrawMac"]),
    ]
)
