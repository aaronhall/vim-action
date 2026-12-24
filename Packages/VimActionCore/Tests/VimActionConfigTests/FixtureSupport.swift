import Testing

@testable import VimActionConfig

/// A fake file path used by parser tests. No test ever touches the real `~/.config`.
let testFile = "config.yaml"

func warning(_ path: String, _ kind: ConfigWarning.Kind, file: String = testFile) -> ConfigWarning {
    ConfigWarning(file: file, path: path, kind: kind)
}

/// The in-memory file system injected by loader and seeder tests.
///
/// Tests use only this — neither `FileManager` nor the real `~/.config` ever appears.
/// (Tests run on a single thread and the seam closures are `@Sendable`, hence `@unchecked`.)
final class InMemoryFileSystem: @unchecked Sendable {
    /// Absolute path → contents.
    var files: [String: String]
    /// Existing directory paths. Directories the seeder creates accumulate here too.
    var directories: Set<String>
    /// Paths whose writes are made to fail (for testing the write-failure path).
    var unwritablePaths: Set<String> = []
    /// Every path the read seam was asked for.
    var readPaths: [String] = []

    init(files: [String: String] = [:], directories: Set<String> = []) {
        self.files = files
        self.directories = directories
    }

    var loaderFileSystem: ConfigLoader.FileSystem {
        ConfigLoader.FileSystem(
            readFile: { [self] path in
                readPaths.append(path)
                return files[path]
            }
        )
    }

    var seederFileSystem: ConfigSeeder.FileSystem {
        ConfigSeeder.FileSystem(
            fileExists: { [self] path in files[path] != nil },
            createDirectory: { [self] path in
                directories.insert(path)
                return true
            },
            writeFile: { [self] path, contents in
                guard !unwritablePaths.contains(path) else { return false }
                files[path] = contents
                return true
            }
        )
    }
}
