// swift-tools-version:5.9
// Defines the app and developer tools, including metadata for unbundled debug runs.
import Foundation
import PackageDescription

let debugInfoPlistPath = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .appendingPathComponent("Resources/DebugInfo.plist")
    .path

let package = Package(
    name: "Zonogy",
    platforms: [
        .macOS("15.0")
    ],
    products: [
        .executable(
            name: "Zonogy",
            targets: ["Zonogy"]
        ),
        // Dev-only test tool; never packaged into Zonogy.app (build.sh copies only the Zonogy binary).
        .executable(
            name: "unrulywin",
            targets: ["unrulywin"]
        ),
        .executable(
            name: "FullScreenLab",
            targets: ["FullScreenLab"]
        )
    ],
    dependencies: [
        // Software updates.
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.10.1")
    ],
    targets: [
        .executableTarget(
            name: "Zonogy",
            dependencies: [
                .product(name: "Sparkle", package: "Sparkle")
            ],
            path: "Sources",
            linkerSettings: [
                // `swift run Zonogy` has no app bundle, so embed its Info.plist entries (DebugInfo.plist).
                .unsafeFlags([
                    "-Xlinker", "-sectcreate",
                    "-Xlinker", "__TEXT",
                    "-Xlinker", "__info_plist",
                    "-Xlinker", debugInfoPlistPath
                ], .when(configuration: .debug)),
                // Sparkle.framework sits beside the binary in .build, and in Contents/Frameworks
                // inside Zonogy.app (see scripts/build.sh).
                .unsafeFlags([
                    "-Xlinker", "-rpath",
                    "-Xlinker", "@loader_path",
                    "-Xlinker", "-rpath",
                    "-Xlinker", "@executable_path/../Frameworks"
                ])
            ]
        ),
        .executableTarget(
            name: "unrulywin",
            path: "TestTools/UnrulyWin"
        ),
        .executableTarget(
            name: "FullScreenLab",
            path: "TestTools/FullScreenLab",
            exclude: ["README.md", "Info.plist", "build.zsh"]
        )
    ]
)
