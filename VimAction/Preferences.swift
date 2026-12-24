//
//  Preferences.swift
//  VimAction
//

import Foundation
import VimEngine

/// UserDefaults keys — each has a single owner that loads (init) and saves (didSet) it: the two
/// interception and escape keys belong to EventTapController.
/// (The singular `PreferenceKey` is avoided because it collides with the SwiftUI protocol.)
/// `nonisolated` — the project default is MainActor isolation, which would make even the key
/// constants main-isolated, but the kill switch persists through these keys from a dedicated
/// thread, so they must be readable outside isolation.
nonisolated enum PreferenceKeys {
    /// Interception master toggle. On by default.
    static let interceptionEnabled = "interceptionEnabled"
    /// Option to auto-escape Normal mode on cmd/opt combos.
    static let normalModeEscapeEnabled = "normalModeEscapeEnabled"
    /// Whether first-launch onboarding (opening the Settings window automatically) has already been
    /// shown. Unlike the keys above, AppState owns it.
    static let didShowOnboarding = "didShowOnboarding"

    /// Product default of the escape option — read by EventTapController init.
    static let normalModeEscapeEnabledDefault = true
}

/// Whether to push the Settings window up at launch — only when not trusted and never shown yet.
///
/// As an `LSUIElement` app, launching opens no window and the only not-trusted signal is the menu
/// bar glyph, so the user does not even know a permission is needed. Discoverability comes only
/// from pushing.
///
/// "Has been shown" must be checked with `object(forKey:) != nil` — `defaults.bool` returns false
/// even for an unset key, so comparing values alone would not notice the persistence code being
/// deleted (a known assertion trap in this repo). A pure function, so unit tests cover every
/// branch (the same pattern as `eventTapStatusText`).
func shouldPresentOnboarding(isTrusted: Bool, defaults: UserDefaults) -> Bool {
    !isTrusted && defaults.object(forKey: PreferenceKeys.didShowOnboarding) == nil
}

/// The single point that translates the escape option into the engine Configuration.
/// on = cmd/opt (product default), off = empty set (ctrl is excluded because it may collide with
/// future Vim keys — confirmed by the user 2026-07-14).
func makeConfiguration(normalModeEscapeEnabled: Bool) -> VimEngine.Configuration {
    .init(normalModeEscapeModifiers: normalModeEscapeEnabled ? [.command, .option] : [])
}

extension UserDefaults {
    /// Reads an unset key as the given default — `register(defaults:)` is process-wide and would
    /// tangle with the suite injection of tests, so it is not used.
    func bool(forKey key: String, default defaultValue: Bool) -> Bool {
        object(forKey: key) == nil ? defaultValue : bool(forKey: key)
    }
}
