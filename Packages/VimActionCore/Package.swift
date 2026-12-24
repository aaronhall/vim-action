// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "VimActionCore",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "VimEngine", targets: ["VimEngine"]),
        .library(name: "VimPlanner", targets: ["VimPlanner"]),
        .library(name: "VimActionConfig", targets: ["VimActionConfig"]),
    ],
    dependencies: [
        // A dependency of the config parser only. VimEngine declares no dependency, so Yams cannot leak into the engine.
        // Package.resolved is committed — this is an app, not a library, so reproducible builds come first, and
        // the parser robustness tests depend on Yams scalar resolution (`yes` → bool, etc.), so diverging versions would make
        // CI and local results differ. The workspace's Package.resolved is committed for the same reason.
        .package(url: "https://github.com/jpsim/Yams.git", from: "5.1.0")
    ],
    targets: [
        .target(name: "VimEngine"),
        .testTarget(name: "VimEngineTests", dependencies: ["VimEngine"]),
        .target(name: "VimPlanner", dependencies: ["VimEngine"]),
        .testTarget(
            name: "VimPlannerTests",
            dependencies: ["VimPlanner", "VimEngine"],
            resources: [.copy("Fixtures")]
        ),
        .target(
            name: "VimActionConfig",
            dependencies: [.product(name: "Yams", package: "Yams")]
        ),
        .testTarget(name: "VimActionConfigTests", dependencies: ["VimActionConfig"]),
    ]
)
