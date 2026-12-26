// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "MantaNotch",
    platforms: [.macOS(.v14)],
    // Solo per gli aggiornamenti automatici (vedi Updates.swift). Versione fissa: si cambia a mano.
    dependencies: [.package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.11.1")],
    targets: [
        .executableTarget(
            name: "MantaNotch",
            dependencies: [.product(name: "Sparkle", package: "Sparkle")],
            path: "Sources/MantaNotch",
            // build.sh mette Sparkle dentro l'app, in Contents/Frameworks.
            linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])])
    ]
)
