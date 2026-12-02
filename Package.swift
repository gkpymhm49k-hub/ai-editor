// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "EditorCore",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [.library(name: "EditorCore", targets: ["EditorCore"])],
    targets: [
        .target(name: "EditorCore"),
        .testTarget(name: "EditorCoreTests", dependencies: ["EditorCore"])
    ]
)
