//
//  ExecutionWiringTests.swift
//  VimActionTests
//

import Carbon.HIToolbox
import Foundation
import Testing
import VimEngine
@testable import VimAction

/// The app gate and execution wiring — what the tap callback passes through and what it hands to
/// the execution queue.
///
/// Intercepting the execution sink is the point: the production default sink is a no-op under XCTest
/// (left alone, tests would inject real arrow keys into the developer's machine), but **observing**
/// the wiring needs a sink of our own. The gate is also injected with an isolated `NotificationCenter`
/// so the real frontmost app does not leak into the decision.
@MainActor
struct ExecutionWiringTests {
    /// The disable set now comes from config, so the tests inject it explicitly — left at the default
    /// (empty set), the gate tests would "pass" without anything being gated, and the check would vanish.
    private static func gate(
        frontmost: String?, disabled: Set<String> = []
    ) -> FrontmostAppGate {
        FrontmostAppGate(
            notificationCenter: NotificationCenter(), frontmostBundleID: frontmost,
            disabledBundleIDs: disabled)
    }

    /// In a gated app VimAction behaves as if it did not exist — even Esc passes through, and the engine
    /// never sees the key, so the mode is **frozen**. Leaving that app resumes it as it was
    /// (per-app mode memory is a post-M4 topic; here the contract is "exactly the previous state").
    @Test("While gated: pass-through + mode frozen; resumes once released")
    func gatedInputPassesThroughAndFreezesMode() throws {
        try withTemporaryDefaults { defaults in
            nonisolated(unsafe) var dispatched: [[VimAction]] = []
            let gate = Self.gate(
                frontmost: "com.mitchellh.ghostty", disabled: ["com.mitchellh.ghostty"])
            let controller = EventTapController(
                defaults: defaults, frontmostAppGate: gate,
                dispatchActions: { actions, _ in dispatched.append(actions) })

            // A message on `#expect` leaves the `try` inside the macro expansion unhandled, so event
            // creation is always pulled out into its own statement.
            let gatedEscape = try keyDown(kVK_Escape)
            #expect(controller.handleKeyDown(gatedEscape) != nil, "Esc passes through while gated")
            #expect(controller.mode == .insert, "the engine never sees the key, so the mode is frozen")
            #expect(dispatched.isEmpty)

            gate.update(bundleID: "com.apple.TextEdit")

            let escape = try keyDown(kVK_Escape)
            #expect(controller.handleKeyDown(escape) == nil, "after release Esc is swallowed")
            #expect(controller.mode == .normal)
        }
    }

    /// The `.replace` wiring — the callback swallows the original (nil) and hands the actions to
    /// the execution sink. What is checked here stops at "what gets handed over".
    @Test(
        "A Normal motion is swallowed, then its actions go to the execution sink",
        .enabled("the keycode↔character expectations hold only on QWERTY-family layouts") {
            await isQwertyLayout()
        }
    )
    func replaceDispatchesActions() throws {
        try withTemporaryDefaults { defaults in
            nonisolated(unsafe) var dispatched: [[VimAction]] = []
            let controller = EventTapController(
                defaults: defaults, frontmostAppGate: Self.gate(frontmost: "com.apple.TextEdit"),
                dispatchActions: { actions, _ in dispatched.append(actions) })
            _ = controller.handleKeyDown(try keyDown(kVK_Escape))  // enter Normal

            let motionKey = try keyDown(kVK_ANSI_H)
            #expect(controller.handleKeyDown(motionKey) == nil, "the original h is swallowed")

            #expect(dispatched == [[.move(.charLeft)]])
        }
    }

    /// The family is **read in the callback and carried in the payload** — if the executing queue
    /// read the cache later, filtering would follow focus that moved in between. If the wiring
    /// breaks, execution always sees the fallback whatever the resolver reports, a silent failure
    /// that kills filtering entirely.
    @Test(
        "The dispatch payload carries the element family at the time of the key press",
        .enabled("the keycode↔character expectations hold only on QWERTY-family layouts") {
            await isQwertyLayout()
        }
    )
    func replaceCarriesFocusedElementFamily() throws {
        try withTemporaryDefaults { defaults in
            nonisolated(unsafe) var families: [ElementFamily] = []
            let resolver = FocusedElementResolver(
                notificationCenter: NotificationCenter(), frontmostProcessID: nil)
            let controller = EventTapController(
                defaults: defaults, frontmostAppGate: Self.gate(frontmost: "com.apple.TextEdit"),
                focusedElement: resolver,
                dispatchActions: { _, context in families.append(context.family) })
            _ = controller.handleKeyDown(try keyDown(kVK_Escape))  // enter Normal

            _ = controller.handleKeyDown(try keyDown(kVK_ANSI_H))
            #expect(families == [.textArea], "a resolver that cannot read AX reports the fallback")

            resolver.update(family: .nonText)
            _ = controller.handleKeyDown(try keyDown(kVK_ANSI_H))
            #expect(families == [.textArea, .nonText])
        }
    }

    /// The pid is carried **at the same place and the same moment** as the family — execution
    /// grabs the focused element with this pid. Its source being the resolver is the contract:
    /// paired with `family`, the two can never point at different apps. If the wiring breaks, the
    /// pid is always `nil` — a **silent failure**, since the fallback still works.
    ///
    /// The point is a pid that does not exist — `AXUIElementCreateApplication` is a purely local
    /// creation and the messaging that follows fails at once with no process to reach, so the test
    /// never touches a real app's AX tree (an extension of the `nil` pid convention in other tests).
    @Test(
        "The dispatch payload carries the target app pid at the time of the key press",
        .enabled("the keycode↔character expectations hold only on QWERTY-family layouts") {
            await isQwertyLayout()
        }
    )
    func replaceCarriesTargetProcessID() throws {
        try withTemporaryDefaults { defaults in
            nonisolated(unsafe) var processIDs: [pid_t?] = []
            let controller = EventTapController(
                defaults: defaults, frontmostAppGate: Self.gate(frontmost: "com.apple.TextEdit"),
                focusedElement: FocusedElementResolver(
                    notificationCenter: NotificationCenter(), frontmostProcessID: 99_999),
                dispatchActions: { _, context in processIDs.append(context.processID) })
            _ = controller.handleKeyDown(try keyDown(kVK_Escape))  // enter Normal

            _ = controller.handleKeyDown(try keyDown(kVK_ANSI_H))

            #expect(processIDs == [99_999], "the app the resolver is observing is the read target")
        }
    }

    /// No app to read, no pid.
    @Test(
        "With no observed app, the pid is carried as nil",
        .enabled("the keycode↔character expectations hold only on QWERTY-family layouts") {
            await isQwertyLayout()
        }
    )
    func replaceCarriesNilProcessIDWithoutObservedApp() throws {
        try withTemporaryDefaults { defaults in
            nonisolated(unsafe) var processIDs: [pid_t?] = []
            let controller = EventTapController(
                defaults: defaults, frontmostAppGate: Self.gate(frontmost: "com.apple.TextEdit"),
                focusedElement: FocusedElementResolver(
                    notificationCenter: NotificationCenter(), frontmostProcessID: nil),
                dispatchActions: { _, context in processIDs.append(context.processID) })
            _ = controller.handleKeyDown(try keyDown(kVK_Escape))  // enter Normal

            _ = controller.handleKeyDown(try keyDown(kVK_ANSI_H))

            #expect(processIDs == [nil])
        }
    }

    /// The bundle id is carried at the same place — it is how execution logs identify the app, so if the
    /// wiring breaks those logs only ever say "unknown app" (a silent failure).
    @Test(
        "The dispatch payload carries the frontmost app's bundle id",
        .enabled("the keycode↔character expectations hold only on QWERTY-family layouts") {
            await isQwertyLayout()
        }
    )
    func replaceCarriesFrontmostBundleID() throws {
        try withTemporaryDefaults { defaults in
            nonisolated(unsafe) var bundleIDs: [String?] = []
            let gate = Self.gate(frontmost: "com.apple.TextEdit")
            let controller = EventTapController(
                defaults: defaults, frontmostAppGate: gate,
                dispatchActions: { _, context in bundleIDs.append(context.bundleID) })
            _ = controller.handleKeyDown(try keyDown(kVK_Escape))  // enter Normal

            _ = controller.handleKeyDown(try keyDown(kVK_ANSI_H))
            #expect(bundleIDs == ["com.apple.TextEdit"])

            gate.update(bundleID: nil)
            _ = controller.handleKeyDown(try keyDown(kVK_ANSI_H))
            #expect(bundleIDs == ["com.apple.TextEdit", nil], "with no frontmost app there is no label either")
        }
    }

    /// In a gated app motion keys do not run either — not a "dead key" that is swallowed and then blocked
    /// from running, but one that never reaches the engine, so the original h is delivered to the app as is.
    @Test(
        "While gated, a motion key's original passes through and the sink stays quiet",
        .enabled("the keycode↔character expectations hold only on QWERTY-family layouts") {
            await isQwertyLayout()
        }
    )
    func gatedMotionKeyIsNotDispatched() throws {
        try withTemporaryDefaults { defaults in
            nonisolated(unsafe) var dispatched: [[VimAction]] = []
            let gate = Self.gate(
                frontmost: "com.apple.TextEdit", disabled: ["com.mitchellh.ghostty"])
            let controller = EventTapController(
                defaults: defaults, frontmostAppGate: gate,
                dispatchActions: { actions, _ in dispatched.append(actions) })
            _ = controller.handleKeyDown(try keyDown(kVK_Escape))  // enter Normal
            gate.update(bundleID: "com.mitchellh.ghostty")

            #expect(controller.handleKeyDown(try keyDown(kVK_ANSI_H)) != nil)
            #expect(dispatched.isEmpty)
        }
    }

    /// Pass-through (Insert typing) and swallow (mode transition) have nothing to execute — if the sink
    /// were called, posting an empty sequence would round-trip the queue on every key press.
    @Test("passthrough and swallow do not call the execution sink")
    func nonReplaceDecisionsDoNotDispatch() throws {
        try withTemporaryDefaults { defaults in
            nonisolated(unsafe) var dispatched: [[VimAction]] = []
            let controller = EventTapController(
                defaults: defaults, frontmostAppGate: Self.gate(frontmost: "com.apple.TextEdit"),
                dispatchActions: { actions, _ in dispatched.append(actions) })

            let space = try keyDown(kVK_Space)
            let escape = try keyDown(kVK_Escape)
            #expect(controller.handleKeyDown(space) != nil, "Insert typing passes through")
            #expect(controller.handleKeyDown(escape) == nil, "Esc is swallowed")

            #expect(dispatched.isEmpty)
        }
    }

    /// With the master toggle off everything passes through before translation — pins that off really
    /// cuts output too once the execution path is attached (off passing input through while execution
    /// remains is the worst combination).
    @Test("While the toggle is off the execution sink is not called")
    func disabledInterceptionDoesNotDispatch() throws {
        try withTemporaryDefaults { defaults in
            nonisolated(unsafe) var dispatched: [[VimAction]] = []
            let controller = EventTapController(
                defaults: defaults, frontmostAppGate: Self.gate(frontmost: "com.apple.TextEdit"),
                dispatchActions: { actions, _ in dispatched.append(actions) })
            _ = controller.handleKeyDown(try keyDown(kVK_Escape))  // enter Normal
            controller.isInterceptionEnabled = false

            #expect(controller.handleKeyDown(try keyDown(kVK_Escape)) != nil)
            #expect(dispatched.isEmpty)
        }
    }
}

/// Wiring on the side that **raises** the execution abort latch. Nothing consumes it until the editing
/// code is rebuilt.
///
/// A missed invalidation point is a silent failure: the document keeps changing after the kill switch,
/// output continues after the toggle is turned off, or typing during a burst reverses the order. All of
/// these show up only on a real device, so they are pinned here as a contract.
@MainActor
struct ExecutionAbortWiringTests {
    private static func controller(_ defaults: UserDefaults) -> EventTapController {
        EventTapController(
            defaults: defaults,
            frontmostAppGate: FrontmostAppGate(
                notificationCenter: NotificationCenter(), frontmostBundleID: "com.apple.TextEdit"),
            dispatchActions: { _, _ in })
    }

    /// **The single most important case**: synthetic events we post come back through the tap. If they
    /// raised the latch, a burst would cut itself off right after its first chunk — which is why
    /// invalidation must come **after** the marker guard.
    @Test("A marked synthetic event does not abort execution")
    func markedSyntheticEventDoesNotAbort() throws {
        try withTemporaryDefaults { defaults in
            let controller = Self.controller(defaults)
            let run = controller.executionAbort.beginRun()

            let synthetic = try keyDown(kVK_ANSI_H)
            SyntheticEventMarker.mark(synthetic)
            #expect(controller.handleKeyDown(synthetic) != nil, "synthetic events pass through")

            #expect(controller.executionAbort.isCurrent(run), "our own output must not cut off our own burst")
        }
    }

    /// Regardless of decision kind — in the proven order reversal (`i` + `abc` during `9999j`) the `abc`
    /// is a passthrough, so looking only at replace would miss the goal.
    @Test("Any user key — passthrough, swallow or replace — aborts execution")
    func anyUserKeyAbortsInFlightExecution() throws {
        try withTemporaryDefaults { defaults in
            let controller = Self.controller(defaults)

            // passthrough (Insert typing)
            let space = try keyDown(kVK_Space)
            var run = controller.executionAbort.beginRun()
            #expect(controller.handleKeyDown(space) != nil)
            #expect(!controller.executionAbort.isCurrent(run))

            // swallow (Esc — enter Normal)
            let escape = try keyDown(kVK_Escape)
            run = controller.executionAbort.beginRun()
            #expect(controller.handleKeyDown(escape) == nil)
            #expect(!controller.executionAbort.isCurrent(run))
        }
    }

    /// If off only passed input through and let output already going out drain to the end, the result
    /// would be "turned off, but the document keeps changing".
    @Test("Master toggle off aborts the execution being posted")
    func togglingOffAbortsInFlightExecution() throws {
        try withTemporaryDefaults { defaults in
            let controller = Self.controller(defaults)
            let run = controller.executionAbort.beginRun()

            controller.isInterceptionEnabled = false

            #expect(!controller.executionAbort.isCurrent(run))
        }
    }

    /// The kill switch limit proven in stage 0 — firing was immediate, but events already posted drained
    /// to the end. This wiring closes that window.
    @Test("The kill switch aborts the execution being posted")
    func killSwitchAbortsInFlightExecution() throws {
        try withTemporaryDefaults { defaults in
            let controller = Self.controller(defaults)
            let run = controller.executionAbort.beginRun()

            controller.triggerKillSwitch()

            #expect(!controller.executionAbort.isCurrent(run))
        }
    }
}
