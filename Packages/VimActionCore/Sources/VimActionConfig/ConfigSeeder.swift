/// **Copies** the bundled default `config.yaml` into the user config directory **as the initial value**.
///
/// The bundled default is not a layer underneath the user's file — it only fills in a missing file, and **an existing
/// file is left as is without looking at its contents**. So the user can delete default entries rather than merely override them.
///
/// The cost: later versions cannot update entries *inside* an existing file.
///
/// Knows neither `Bundle` nor `FileManager` — the bundled content is injected as a string and writes go through a seam.
public struct ConfigSeeder: Sendable {
    /// Write seam. Tests inject an in-memory implementation so the real `~/.config` is never touched.
    public struct FileSystem: Sendable {
        public var fileExists: @Sendable (String) -> Bool
        /// Creates intermediate directories too. Already existing counts as success.
        public var createDirectory: @Sendable (String) -> Bool
        public var writeFile: @Sendable (String, String) -> Bool

        public init(
            fileExists: @escaping @Sendable (String) -> Bool,
            createDirectory: @escaping @Sendable (String) -> Bool,
            writeFile: @escaping @Sendable (String, String) -> Bool
        ) {
            self.fileExists = fileExists
            self.createDirectory = createDirectory
            self.writeFile = writeFile
        }
    }

    public enum Outcome: Hashable, Sendable {
        case written
        /// Already existed, so it was left alone — the normal path.
        case skippedExisting
        /// Creating the directory or writing failed. A seeding failure must not block app launch, so it is returned as a value.
        case failed
    }

    private let configPath: String
    private let fileSystem: FileSystem

    public init(configPath: String, fileSystem: FileSystem) {
        self.configPath = configPath
        self.fileSystem = fileSystem
    }

    /// Seeds the bundled content if `config.yaml` is missing. Logging is the consumer's job.
    public func seed(config: String) -> Outcome {
        guard !fileSystem.fileExists(configPath) else { return .skippedExisting }
        guard let directory = Self.parentDirectory(of: configPath),
            fileSystem.createDirectory(directory)
        else { return .failed }
        return fileSystem.writeFile(configPath, config) ? .written : .failed
    }

    private static func parentDirectory(of path: String) -> String? {
        guard let separator = path.lastIndex(of: "/") else { return nil }
        return String(path[path.startIndex..<separator])
    }
}
