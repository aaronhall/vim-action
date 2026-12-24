import Foundation
import Testing

@testable import VimActionConfig

/// The import invariant the config layer's sources must keep.
///
/// The target dependency declarations (build system) are the first line of defense; this test is the second.
enum ConfigSourceGuard {
    /// Parsing and merging are platform independent. **Blocking even Foundation is the point** — without Foundation,
    /// `FileManager` and `Bundle` are out of reach, so the injected seam becomes the only way into the file system.
    static let forbiddenImports = [
        "Foundation", "AppKit", "Cocoa", "ApplicationServices", "CoreGraphics",
        "Carbon", "SwiftUI", "UIKit", "IOKit",
    ]

    /// The package root, relative to this test file (`#filePath`).
    static func packageRoot(from testFile: String) -> URL {
        URL(fileURLWithPath: testFile)  // .../Tests/VimActionConfigTests/ConfigInvariantTests.swift
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    static func swiftFiles(in directory: URL) throws -> [URL] {
        let enumerator = try #require(
            FileManager.default.enumerator(at: directory, includingPropertiesForKeys: nil),
            "cannot enumerate the source directory: \(directory.path)"
        )
        let files = enumerator.compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
        #expect(!files.isEmpty, "found no .swift files in the source directory: \(directory.path)")
        return files
    }

    static func imports(_ source: String, _ module: String) -> Bool {
        source
            .split(separator: "\n")
            .contains { $0.trimmingCharacters(in: .whitespaces).hasPrefix("import \(module)") }
    }
}

@Test("config sources do not import platform frameworks")
func configSourcesHaveNoPlatformImports() throws {
    let sources = ConfigSourceGuard.packageRoot(from: #filePath)
        .appendingPathComponent("Sources/VimActionConfig")

    for file in try ConfigSourceGuard.swiftFiles(in: sources) {
        let source = try String(contentsOf: file, encoding: .utf8)
        for module in ConfigSourceGuard.forbiddenImports {
            #expect(
                !ConfigSourceGuard.imports(source, module),
                "\(file.lastPathComponent) imports a forbidden framework: \(module)"
            )
        }
    }
}

/// The invariant that the Yams dependency never leaves the `VimActionConfig` target.
@Test("Yams does not leak into the engine")
func yamsStaysOutOfTheEngine() throws {
    let sources = ConfigSourceGuard.packageRoot(from: #filePath)
        .appendingPathComponent("Sources/VimEngine")

    for file in try ConfigSourceGuard.swiftFiles(in: sources) {
        let source = try String(contentsOf: file, encoding: .utf8)
        #expect(
            !ConfigSourceGuard.imports(source, "Yams"),
            "\(file.lastPathComponent) imports Yams — the parser dependency leaked into the engine"
        )
    }
}

/// A realistic full config reads with zero warnings and errors — a regression check against an oversensitive `unknownKey`.
@Test("the golden fixture reads with zero diagnostics")
func goldenFixtureLoadsCleanly() {
    let configPath = "/config/vim-action/config.yaml"
    let fileSystem = InMemoryFileSystem(files: [
        configPath: """
            apps:
              com.mitchellh.ghostty: false
              com.microsoft.VSCode: false
              com.exafunction.windsurf: true
            """
    ])

    let result = ConfigLoader(configPath: configPath, fileSystem: fileSystem.loaderFileSystem).load()

    #expect(result.warnings.isEmpty)
    #expect(result.errors.isEmpty)
    #expect(result.snapshot.global.apps.count == 3)
}
