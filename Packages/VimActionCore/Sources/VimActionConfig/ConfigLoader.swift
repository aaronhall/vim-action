/// A parsed config snapshot.
///
/// There is no merging — the user's file is the final value, and the bundled default is only the seeded initial content.
public struct ConfigSnapshot: Hashable, Sendable {
    public let global: GlobalConfig

    public init(global: GlobalConfig = GlobalConfig()) {
        self.global = global
    }
}

public struct ConfigLoadResult: Hashable, Sendable {
    public let snapshot: ConfigSnapshot
    /// Entries ignored individually. Logging is the consumer's job.
    public let warnings: [ConfigWarning]
    /// Files that failed to parse as a whole — the snapshot treats them as absent.
    public let errors: [ConfigError]
}

/// Reads `config.yaml` and builds a snapshot.
///
/// Knows neither `Bundle` nor `FileManager` — file access goes only through the injected closure seam.
public struct ConfigLoader: Sendable {
    /// Read seam. Tests inject an in-memory implementation so the real `~/.config` is never touched.
    public struct FileSystem: Sendable {
        /// The text at the path. nil when missing or unreadable (logging permission problems is the app's job).
        public var readFile: @Sendable (String) -> String?

        public init(readFile: @escaping @Sendable (String) -> String?) {
            self.readFile = readFile
        }
    }

    private let configPath: String
    private let fileSystem: FileSystem

    public init(configPath: String, fileSystem: FileSystem) {
        self.configPath = configPath
        self.fileSystem = fileSystem
    }

    /// Reads and parses once. Hot reload is calling this again.
    public func load() -> ConfigLoadResult {
        var warnings: [ConfigWarning] = []
        var errors: [ConfigError] = []

        var global = GlobalConfig()
        if let yaml = fileSystem.readFile(configPath) {
            let outcome = GlobalConfigParser.parse(yaml, file: configPath)
            global = outcome.value ?? GlobalConfig()
            warnings += outcome.warnings
            if let error = outcome.error { errors.append(error) }
        }

        return ConfigLoadResult(
            snapshot: ConfigSnapshot(global: global),
            warnings: warnings,
            errors: errors
        )
    }
}
