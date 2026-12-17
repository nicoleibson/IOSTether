// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "IOSTether",
    platforms: [
        .iOS(.v15),
        .macOS(.v14),
    ],
    products: [
        // An xtool project should contain exactly one library product,
        // representing the main app.
        .library(
            name: "IOSTether",
            targets: ["IOSTether"]
        ),
    ],
    targets: [
        .target(
            name: "IOSTether"
        ),
    ],
    swiftLanguageModes: [.v5]
)
