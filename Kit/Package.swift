// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "FieldpinKit",
    platforms: [.macOS(.v13), .iOS(.v17)],
    products: [
        .library(name: "FieldpinKit", targets: ["FieldpinKit"]),
        .executable(name: "wayloom-pack", targets: ["WayloomPack"])
    ],
    targets: [
        .target(name: "FieldpinKit"),
        .executableTarget(name: "WayloomPack", dependencies: ["FieldpinKit"]),
        .testTarget(name: "FieldpinKitTests", dependencies: ["FieldpinKit"])
    ]
)
