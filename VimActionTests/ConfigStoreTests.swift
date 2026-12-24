//
//  ConfigStoreTests.swift
//  VimActionTests
//

import Foundation
import Testing
import VimActionConfig
@testable import VimAction

/// In-memory file system injected by the store tests — a mirror of the package's `FixtureSupport`
/// (duplicated because test targets do not share code). No test touches the real `~/.config`:
/// the `.live` seam is never used here.
/// (Tests run on a single thread and the seam closures are `@Sendable`, so this is `@unchecked`.)
private final class InMemoryFileSystem: @unchecked Sendable {
    var files: [String: String]
    var directories: Set<String> = []
    var unwritablePaths: Set<String> = []
    /// Whether the write seam **was called** — content comparison alone cannot catch "overwrite with the same bytes".
    var writtenPaths: [String] = []
    /// Every path the read seam was asked for.
    var readPaths: [String] = []

    init(files: [String: String] = [:]) {
        self.files = files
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
                writtenPaths.append(path)
                guard !unwritablePaths.contains(path) else { return false }
                files[path] = contents
                return true
            }
        )
    }
}

private let configPath = "config/config.yaml"
/// A file from the folder earlier versions read per-app settings from. Users may still have it.
private let leftoverProfilePath = "config/profiles/notion.id.yaml"

@MainActor
private func makeStore(
    _ fileSystem: InMemoryFileSystem,
    bundledConfig: String? = nil
) -> ConfigStore {
    ConfigStore(
        configPath: configPath,
        loaderFileSystem: fileSystem.loaderFileSystem,
        seederFileSystem: fileSystem.seederFileSystem,
        bundledConfig: { bundledConfig })
}

@MainActor
struct ConfigStoreTests {
    @Test("Seeding writes config.yaml when it is missing")
    func seedsMissingConfig() {
        let fileSystem = InMemoryFileSystem()
        let store = makeStore(fileSystem, bundledConfig: "apps:\n  bundled.app: false\n")

        store.seedAndLoad()

        #expect(fileSystem.writtenPaths == [configPath])
        #expect(store.disabledBundleIDs == ["bundled.app"])
    }

    @Test("Seeding leaves an existing config.yaml alone")
    func seedingNeverTouchesExistingFiles() {
        let fileSystem = InMemoryFileSystem(files: [configPath: "apps:\n  user.app: false\n"])
        let store = makeStore(fileSystem, bundledConfig: "apps:\n  bundled.app: false\n")

        store.seedAndLoad()

        #expect(fileSystem.writtenPaths.isEmpty)
        #expect(store.disabledBundleIDs == ["user.app"], "loading follows the user's file")
    }

    @Test("An existing config.yaml loads and an existing profiles folder is ignored without errors")
    func existingFilesFromEarlierVersionsStillLoad() {
        let fileSystem = InMemoryFileSystem(files: [
            configPath: "apps:\n  com.apple.Terminal: false\n",
            leftoverProfilePath: "motions: [broken",
        ])
        let store = makeStore(fileSystem, bundledConfig: "apps:\n  bundled.app: false\n")

        store.seedAndLoad()
        #expect(store.reload())

        #expect(store.disabledBundleIDs == ["com.apple.Terminal"])
        #expect(store.errors.isEmpty)
        #expect(store.warnings.isEmpty)
        #expect(!fileSystem.readPaths.contains(leftoverProfilePath))
        #expect(fileSystem.writtenPaths.isEmpty, "nothing in the user's folder is changed")
    }

    @Test("Only false entries in the apps map become the disable set")
    func disabledBundleIDsDerivation() {
        let fileSystem = InMemoryFileSystem(files: [
            configPath: "apps:\n  off.app: false\n  on.app: true\n"
        ])
        let store = makeStore(fileSystem)

        store.seedAndLoad()

        #expect(store.disabledBundleIDs == ["off.app"])
    }

    /// The first load applies what it can even with errors — the loader treated the broken file as
    /// absent, and there is no previous config to keep. The errors remain so the UI can show them.
    @Test("Whole-file error on first load — empty config applied + errors exposed")
    func initialLoadAppliesPartialSnapshotDespiteErrors() {
        let fileSystem = InMemoryFileSystem(files: [configPath: "apps: [broken"])
        let store = makeStore(fileSystem)

        store.seedAndLoad()

        #expect(store.errors.count == 1)
        #expect(store.errors.first?.file == configPath)
        #expect(store.disabledBundleIDs.isEmpty, "a broken config.yaml is treated as absent")
    }

    /// The reload failure contract — **keep the last valid config** + expose the latest errors.
    /// (The rule that stops a single duplicate key in config.yaml from turning every off app back on.)
    @Test("A failed reload keeps the last valid snapshot")
    func failedReloadKeepsLastGoodSnapshot() {
        let fileSystem = InMemoryFileSystem(files: [configPath: "apps:\n  off.app: false\n"])
        let store = makeStore(fileSystem)
        store.seedAndLoad()
        #expect(store.disabledBundleIDs == ["off.app"])

        fileSystem.files[configPath] = "apps: [broken"
        let succeeded = store.reload()

        #expect(!succeeded)
        #expect(store.errors.count == 1, "errors are current so they can be shown to the user")
        #expect(store.disabledBundleIDs == ["off.app"], "last valid config kept")

        fileSystem.files[configPath] = "apps:\n  other.app: false\n"
        #expect(store.reload())
        #expect(store.errors.isEmpty)
        #expect(store.disabledBundleIDs == ["other.app"], "once fixed, the new value is applied")
    }

    @Test("Per-entry warnings are exposed as values — what the app sends to logs and the UI")
    func warningsAreExposed() {
        let fileSystem = InMemoryFileSystem(files: [
            configPath: "apps:\n  some.app: maybe\n"
        ])
        let store = makeStore(fileSystem)

        store.seedAndLoad()

        #expect(!store.warnings.isEmpty)
        #expect(store.errors.isEmpty, "a per-entry warning is not a whole-file error")
    }
}

/// The write path of the 'Enable for This App' menu item. It is the only path that edits an existing file,
/// so most of the contract is **when it does not write** — not writing is asserted with `writtenPaths`, not
/// by comparing content (a regression that overwrites with the same bytes is not caught by content comparison).
@MainActor
struct AppEnableStoreTests {
    @Test("Writing an entry and reloading updates the disable set")
    func writesAndAppliesOnReload() {
        let fileSystem = InMemoryFileSystem(files: [configPath: "apps:\n  com.a: false\n"])
        let store = makeStore(fileSystem)
        store.seedAndLoad()

        #expect(store.setAppEnabled("com.b", enabled: false))

        #expect(fileSystem.files[configPath] == "apps:\n  com.a: false\n  com.b: false\n")
        #expect(store.disabledBundleIDs == ["com.a"], "writing alone does not apply it — reload is the unit of change")
        #expect(store.reload())
        #expect(store.disabledBundleIDs == ["com.a", "com.b"])
    }

    @Test("Re-enabling replaces the value instead of deleting the line — a trailing comment survives")
    func reenablingReplacesTheValue() {
        let fileSystem = InMemoryFileSystem(files: [configPath: "apps:\n  com.a: false # 내 메모\n"])
        let store = makeStore(fileSystem)
        store.seedAndLoad()

        #expect(store.setAppEnabled("com.a", enabled: true))

        #expect(fileSystem.files[configPath] == "apps:\n  com.a: true # 내 메모\n")
        #expect(store.reload())
        #expect(store.disabledBundleIDs.isEmpty)
    }

    /// Touching the file while running on the last valid config would mix with the original the user was trying to fix.
    @Test("In a config error state the write seam is not used at all")
    func refusesWhileConfigIsInError() {
        let fileSystem = InMemoryFileSystem(files: [configPath: "apps:\n  com.a: false\n"])
        let store = makeStore(fileSystem)
        store.seedAndLoad()
        fileSystem.files[configPath] = "apps:\n  com.a: false\n  com.a: true\n"
        #expect(!store.reload())

        #expect(!store.setAppEnabled("com.b", enabled: false))

        #expect(fileSystem.writtenPaths.isEmpty, "not using the write seam is the contract")
    }

    /// `nil` from the pure function is not a failure but "safely left alone" — the caller falls back to opening the file.
    @Test("A file that cannot be edited safely does not use the write seam")
    func refusesWhenTheEditIsUnsafe() {
        // Flow style — it parses (no error) but a line cannot be inserted.
        let fileSystem = InMemoryFileSystem(files: [configPath: "apps: {}\n"])
        let store = makeStore(fileSystem)
        store.seedAndLoad()
        #expect(store.errors.isEmpty)

        #expect(!store.setAppEnabled("com.a", enabled: false))

        #expect(fileSystem.writtenPaths.isEmpty)
    }

    @Test("A missing config.yaml is not created — the write is refused")
    func refusesWhenConfigIsMissing() {
        let fileSystem = InMemoryFileSystem()
        let store = makeStore(fileSystem)
        store.seedAndLoad()

        #expect(!store.setAppEnabled("com.a", enabled: false))

        #expect(fileSystem.writtenPaths.isEmpty)
    }

    @Test("A write failure returns false — the caller's reason to fall back")
    func reportsWriteFailure() {
        let fileSystem = InMemoryFileSystem(files: [configPath: "apps:\n  com.a: false\n"])
        fileSystem.unwritablePaths = [configPath]
        let store = makeStore(fileSystem)
        store.seedAndLoad()

        #expect(!store.setAppEnabled("com.b", enabled: false))

        #expect(fileSystem.files[configPath] == "apps:\n  com.a: false\n", "the original remains")
    }
}

/// Status text shared by the menu bar and Settings — a pure function, so every branch is covered.
struct ConfigStatusTextTests {
    @Test("No errors — says the config is fine")
    func showsOK() {
        #expect(configStatusText(errors: []) == "Config: OK")
    }

    @Test("1 error — shows the file name in place")
    func showsSingleErrorFile() {
        let error = ConfigError(file: "/home/user/.config/vim-action/config.yaml", message: "dup")
        #expect(configStatusText(errors: [error]) == "Config error — config.yaml")
    }

    @Test("Several errors — folds into a file count")
    func showsErrorFileCount() {
        let errors = [
            ConfigError(file: "a.yaml", message: "x"), ConfigError(file: "b.yaml", message: "y"),
        ]
        #expect(configStatusText(errors: errors) == "Config errors — 2 files")
    }
}

/// Derived text of the Settings "Configuration" section.
struct ConfigSectionTextTests {
    @Test("Disabled app list — None when empty, otherwise a sorted list")
    func disabledAppsListing() {
        #expect(disabledAppsText([]) == "None")
        #expect(disabledAppsText(["b.app", "a.app"]) == "a.app\nb.app")
    }
}
