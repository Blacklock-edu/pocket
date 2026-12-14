// swift-tools-version: 6.0
// xtool build of Pocket (Videos, Music) on Linux: `cd xtool/Pocket && xtool dev build -c release --ipa`.
// Sources are symlinks into ../../Sources, shared with the XcodeGen project.
import PackageDescription

let package = Package(
    name: "Pocket",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "Pocket", targets: ["Pocket"])],
    targets: [
        .target(name: "Pocket", swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)
