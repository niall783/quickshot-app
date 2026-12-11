// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "Quickshot", platforms: [.macOS(.v13)], products: [
    .executable(name: "Quickshot", targets: ["Quickshot"])
], targets: [
    .target(name: "QuickshotCore", linkerSettings: [.linkedLibrary("sqlite3")]),
    .executableTarget(name: "Quickshot", dependencies: ["QuickshotCore"]),
    .executableTarget(name: "CoreChecks", dependencies: ["QuickshotCore"], path: "Tests/QuickshotCoreTests")
])
