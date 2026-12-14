// swift-tools-version: 6.0
// xtool build of Tools (Koine, Earwise, Remote, Prompter Cam) on Linux: `cd xtool/Tools && xtool dev build -c release --ipa`.
// Sources are symlinks into ../../Sources, shared with the XcodeGen project.
import PackageDescription

let package = Package(
    name: "Tools",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "Tools", targets: ["Tools"])],
    dependencies: [
        // Patched copy (see ../build.sh): upstream excludes its iOS sources when built on Linux.
        .package(path: "../.vendor/SwiftTerm"),
    ],
    targets: [
        .target(name: "Tools", dependencies: ["SwiftTerm"], swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)
