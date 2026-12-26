// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "TaktCore",
    platforms: [.macOS(.v13), .iOS(.v15)],
    products: [.library(name: "TaktCore", targets: ["TaktCore"])],
    targets: [
        .target(name: "TaktCore"),
        .testTarget(name: "TaktCoreTests", dependencies: ["TaktCore"])
    ]
)
