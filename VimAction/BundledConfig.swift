//
//  BundledConfig.swift
//  VimAction
//

import Foundation
import os

/// Reads the default `config.yaml` bundled with the app — `ConfigSeeder` does not know `Bundle`,
/// so the app takes it out as a string and passes it in. The source is
/// `VimAction/BundledConfig/config.yaml`.
///
/// The bundled default is not a merge layer but **initial content for first-launch seeding**
/// (`20260802_config-files-user-owned-yaml.md`) — runtime behavior always reads only the user's
/// file in `~/.config/vim-action/`.
nonisolated enum BundledConfig {
    static func config() -> String? {
        read(resource: "config")
    }

    /// A missing resource is not a user condition but a **packaging bug** — if seeding silently
    /// drops out, the first-launch default behavior (the off list) disappears
    /// entirely, so it is logged as an error.
    private static func read(resource name: String) -> String? {
        guard let url = Bundle.main.url(forResource: name, withExtension: "yaml"),
            let contents = try? String(contentsOf: url, encoding: .utf8)
        else {
            Logger.config.error("Bundled default resource missing — \(name, privacy: .public).yaml (packaging bug)")
            return nil
        }
        return contents
    }
}
