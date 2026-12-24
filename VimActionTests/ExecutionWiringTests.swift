//
//  ExecutionWiringTests.swift
//  VimActionTests
//

import Carbon.HIToolbox
import Foundation
import Testing
import os
import VimEngine
@testable import VimAction

/// The app gate and execution wiring — what the tap callback passes through and what it hands to
/// the executor, and how the outcome comes back.
///
/// Every test that looks at actions injects its own executor. The gate is also injected with an isolated `NotificationCenter`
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
            let executor = RecordingExecutor()
            let gate = Self.gate(
                frontmost: "com.mitchellh.ghostty", disabled: ["com.mitchellh.ghostty"])
            let controller = EventTapController(
                defaults: defaults, frontmostAppGate: gate,
                executor: executor)

            // A message on `#expect` leaves the `try` inside the macro expansion unhandled, so event
            // creation is always pulled out into its own statement.
            let gatedEscape = try keyDown(kVK_Escape)
            #expect(controller.handleKeyDown(gatedEscape) != nil, "Esc passes through while gated")
            #expect(controller.mode == .insert, "the engine never sees the key, so the mode is frozen")
            #expect(controller.runningAction == nil)
            #expect(executor.actions.isEmpty)

            gate.update(bundleID: "com.apple.TextEdit")

            let escape = try keyDown(kVK_Escape)
            #expect(controller.handleKeyDown(escape) == nil, "after release Esc is swallowed")
            #expect(controller.mode == .normal)
        }
    }

    /// The `.perform` wiring — the callback swallows the original (nil) and hands the action to
    /// the executor.
    @Test(
        "A Normal motion is swallowed, then its action goes to the executor",
        .enabled("the keycode↔character expectations hold only on QWERTY-family layouts") {
            await isQwertyLayout()
        }
    )
    func performHandsOverAction() async throws {
        try await withTemporaryDefaults { defaults in
            let executor = RecordingExecutor()
            let controller = EventTapController(
                defaults: defaults, frontmostAppGate: Self.gate(frontmost: "com.apple.TextEdit"),
                executor: executor)
            _ = controller.handleKeyDown(try keyDown(kVK_Escape))  // enter Normal

            let motionKey = try keyDown(kVK_ANSI_H)
            #expect(controller.handleKeyDown(motionKey) == nil, "the original h is swallowed")

            await controller.runningAction?.value
            #expect(executor.actions == [.move(.charLeft, count: 1)])
        }
    }

    /// The family is **read in the callback and carried in the target** — if the executor
    /// read the cache later, filtering would follow focus that moved in between. If the wiring
    /// breaks, the executor always sees the fallback whatever the resolver reports, a silent failure
    /// that kills filtering entirely.
    @Test(
        "The focus target carries the element family at the time of the key press",
        .enabled("the keycode↔character expectations hold only on QWERTY-family layouts") {
            await isQwertyLayout()
        }
    )
    func targetCarriesFocusedElementFamily() async throws {
        try await withTemporaryDefaults { defaults in
            let executor = RecordingExecutor()
            let resolver = FocusedElementResolver(
                notificationCenter: NotificationCenter(), frontmostProcessID: nil)
            let controller = EventTapController(
                defaults: defaults, frontmostAppGate: Self.gate(frontmost: "com.apple.TextEdit"),
                focusedElement: resolver,
                executor: executor)
            _ = controller.handleKeyDown(try keyDown(kVK_Escape))  // enter Normal

            _ = controller.handleKeyDown(try keyDown(kVK_ANSI_H))
            await controller.runningAction?.value
            #expect(
                executor.targets.map(\.inputBox) == [.yes],
                "a resolver that cannot read AX reports the fallback")

            resolver.update(family: .nonText)
            _ = controller.handleKeyDown(try keyDown(kVK_ANSI_H))
            await controller.runningAction?.value
            #expect(executor.targets.map(\.inputBox) == [.yes, .no])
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
        "The focus target carries the target app pid at the time of the key press",
        .enabled("the keycode↔character expectations hold only on QWERTY-family layouts") {
            await isQwertyLayout()
        }
    )
    func targetCarriesTargetProcessID() async throws {
        try await withTemporaryDefaults { defaults in
            let executor = RecordingExecutor()
            let controller = EventTapController(
                defaults: defaults, frontmostAppGate: Self.gate(frontmost: "com.apple.TextEdit"),
                focusedElement: FocusedElementResolver(
                    notificationCenter: NotificationCenter(), frontmostProcessID: 99_999),
                executor: executor)
            _ = controller.handleKeyDown(try keyDown(kVK_Escape))  // enter Normal

            _ = controller.handleKeyDown(try keyDown(kVK_ANSI_H))

            await controller.runningAction?.value
            #expect(executor.targets.map(\.processID) == [99_999], "the app the resolver is observing is the read target")
        }
    }

    /// No app to read, no pid.
    @Test(
        "With no observed app, the pid is carried as nil",
        .enabled("the keycode↔character expectations hold only on QWERTY-family layouts") {
            await isQwertyLayout()
        }
    )
    func targetCarriesNilProcessIDWithoutObservedApp() async throws {
        try await withTemporaryDefaults { defaults in
            let executor = RecordingExecutor()
            let controller = EventTapController(
                defaults: defaults, frontmostAppGate: Self.gate(frontmost: "com.apple.TextEdit"),
                focusedElement: FocusedElementResolver(
                    notificationCenter: NotificationCenter(), frontmostProcessID: nil),
                executor: executor)
            _ = controller.handleKeyDown(try keyDown(kVK_Escape))  // enter Normal

            _ = controller.handleKeyDown(try keyDown(kVK_ANSI_H))

            await controller.runningAction?.value
            #expect(executor.targets.map(\.processID) == [nil])
        }
    }

    /// The bundle id is carried at the same place — it is how execution logs identify the app, so if the
    /// wiring breaks those logs only ever say "unknown app" (a silent failure).
    @Test(
        "The focus target carries the frontmost app's bundle id",
        .enabled("the keycode↔character expectations hold only on QWERTY-family layouts") {
            await isQwertyLayout()
        }
    )
    func targetCarriesFrontmostBundleID() async throws {
        try await withTemporaryDefaults { defaults in
            let executor = RecordingExecutor()
            let gate = Self.gate(frontmost: "com.apple.TextEdit")
            let controller = EventTapController(
                defaults: defaults, frontmostAppGate: gate,
                executor: executor)
            _ = controller.handleKeyDown(try keyDown(kVK_Escape))  // enter Normal

            _ = controller.handleKeyDown(try keyDown(kVK_ANSI_H))
            await controller.runningAction?.value
            #expect(executor.targets.map(\.bundleID) == ["com.apple.TextEdit"])

            gate.update(bundleID: nil)
            _ = controller.handleKeyDown(try keyDown(kVK_ANSI_H))
            await controller.runningAction?.value
            #expect(
                executor.targets.map(\.bundleID) == ["com.apple.TextEdit", nil],
                "with no frontmost app there is no label either")
        }
    }

    /// In a gated app motion keys do not run either — not a "dead key" that is swallowed and then blocked
    /// from running, but one that never reaches the engine, so the original h is delivered to the app as is.
    @Test(
        "While gated, a motion key's original passes through and the executor stays quiet",
        .enabled("the keycode↔character expectations hold only on QWERTY-family layouts") {
            await isQwertyLayout()
        }
    )
    func gatedMotionKeyIsNotDispatched() throws {
        try withTemporaryDefaults { defaults in
            let executor = RecordingExecutor()
            let gate = Self.gate(
                frontmost: "com.apple.TextEdit", disabled: ["com.mitchellh.ghostty"])
            let controller = EventTapController(
                defaults: defaults, frontmostAppGate: gate,
                executor: executor)
            _ = controller.handleKeyDown(try keyDown(kVK_Escape))  // enter Normal
            gate.update(bundleID: "com.mitchellh.ghostty")

            #expect(controller.handleKeyDown(try keyDown(kVK_ANSI_H)) != nil)
            #expect(controller.runningAction == nil)
            #expect(executor.actions.isEmpty)
        }
    }

    /// Pass-through (Insert typing) and swallow (mode transition) have nothing to execute.
    @Test("passthrough and swallow do not call the executor")
    func nonReplaceDecisionsDoNotDispatch() throws {
        try withTemporaryDefaults { defaults in
            let executor = RecordingExecutor()
            let controller = EventTapController(
                defaults: defaults, frontmostAppGate: Self.gate(frontmost: "com.apple.TextEdit"),
                executor: executor)

            let space = try keyDown(kVK_Space)
            let escape = try keyDown(kVK_Escape)
            #expect(controller.handleKeyDown(space) != nil, "Insert typing passes through")
            #expect(controller.handleKeyDown(escape) == nil, "Esc is swallowed")

            #expect(controller.runningAction == nil)
            #expect(executor.actions.isEmpty)
        }
    }

    /// With the master toggle off everything passes through before translation — pins that off really
    /// cuts output too once the execution path is attached (off passing input through while execution
    /// remains is the worst combination).
    @Test("While the toggle is off the executor is not called")
    func disabledInterceptionDoesNotDispatch() throws {
        try withTemporaryDefaults { defaults in
            let executor = RecordingExecutor()
            let controller = EventTapController(
                defaults: defaults, frontmostAppGate: Self.gate(frontmost: "com.apple.TextEdit"),
                executor: executor)
            _ = controller.handleKeyDown(try keyDown(kVK_Escape))  // enter Normal
            controller.isInterceptionEnabled = false

            #expect(controller.handleKeyDown(try keyDown(kVK_Escape)) != nil)
            #expect(controller.runningAction == nil)
            #expect(executor.actions.isEmpty)
        }
    }
}

/// How an action's outcome comes back: it reaches the engine, and only then does the mode change.
@MainActor
@Suite(
    .timeLimit(.minutes(1)),
    .enabled("the keycode↔character expectations hold only on QWERTY-family layouts") {
        await isQwertyLayout()
    })
struct ActionOutcomeWiringTests {
    /// A controller already in Normal mode.
    private static func normalController(
        _ defaults: UserDefaults, executor: any ActionPerforming = PlaceholderExecutor()
    ) throws -> EventTapController {
        let controller = EventTapController(
            defaults: defaults,
            frontmostAppGate: FrontmostAppGate(
                notificationCenter: NotificationCenter(), frontmostBundleID: "com.apple.TextEdit"),
            executor: executor)
        _ = controller.handleKeyDown(try keyDown(kVK_Escape))
        return controller
    }

    private static func type(_ strokes: [KeyStroke], into controller: EventTapController) throws {
        for stroke in strokes {
            #expect(controller.handleKeyDown(try keyDown(Int(stroke.keyCode), stroke.flags)) == nil)
        }
    }

    private nonisolated static let cc = [KeyStroke(kVK_ANSI_C), KeyStroke(kVK_ANSI_C)]

    @Test(
        "With the placeholder executor, a command that needs an edit stays in Normal",
        arguments: [
            [KeyStroke(kVK_ANSI_A)], [KeyStroke(kVK_ANSI_A, .maskShift)],
            [KeyStroke(kVK_ANSI_I, .maskShift)],
            [KeyStroke(kVK_ANSI_O)], [KeyStroke(kVK_ANSI_O, .maskShift)],
            [KeyStroke(kVK_ANSI_S)], [KeyStroke(kVK_ANSI_S, .maskShift)],
            [KeyStroke(kVK_ANSI_C, .maskShift)], cc,
            [KeyStroke(kVK_ANSI_C), KeyStroke(kVK_ANSI_I), KeyStroke(kVK_ANSI_W)],
            [KeyStroke(kVK_ANSI_C), KeyStroke(kVK_ANSI_I), KeyStroke(kVK_ANSI_Quote, .maskShift)],
            [KeyStroke(kVK_ANSI_V)], [KeyStroke(kVK_ANSI_V, .maskShift)],
            [KeyStroke(kVK_ANSI_X)], [KeyStroke(kVK_ANSI_P)],
        ])
    func placeholderStaysInNormal(_ strokes: [KeyStroke]) async throws {
        try await withTemporaryDefaults { defaults in
            let controller = try Self.normalController(defaults)
            try Self.type(strokes, into: controller)

            let action = try #require(controller.runningAction, "the command must reach the executor")
            await action.value

            #expect(controller.mode == .normal)
            #expect(controller.runningAction == nil)
        }
    }

    @Test("Plain i enters Insert without an action")
    func plainInsertNeedsNoAction() throws {
        try withTemporaryDefaults { defaults in
            let controller = try Self.normalController(defaults)
            try Self.type([KeyStroke(kVK_ANSI_I)], into: controller)
            #expect(controller.mode == .insert)
            #expect(controller.runningAction == nil)
        }
    }

    @Test("The mode changes when the outcome arrives, not when the key is pressed")
    func modeFollowsOutcome() async throws {
        try await withTemporaryDefaults { defaults in
            let controller = try Self.normalController(defaults, executor: RecordingExecutor(.done))
            try Self.type(Self.cc, into: controller)
            #expect(controller.mode == .normal, "the outcome isn't known yet")

            await controller.runningAction?.value
            #expect(controller.mode == .insert)
        }
    }

    /// Waiting for an app on the main thread would hold up the tap callback, and macOS switches off a tap
    /// that is too slow.
    @Test("The executor runs off the main thread")
    func executorRunsOffMain() async throws {
        try await withTemporaryDefaults { defaults in
            let executor = RecordingExecutor()
            let controller = try Self.normalController(defaults, executor: executor)
            try Self.type([KeyStroke(kVK_ANSI_X)], into: controller)
            await controller.runningAction?.value
            #expect(executor.calls.map(\.isOnMainThread) == [false])
        }
    }

    /// The late outcome is `done`, and a second command is waiting when it arrives: applied to the wrong
    /// command, it would enter Insert before that command's edit has happened.
    @Test("A reset stops the running action and ignores its outcome")
    func resetIgnoresLateOutcome() async throws {
        try await withTemporaryDefaults { defaults in
            let (firstStarted, reportStart) = AsyncStream<Void>.makeStream()
            let (release, continuation) = AsyncStream<Void>.makeStream()
            let wasCancelled = OSAllocatedUnfairLock(initialState: false)
            let executor = RecordingExecutor { index in
                if index == 0 {
                    reportStart.finish()
                    // Ends only through cancellation.
                    for await _ in AsyncStream<Void>.makeStream().stream {}
                    wasCancelled.withLock { $0 = Task.isCancelled }
                } else {
                    for await _ in release {}
                }
                return .done
            }
            let controller = try Self.normalController(defaults, executor: executor)
            try Self.type(Self.cc, into: controller)
            let first = try #require(controller.runningAction)
            for await _ in firstStarted {}

            controller.isNormalModeEscapeEnabled.toggle()  // resets the engine
            #expect(controller.mode == .insert)
            _ = controller.handleKeyDown(try keyDown(kVK_Escape))
            try Self.type(Self.cc, into: controller)
            let second = try #require(controller.runningAction)

            await first.value
            #expect(controller.mode == .normal)
            #expect(controller.runningAction != nil, "the second command is still waiting")

            continuation.finish()
            await second.value
            #expect(controller.mode == .insert)
            #expect(wasCancelled.withLock { $0 })
        }
    }

    @Test("An action cancelled before it started never reaches the executor")
    func resetBeforeStartSkipsTheExecutor() async throws {
        try await withTemporaryDefaults { defaults in
            let executor = RecordingExecutor()
            let controller = try Self.normalController(defaults, executor: executor)
            try Self.type(Self.cc, into: controller)
            let action = try #require(controller.runningAction)

            controller.isInterceptionEnabled = false
            await action.value

            #expect(executor.actions.isEmpty)
            #expect(controller.mode == .insert)
        }
    }

    @Test("Only failed outcomes count towards the limit that turns interception off")
    func failedOutcomesAreReported() async throws {
        for (outcome, staysOn) in [(ActionOutcome.unsupported, true), (.failed("test"), false)] {
            try await withTemporaryDefaults { defaults in
                let controller = try Self.normalController(
                    defaults, executor: RecordingExecutor(outcome))
                for _ in 0..<FailureBurstCounter.defaultThreshold {
                    try Self.type([KeyStroke(kVK_ANSI_X)], into: controller)
                    await controller.runningAction?.value
                }
                #expect(controller.isInterceptionEnabled == staysOn, "\(outcome)")
            }
        }
    }
}

/// What the resolver's families mean as a focus target.
struct FocusTargetFamilyTests {
    @Test(
        "Family → input box and single line",
        arguments: [
            (ElementFamily.textArea, FocusTarget.InputBox.yes, false),
            (.textField, .yes, true),
            (.nonText, .no, false),
            (.unresolved, .unknown, false),
        ])
    func mapsFamily(_ family: ElementFamily, _ inputBox: FocusTarget.InputBox, _ isSingleLine: Bool) {
        #expect(
            FocusTarget(family: family, processID: 1, bundleID: "a.b")
                == FocusTarget(
                    processID: 1, bundleID: "a.b", inputBox: inputBox, editPath: .unknown,
                    isSingleLine: isSingleLine))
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
                notificationCenter: NotificationCenter(), frontmostBundleID: "com.apple.TextEdit"))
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
    /// is a passthrough, so looking only at actions would miss the goal.
    @Test("Any user key — passthrough, swallow or perform — aborts execution")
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
