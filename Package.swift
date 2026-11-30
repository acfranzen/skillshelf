// swift-tools-version: 6.2
import PackageDescription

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
    targets: [
        .target(
            name: "SkillShelfCore",
            linkerSettings: [
                .linkedLibrary("z"),
                .linkedFramework("CoreServices"),
                .linkedFramework("AppKit")
            ]
        ),
        .executableTarget(
            name: "SkillShelfCLI",
            dependencies: ["SkillShelfCore"]
        ),
        .executableTarget(
            name: "SkillShelfApp",
            dependencies: ["SkillShelfCore"],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("Carbon"),
                .linkedFramework("ServiceManagement"),
                .linkedFramework("UserNotifications")
            ]
        ),
        .testTarget(
            name: "SkillShelfCoreTests",
            dependencies: ["SkillShelfCore"]
        )
    ]
)
