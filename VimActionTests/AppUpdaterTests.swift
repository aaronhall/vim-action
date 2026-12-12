//
//  AppUpdaterTests.swift
//  VimActionTests
//

import Foundation
import Testing

@testable import VimAction

/// The fork does not run Sparkle until it ships its own builds (aaronhall/vim-action#2).
/// None of these tests touch the network: building an `AppUpdater` never starts Sparkle, and
/// the start seam replaces `startUpdater()`.
@MainActor
struct AppUpdaterTests {
    @Test("The fork's default switch is off")
    func forkDefaultIsOff() {
        #expect(AppUpdater.isEnabledInThisBuild == false)
    }

    /// `AppState.bootstrap()` ends in `startIfEnabled()` on an `AppUpdater` built with the
    /// default switch. `bootstrap()` itself returns early under XCTest, so this exercises the
    /// call it makes.
    @Test("With the fork's default, bootstrap's startIfEnabled does not start the updater")
    func forkDefaultDoesNotStartTheUpdater() {
        var startCount = 0
        let updater = AppUpdater(start: { _ in startCount += 1 })

        updater.startIfEnabled()

        #expect(startCount == 0)
    }

    /// Without this the test above would pass even if the seam never started anything.
    @Test("When enabled, startIfEnabled starts the updater once per call")
    func enabledStartsTheUpdater() {
        var startCount = 0
        let updater = AppUpdater(isEnabled: true, start: { _ in startCount += 1 })

        updater.startIfEnabled()

        #expect(startCount == 1)
    }

    /// The menu bar item, the About tab button and the Settings → Updates section are all
    /// rendered under `if let updater`, so a nil handle means no update UI anywhere.
    @Test("The update UI is hidden when updates are disabled")
    func updateUIIsHiddenWhenDisabled() {
        #expect(AppUpdater(isEnabled: false).updater == nil)
        #expect(AppUpdater().updater == nil)
    }

    /// Pins the wiring the tests above can't see: `AppState` must get its updater handle from
    /// `AppUpdater`, so a raw Sparkle controller added there later fails here. `AppState.init`
    /// does no IO, and under XCTest its event tap, gate and prober are inert.
    @Test("The app state exposes no updater handle with the fork's default")
    func appStateExposesNoUpdaterByDefault() {
        #expect(AppState().updater == nil)
    }

    @Test("The update UI is shown when updates are enabled")
    func updateUIIsShownWhenEnabled() {
        #expect(AppUpdater(isEnabled: true).updater != nil)
    }

    /// The test host is the VimAction app, so `Bundle.main` is the built app's merged Info.plist.
    @Test("The built app's Info.plist has neither SUFeedURL nor SUPublicEDKey")
    func infoPlistHasNoSparkleFeedOrKey() {
        // Guard against reading the wrong bundle: the app's own keys must be there.
        #expect(Bundle.main.object(forInfoDictionaryKey: "CFBundleIdentifier") != nil)

        #expect(Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") == nil)
        #expect(Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") == nil)
    }
}
