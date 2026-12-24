import Testing

@testable import VimActionConfig

private let root = "/config/vim-action"
private let configPath = "\(root)/config.yaml"

private let bundledConfig = "apps: { com.microsoft.VSCode: false }"

private func seed(_ fileSystem: InMemoryFileSystem) -> ConfigSeeder.Outcome {
    ConfigSeeder(configPath: configPath, fileSystem: fileSystem.seederFileSystem)
        .seed(config: bundledConfig)
}

@Test("copies the bundled config when no file exists")
func seedsMissingFile() {
    let fileSystem = InMemoryFileSystem()

    #expect(seed(fileSystem) == .written)
    #expect(fileSystem.files == [configPath: bundledConfig])
}

/// "Keep it as is if it already exists" is this layer's core contract — it never overwrites what the user edited.
@Test("an existing file is left as is without looking at its contents")
func keepsExistingFileUntouched() {
    let userEdited = "apps: { com.microsoft.VSCode: true }  # turned it back on myself"
    let fileSystem = InMemoryFileSystem(files: [configPath: userEdited])

    #expect(seed(fileSystem) == .skippedExisting)
    #expect(fileSystem.files[configPath] == userEdited)
}

@Test("a second seeding changes nothing")
func seedingIsIdempotent() {
    let fileSystem = InMemoryFileSystem()

    _ = seed(fileSystem)

    #expect(seed(fileSystem) == .skippedExisting)
}

@Test("creates the parent directory before writing")
func createsParentDirectory() {
    let fileSystem = InMemoryFileSystem()

    _ = seed(fileSystem)

    #expect(fileSystem.directories == [root])
}

/// A write failure is a value, not a throw — a seeding failure must not block app launch.
@Test("a write failure is reported as failed")
func reportsWriteFailure() {
    let fileSystem = InMemoryFileSystem()
    fileSystem.unwritablePaths = [configPath]

    #expect(seed(fileSystem) == .failed)
    #expect(fileSystem.files.isEmpty)
}
