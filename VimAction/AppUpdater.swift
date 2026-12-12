//
//  AppUpdater.swift
//  VimAction
//

import Sparkle

/// Owns Sparkle's updater controller behind a single switch, so a build can ship with updates
/// off and the rest of the app never has to ask why.
///
/// While the switch is off, the controller is never created, so nothing can start it, schedule
/// a check, or reach for a feed. `updater` is `nil`, and every update UI entry point (menu bar
/// item, About tab button, Settings → Updates section) renders only when it is non-nil.
///
/// The Sparkle package stays linked and `UpdaterViews.swift` stays in the tree, so re-enabling
/// is flipping `isEnabledInThisBuild`.
final class AppUpdater {
    /// The switch. Off while this fork ships no builds of its own: `Info.plist` carries neither
    /// `SUFeedURL` nor `SUPublicEDKey`, and the only key pair that ever existed is upstream's
    /// (aaronhall/vim-action#2). Before turning this on, finish the "To do when the fork ships
    /// its own builds" list in that issue: a fork-owned EdDSA key pair and feed URL in
    /// `Info.plist`, then signing and the release workflow.
    static let isEnabledInThisBuild = false

    private let controller: SPUStandardUpdaterController?
    private let start: (SPUStandardUpdaterController) -> Void

    /// `start` is the seam for tests: it receives the controller to start, and the default is
    /// the real `startUpdater()`. Creating the controller does not start it
    /// (`startingUpdater: false`), so building one does no IO and makes no network request.
    init(
        isEnabled: Bool = AppUpdater.isEnabledInThisBuild,
        start: @escaping (SPUStandardUpdaterController) -> Void = { $0.startUpdater() }
    ) {
        controller = isEnabled
            ? SPUStandardUpdaterController(
                startingUpdater: false, updaterDelegate: nil, userDriverDelegate: nil)
            : nil
        self.start = start
    }

    /// The handle the menu bar and Settings UI use for the manual check and the automatic-check
    /// preference. `nil` means updates are off: show no update UI.
    var updater: SPUUpdater? { controller?.updater }

    /// Starts Sparkle's scheduler (reads `SUFeedURL` and `SUPublicEDKey` from `Info.plist`) when
    /// updates are on, and does nothing otherwise. Called once from `AppState.bootstrap()`.
    func startIfEnabled() {
        guard let controller else { return }
        start(controller)
    }
}
