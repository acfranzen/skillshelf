// swift-tools-version: 6.2
import PackageDescription
import Foundation

let performanceTargets: [Target] = ProcessInfo.processInfo.environment["SKILLSHELF_RUN_BENCHMARKS"] == "1" ? [
    .testTarget(
        name: "SkillShelfPerformanceTests",
        dependencies: ["SkillShelfApp", "SkillShelfCore"],
        path: "Benchmarks"
    )
] : []

let package = Package(
    name: "SkillShelfMac",
    platforms: [
        .macOS(.v26)
    ],
    products: [
        .library(
            name: "SkillShelfCore",
            targets: ["SkillShelfCore"]
        ),
        .executable(
            name: "SkillShelf",
            targets: ["SkillShelfApp"]
        ),
        .executable(
            name: "skillshelf-cli",
            targets: ["SkillShelfCLI"]
        )
    ],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.10.1")
    ],
    targets: [
        .target(
            name: "SkillShelfCore",
            linkerSettings: [
                .linkedLibrary("z"),
                .linkedLibrary("sqlite3"),
                .linkedFramework("CoreServices"),
                .linkedFramework("AppKit"),
                .linkedFramework("Security")
            ]
        ),
        .executableTarget(
            name: "SkillShelfCLI",
            dependencies: ["SkillShelfCore"]
        ),
        .executableTarget(
            name: "SkillShelfApp",
            dependencies: ["SkillShelfCore", .product(name: "Sparkle", package: "Sparkle")],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("Carbon"),
                .linkedFramework("ServiceManagement"),
                .linkedFramework("UserNotifications"),
                .unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])
            ]
        ),
        .testTarget(
            name: "SkillShelfCoreTests",
            dependencies: ["SkillShelfCore"]
        ),
        .testTarget(
            name: "SkillShelfAppTests",
            dependencies: ["SkillShelfApp", "SkillShelfCore"]
        )
    ] + performanceTargets
)
