// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "Spellify",
    platforms: [.macOS(.v14)],
    targets: [
        // Checking engine: rules, system spell checker, personal word list, on-device model.
        .target(name: "SpellifyCore"),
        // Menu bar app: shortcut, reading and replacing text, windows.
        .target(name: "SpellifyKit", dependencies: ["SpellifyCore"]),
        .executableTarget(name: "Spellify", dependencies: ["SpellifyKit"]),
        .testTarget(name: "SpellifyTests", dependencies: ["SpellifyCore", "SpellifyKit"]),
    ]
)
