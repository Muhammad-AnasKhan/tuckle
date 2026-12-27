// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "tuckle",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "TuckleCore"),
        .executableTarget(name: "tuckle", dependencies: ["TuckleCore"], linkerSettings: [
            // macOS only shows a permission prompt to programs that carry an explanation for it.
            .unsafeFlags(["-Xlinker", "-sectcreate", "-Xlinker", "__TEXT", "-Xlinker", "__info_plist",
                          "-Xlinker", "\(Context.packageDirectory)/Support/Info.plist"]),
        ]),
        .executableTarget(name: "tuckle-media", path: "Sources/TuckleMedia"),
        .testTarget(name: "TuckleCoreTests", dependencies: ["TuckleCore"]),
    ]
)
