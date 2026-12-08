// swift-tools-version: 6.4
import PackageDescription

// Mutation takes Thrush as any app would, through its library products alone, and follows Thrush's main branch.
let package = Package(
    name: "Mutation",
    platforms: [.macOS("27.0")],
    dependencies: [.package(url: "https://github.com/lostintangent/thrush.git", branch: "main")],
    targets: [
        // The app is everything in Sources but Main, the executable's own folder.
        .target(name: "Mutation", dependencies: [
            .product(name: "Thrush", package: "thrush"),
            .product(name: "ThrushServer", package: "thrush"),
        ], path: "Sources", exclude: ["Main"]),
        // The executable runs as the app, its server or a server's terminal, and the bundle names it Mutation.
        .executableTarget(name: "Main", dependencies: [
            "Mutation",
            .product(name: "ThrushServer", package: "thrush"),
        ]),
        // The same app with its benchmark, which plays every motion and times its frames, so Mutation.app ships none of
        // it.
        .executableTarget(name: "MutationBench", dependencies: [
            "Mutation",
            .product(name: "Thrush", package: "thrush"),
            .product(name: "ThrushServer", package: "thrush"),
        ], path: "Benchmarks", exclude: ["README.md"]),
        .testTarget(name: "MutationTests", dependencies: ["Mutation", "MutationBench"]),
    ],
    swiftLanguageModes: [.v6]
)
