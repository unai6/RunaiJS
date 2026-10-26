// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "RunaiJs",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "RunaiJs",
            resources: [
                .copy("Resources/acorn.js"),
                .copy("Resources/checker.js"),
                .copy("Resources/prelude.js"),
                .copy("Resources/sucrase.js"),
                .copy("Resources/tslibs.json"),
                .copy("Resources/typescript.js"),
                .copy("Resources/web.js"),
                .copy("Resources/webcompat.js"),
            ]
        ),
    ]
)
