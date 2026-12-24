//
//  AppState.swift
//  VimAction
//

import AppKit
import Foundation
import Observation
import os
import VimEngine

/// Owner of the UI state the app shell observes and of the global components (permission monitor, event tap, config store).
@Observable
final class AppState {
    let permissionMonitor = AccessibilityPermissionMonitor()
    let eventTap: EventTapController
    /// The safety kill switch tap — does not share a lifecycle with the main tap. The firing effect is
    /// injected here: the kill tap does not know what gets turned off; the controller owns all off semantics.
    let killSwitch: KillSwitchTap
    /// Owner of the `~/.config/vim-action` config. init does no IO — actual seeding and loading happen
    /// only in bootstrap (behind the XCTest guard).
    let configStore: ConfigStore
    /// AppState creates the gate itself and injects it into the controller — it needs a handle to push
    /// the disable set on config load and reload (the controller does not know the config layer).
    private let frontmostAppGate: FrontmostAppGate
    /// Shows the Dock icon only while the Settings window is open. `SettingsView.onAppear` reports the
    /// opening and the controller catches the closing itself via window notifications, so creation here,
    /// not `bootstrap`, is all the wiring there is.
    let dockIcon = DockIconController.forCurrentEnvironment()
    /// Owner of the launch-at-login toggle. It stores no state and reflects the system registration
    /// directly, so the wiring is just creation and `refresh()` in the window-open hook (nothing for bootstrap).
    let launchAtLogin = LaunchAtLoginController()
    /// Whether the Settings window should be pushed up once at launch — consumed by the menu bar label
    /// (`MenuBarLabel`). `openSettings` is a SwiftUI environment action that cannot be called outside a
    /// view, so `bootstrap()` only raises the signal and a rendered view does the actual opening.
    private(set) var needsOnboardingPresentation = false

    init() {
        let gate = FrontmostAppGate.forCurrentEnvironment()
        let store = ConfigStore()
        frontmostAppGate = gate
        configStore = store
        let eventTap = EventTapController(frontmostAppGate: gate, executor: ShortcutExecutor())
        self.eventTap = eventTap
        killSwitch = KillSwitchTap { eventTap.triggerKillSwitch() }
    }

    /// Once at app start: seed and load config → check permission → try installing the tap; if not granted, start polling for the grant.
    func bootstrap() {
        // Do not start up while unit tests launched via TEST_HOST are running —
        // tests must not install a live event tap or run permission polling,
        // and config seeding must not touch the real `~/.config`.
        if isRunningUnderXCTest() {
            // If this variable leaks into a normal launch the whole app is disabled, so leave a trace.
            Logger.eventTap.notice("XCTest environment variable detected — skipping bootstrap (tap install and permission polling disabled)")
            return
        }
        // Config comes **before** the tap install — if the tap came up with the gate's disable set empty,
        // a relaunch with TCC already granted would briefly expose disabled apps without the gate.
        configStore.seedAndLoad()
        frontmostAppGate.update(disabledBundleIDs: configStore.disabledBundleIDs)
        // Every successful main tap install is followed by the kill tap install — the order contract (the kill
        // tap head-inserts later) is kept by structure rather than call order, and this becomes the only retry
        // path if kill tap creation failed at bootstrap. Kill tap installation is idempotent.
        eventTap.onTapInstalled = { [killSwitch] in
            killSwitch.startIfPermitted()
        }
        permissionMonitor.onGranted = { [eventTap, killSwitch] in
            // The order is the contract — see the KillSwitchTap.startIfPermitted comment (on session fallback
            // the later head-inserted tap receives first, so the kill tap must come after).
            // If the main tap install succeeds, the hook above already brings up the kill tap; the call below
            // brings up at least the kill tap even when the main tap install fails (both idempotent).
            eventTap.startIfPermitted()
            killSwitch.startIfPermitted()
        }
        permissionMonitor.refresh()
        // Always called, even when not granted — the "install held back" log must be observable at launch.
        // Follows the same order contract as onGranted above.
        eventTap.startIfPermitted()
        killSwitch.startIfPermitted()
        if !permissionMonitor.isTrusted {
            permissionMonitor.startPollingUntilGranted()
        }
        needsOnboardingPresentation = shouldPresentOnboarding(
            isTrusted: permissionMonitor.isTrusted, defaults: .standard)
    }

    /// The Settings window came on screen — if that was onboarding, finish it here. The check keys on the
    /// key's **existence**, not its value (`shouldPresentOnboarding`), so it must be written here.
    ///
    /// The flag is cleared **where the window actually appeared**, not where the open was requested — in
    /// between, `SettingsView` reads the flag to pick the tab to open, and if opening fails silently the flag
    /// stays and the next launch tries again. Every path that opens the Settings window calls this, so it must be idempotent.
    func settingsWindowDidAppear() {
        dockIcon.settingsWindowDidAppear()
        // The user can turn the login item off in System Settings without notice — asking again every time the
        // window opens keeps the toggle from drifting from the real state (the very reason there is no mirror).
        launchAtLogin.refresh()
        guard needsOnboardingPresentation else { return }
        needsOnboardingPresentation = false
        UserDefaults.standard.set(true, forKey: PreferenceKeys.didShowOnboarding)
    }

    /// The Settings view attached to its window — hands over the reference window for the Dock icon's
    /// close check (called by `SettingsWindowReader`).
    func settingsWindowDidConnect(_ window: NSWindow) {
        dockIcon.settingsWindowDidConnect(window)
    }

    /// Entry point for the menu's 'Reload Config' — a reload is complete only once the result reaches the gate.
    /// Returns false = a whole-file error exists (the previous valid config stays in effect) — the caller
    /// (the menu) shows it to the user.
    func reloadConfig() -> Bool {
        let succeeded = configStore.reload()
        frontmostAppGate.update(disabledBundleIDs: configStore.disabledBundleIDs)
        return succeeded
    }

    /// The app the menu convenience features target — the **non-self cache**, not the frontmost cache.
    /// Opening the menu can itself make VimAction frontmost, so `frontmostBundleID` cannot be used.
    var frontmostTargetBundleID: String? { frontmostAppGate.lastNonSelfBundleID }

    /// The menu's 'Enable for This App' — edits only that app's entry in `config.yaml` and applies it at once.
    ///
    /// When it cannot write (error state, a file that cannot be edited safely, permissions), it falls back to
    /// **an alert + opening the file**. If a toggle click became a silent no-op, the user would read the app as broken.
    func setAppEnabled(_ bundleID: String, enabled: Bool) {
        // A change counts only when **both** the write and the apply succeed — if the reload fails after the
        // write, the file has changed while the checkmark has not, which is also a case where the user must see the file.
        if configStore.setAppEnabled(bundleID, enabled: enabled), reloadConfig() { return }
        warn(
            "Couldn't update config.yaml",
            "VimAction did not apply \"\(bundleID): \(enabled)\" — details are in the log (category \"config\").\n\nOpening \(ConfigPaths.configPath) so you can set it under \"apps:\" yourself, then use \"Reload Config\"."
        )
        openConfigFile()
    }

    /// 'Open config.yaml', shared by the menu and Settings.
    func openConfigFile() {
        openFile(at: ConfigPaths.configPath)
    }

    /// With no default app for .yaml, `open` fails silently — then point at it in Finder instead.
    private func openFile(at path: String) {
        if !NSWorkspace.shared.open(URL(fileURLWithPath: path)) {
            NSWorkspace.shared.selectFile(path, inFileViewerRootedAtPath: ConfigPaths.directory)
        }
    }

    /// A failure the user must see. As an LSUIElement app, without `activate` the alert sinks behind other windows.
    private func warn(_ message: String, _ detail: String) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = message
        alert.informativeText = detail
        alert.runModal()
    }

    /// The state the menu bar shows — the priority ladder is owned solely by `MenuBarIndicator.resolve`,
    /// and the three below are mere derivations of its result.
    ///
    /// Per-app disable is asked on the **non-self cache axis** — the display does not waver when an icon
    /// click makes VimAction frontmost, and it always matches the menu checkmark.
    var menuBarIndicator: MenuBarIndicator {
        .resolve(
            status: eventTap.status,
            isInterceptionEnabled: eventTap.isInterceptionEnabled,
            isTargetAppDisabled: frontmostAppGate.isTargetAppDisabled,
            mode: eventTap.mode)
    }

    /// Menu bar glyph (PRD §7.7 minimal implementation).
    var menuBarGlyph: String { menuBarIndicator.glyph }

    /// True only in Visual-line — the menu bar label tells the wise apart with the custom "Vl" glyph
    /// (the fill axis means "blocking or not", so it cannot be reused for the wise).
    var menuBarShowsVisualLineGlyph: Bool { menuBarIndicator.showsVisualLineGlyph }

    /// The final glyph image the menu bar label draws. Every state glyph renders with the same symbol
    /// configuration so the sizes match — with split render paths, SF Symbols get a size from the SwiftUI
    /// font and the custom "Vl" a fixed size, and they disagree.
    var menuBarImage: NSImage {
        menuBarShowsVisualLineGlyph
            ? .visualLineMenuBarGlyph
            : .menuBarSymbol(named: menuBarGlyph)
    }

    /// Human-readable menu bar state text, for VoiceOver and the like.
    var menuBarAccessibilityLabel: String { menuBarIndicator.accessibilityLabel }
}

/// `nonisolated` — both are pure derivations, read outside isolation by the menu bar ladder
/// (`MenuBarIndicator`).
nonisolated extension Mode {
    /// SF Symbol name shown in the menu bar item. The macOS presentation lives only in the app layer
    /// (the engine's `Mode` knows nothing of the platform). fill is the "blocks keys or not" axis — blocking
    /// modes (Normal/Visual) are filled, the pass-through mode (Insert) is not. Visual-line shows the custom
    /// "Vl" template glyph (`NSImage.visualLineMenuBarGlyph`) instead, and the value here is the fallback
    /// (`AppState.menuBarShowsVisualLineGlyph`).
    var menuBarGlyph: String {
        switch self {
        case .normal: "n.square.fill"
        case .insert: "i.square"
        case .visualChar, .visualLine: "v.square.fill"
        }
    }

    /// Human-readable mode name, for accessibility labels and the like.
    var displayName: String {
        switch self {
        case .normal: "Normal"
        case .insert: "Insert"
        case .visualChar: "Visual"
        case .visualLine: "Visual Line"
        }
    }
}

extension NSImage {
    /// The shared symbol configuration for menu bar glyphs — pinned in one place so every state glyph
    /// renders at the same size.
    private static let menuBarSymbolConfiguration = NSImage.SymbolConfiguration(
        pointSize: 15, weight: .regular
    )

    /// Renders an SF Symbol with the shared menu bar configuration. Names come only from constants in
    /// this file, so they are always valid.
    static func menuBarSymbol(named name: String) -> NSImage {
        let symbol = NSImage(systemSymbolName: name, accessibilityDescription: nil)!
        return symbol.withSymbolConfiguration(menuBarSymbolConfiguration) ?? symbol
    }

    /// Menu bar glyph for Visual-line only — SF Symbols' letter squares hold a single letter (there is no
    /// vl.square), so this draws a custom template image with "Vl" cut out of a filled square.
    /// It is drawn on the real `square.fill` symbol (shared configuration), so its size, corners and
    /// proportions match the other mode glyphs, and as an isTemplate image the system applies the light/dark appearance.
    static let visualLineMenuBarGlyph: NSImage = {
        let base = menuBarSymbol(named: "square.fill")
        let image = NSImage(size: base.size, flipped: false) { rect in
            base.draw(in: rect)
            // 0.62 and -0.4 match the cutout metrics of the SF letter symbols — confirmed by pixel scan to
            // match v.square.fill's letter bbox (height 7.5pt, y 4.5).
            let text = NSAttributedString(
                string: "Vl",
                attributes: [
                    .font: NSFont.systemFont(ofSize: rect.height * 0.62, weight: .bold),
                    .foregroundColor: NSColor.black,
                ]
            )
            let textSize = text.size()
            NSGraphicsContext.current?.cgContext.setBlendMode(.destinationOut)
            text.draw(
                at: NSPoint(x: rect.midX - textSize.width / 2, y: rect.midY - textSize.height / 2 - 0.4)
            )
            return true
        }
        image.isTemplate = true
        return image
    }()
}
