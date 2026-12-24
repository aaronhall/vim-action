import Testing

@testable import VimActionConfig

private let configPath = "/config/vim-action/config.yaml"
/// A folder that earlier versions read per-app files from. Users may still have one.
private let leftoverProfilePath = "/config/vim-action/profiles/com.tinyspeck.slackmacgap.yaml"

private func load(_ fileSystem: InMemoryFileSystem) -> ConfigLoadResult {
    ConfigLoader(configPath: configPath, fileSystem: fileSystem.loaderFileSystem).load()
}

@Test("reads config.yaml")
func loadsConfig() {
    let result = load(InMemoryFileSystem(files: [configPath: "apps: { com.a: false }"]))

    #expect(result.snapshot.global.apps == ["com.a": false])
    #expect(result.warnings.isEmpty)
    #expect(result.errors.isEmpty)
}

@Test("no file at all gives an empty snapshot")
func loadsNothingWhenTheFileIsAbsent() {
    let result = load(InMemoryFileSystem())

    #expect(result.snapshot == ConfigSnapshot())
    #expect(result.warnings.isEmpty)
    #expect(result.errors.isEmpty)
}

@Test("an existing profiles folder is ignored: never read, no warning, no error")
func ignoresAnExistingProfilesFolder() {
    let fileSystem = InMemoryFileSystem(files: [
        configPath: "apps: { com.a: false }",
        // Broken on purpose: reading it would surface an error.
        leftoverProfilePath: "motions:\n  - x\n bad: :",
    ])

    let result = load(fileSystem)

    #expect(fileSystem.readPaths == [configPath])
    #expect(result.snapshot.global.apps == ["com.a": false])
    #expect(result.warnings.isEmpty)
    #expect(result.errors.isEmpty)
}

@Test("a broken config.yaml is treated as absent and reported")
func brokenConfigIsTreatedAsAbsent() {
    let result = load(InMemoryFileSystem(files: [configPath: "apps:\n  - x\n bad: :"]))

    #expect(result.snapshot.global.apps.isEmpty)
    #expect(result.errors.map(\.file) == [configPath])
}

@Test("warnings carry the path of the file the entry came from")
func warningsCarryTheirFilePath() {
    let result = load(InMemoryFileSystem(files: [configPath: "unknown: 1"]))

    #expect(result.warnings == [ConfigWarning(file: configPath, path: "unknown", kind: .unknownKey)])
}
