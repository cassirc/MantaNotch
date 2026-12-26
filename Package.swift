// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "MantaNotch",
    platforms: [.macOS(.v14)],
    targets: [.executableTarget(name: "MantaNotch", path: "Sources/MantaNotch")]
)
