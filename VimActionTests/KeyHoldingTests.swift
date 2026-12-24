//
//  KeyHoldingTests.swift
//  VimActionTests
//

import Carbon.HIToolbox
import CoreGraphics
import Foundation
import Testing
import os
import VimEngine
@testable import VimAction

/// How the controller carries out what `KeySequencer` decides. The rules themselves and the timing are
/// covered by the tests of `VimActionCore`; here it's about real events, the tap, tasks and threads.
@MainActor
@Suite(
    .timeLimit(.minutes(1)),
    .enabled("the keycode↔character expectations hold only on QWERTY-family layouts") {
        await isQwertyLayout()
    })
struct KeyHoldingTests {
    private typealias Arrival = FakeMac.Arrival
    private static let ciw = [kVK_ANSI_C, kVK_ANSI_I, kVK_ANSI_W]
    private static let foo = [kVK_ANSI_F, kVK_ANSI_O, kVK_ANSI_O]
    private static let j = VimAction.move(.lineDown, count: 1)

    // MARK: - Order

    enum Window: CaseIterable {
        case whileTheActionRuns
        /// The outcome is known, but the edit hasn't been through the tap.
        case whileTheEditIsOnItsWay
        case afterwards
    }

    @Test("ciw then f: the edit reaches the app first, then the f", arguments: Window.allCases)
    func editComesBeforeTyping(_ window: Window) async throws {
        try await withTemporaryDefaults { defaults in
            let mac = try FakeMac(defaults)
            try mac.press(Self.ciw)
            if window == .whileTheActionRuns { try mac.press(kVK_ANSI_F) }
            try await mac.finishAction()
            if window == .whileTheEditIsOnItsWay { try mac.press(kVK_ANSI_F) }
            #expect(mac.arrivals.isEmpty)
            mac.deliver()
            if window == .afterwards { try mac.press(kVK_ANSI_F) }

            #expect(mac.arrivals.first == .edit)
            #expect(mac.arrivals.dropFirst().first == Arrival(keyCode: kVK_ANSI_F))
            #expect(mac.controller.mode == .insert)
        }
    }

    @Test("ciwfoo<Esc> with no gaps: the edit, then foo, and back in Normal")
    func wholeChangeTypedAhead() async throws {
        try await withTemporaryDefaults { defaults in
            let mac = try FakeMac(defaults)
            try mac.press(Self.ciw + Self.foo + [kVK_Escape])
            try await mac.finishAction()
            mac.deliver()
            #expect(mac.arrivals == [.edit] + Self.foo.flatMap { Arrival.press($0) })
            #expect(mac.controller.mode == .normal)
        }
    }

    @Test("xxx with no gaps: three actions, one after the other")
    func commandsTypedAhead() async throws {
        try await withTemporaryDefaults { defaults in
            let mac = try FakeMac(defaults)
            try mac.press([kVK_ANSI_X, kVK_ANSI_X, kVK_ANSI_X])
            for count in 1...3 {
                try await mac.finishAction(count)
                #expect(mac.executor.actions.count == count, "the next one waits for this one's edit")
                mac.deliver()
            }
            #expect(mac.arrivals == [.edit, .edit, .edit])
        }
    }

    // MARK: - Events

    @Test("A held key is sent as it was typed, with a key-up of its own")
    func heldKeyKeepsItsProperties() async throws {
        try await withTemporaryDefaults { defaults in
            let mac = try FakeMac(defaults)
            try mac.press(Self.ciw)
            try mac.press(kVK_ANSI_F, .maskShift)
            try mac.press(kVK_LeftArrow)  // a key the engine has no name for
            try mac.press(kVK_ANSI_V, .maskCommand)
            try await mac.finishAction()
            mac.deliver()
            #expect(
                mac.arrivals == [.edit] + Arrival.press(kVK_ANSI_F, .maskShift)
                    + Arrival.press(kVK_LeftArrow) + Arrival.press(kVK_ANSI_V, .maskCommand))
        }
    }

    @Test("With no action running, the original event passes and nothing is sent or timed")
    func idleKeysPassUntouched() throws {
        try withTemporaryDefaults { defaults in
            let mac = try FakeMac(defaults)
            try mac.press(kVK_ANSI_I)
            for isRepeat in [false, true] {
                let event = try keyDown(kVK_ANSI_F)
                event.setIntegerValueField(.keyboardEventAutorepeat, value: isRepeat ? 1 : 0)
                let result = try #require(mac.controller.handleKeyDown(event))
                #expect(result.takeUnretainedValue() === event)
                #expect(!SyntheticEventMarker.isMarked(event))
            }
            #expect(mac.postedCount == 0)
            #expect(mac.clock.sleeperCount == 0)
        }
    }

    @Test("Repeats from a held-down key are dropped while an action runs")
    func repeatsAreDroppedWhileHolding() async throws {
        try await withTemporaryDefaults { defaults in
            let mac = try FakeMac(defaults)
            try mac.press(kVK_ANSI_J)
            for _ in 0..<5 { try mac.press(kVK_ANSI_J, isRepeat: true) }
            try await mac.finishAction()
            mac.deliver()
            #expect(mac.executor.actions == [Self.j])
            #expect(mac.controller.runningAction == nil, "no repeat was waiting its turn")

            try mac.press(kVK_ANSI_J, isRepeat: true)
            await mac.waitForAction(2)
            #expect(mac.executor.actions == [Self.j, Self.j], "the next repeat counts again")
        }
    }

    @Test("Our own events are neither held nor taken for typing while an action runs")
    func ownEventsPassWhileAnActionRuns() async throws {
        try await withTemporaryDefaults { defaults in
            let mac = try FakeMac(defaults)
            try mac.press(kVK_ANSI_X)
            await mac.waitForAction()
            let own = try keyDown(kVK_Escape)
            SyntheticEventMarker.mark(own)
            #expect(mac.controller.handleKeyDown(own) != nil)
            #expect(mac.executor.cancelCount == 0)
        }
    }

    @Test("Fences are kept from the app, real modifier events are not")
    func onlyFencesAreCaught() throws {
        try withTemporaryDefaults { defaults in
            let mac = try FakeMac(defaults)
            var fences: [CGEvent] = []
            ActionExecutor { fences.append($0) }.postFence(77)
            let fence = try #require(fences.first)
            #expect(mac.controller.handleFlagsChanged(fence) == nil, "also one nobody waits for")

            let shift = try keyDown(kVK_Shift, .maskShift)
            shift.type = .flagsChanged
            #expect(mac.controller.handleFlagsChanged(shift) != nil)
        }
    }

    // MARK: - Time limits

    @Test("No outcome in time: the action is cancelled, counts as failed, and typing goes on")
    func missingOutcomeIsGivenUpOn() async throws {
        try await withTemporaryDefaults { defaults in
            let mac = try FakeMac(defaults)
            try mac.press([kVK_ANSI_X, kVK_ANSI_J])
            await mac.waitForAction()
            let action = try #require(mac.controller.runningAction)
            await mac.clock.waitForSleeper()

            mac.clock.advance(by: .milliseconds(499))
            #expect(mac.executor.cancelCount == 0)
            mac.clock.advance(by: .milliseconds(1))
            // Nobody answers for it, so it only ends if it's cancelled. Until then nothing else may start.
            await action.value
            #expect(mac.executor.cancelCount == 1)
            #expect(mac.executor.actions.count == 1)

            mac.deliver()
            await mac.waitForAction(2)
            #expect(mac.executor.actions.last == Self.j)
            #expect(mac.controller.isInterceptionEnabled, "one failure is not a burst")
        }
    }

    @Test("A fence that never comes back doesn't keep the keys")
    func lostFenceIsGivenUpOn() async throws {
        try await withTemporaryDefaults { defaults in
            let mac = try FakeMac(defaults)
            try mac.press(Self.ciw)
            try await mac.finishAction()
            try mac.press(kVK_ANSI_F)
            let posted = mac.postedCount
            await mac.clock.waitForSleeper()
            mac.clock.advance(by: .milliseconds(100))
            while mac.postedCount == posted { await Task.yield() }

            mac.deliver()
            #expect(mac.arrivals == [.edit] + Arrival.press(kVK_ANSI_F))
        }
    }

    @Test("No timer is left behind once everything is done")
    func timersEnd() async throws {
        try await withTemporaryDefaults { defaults in
            let mac = try FakeMac(defaults)
            try mac.press(Self.ciw)
            await mac.clock.waitForSleeper()
            try await mac.finishAction()
            mac.deliver()
            while mac.clock.sleeperCount > 0 { await Task.yield() }
        }
    }

    // MARK: - Stopping

    @Test("Esc cancels a long counted command, and neither the app nor the failure count hears of it")
    func escapeCancelsLongCommand() async throws {
        try await withTemporaryDefaults { defaults in
            let mac = try FakeMac(defaults)
            for count in 1...FailureBurstCounter.defaultThreshold {
                try mac.press([kVK_ANSI_9, kVK_ANSI_9, kVK_ANSI_J])
                await mac.waitForAction(count)
                let action = try #require(mac.controller.runningAction)
                mac.clock.advance(by: .milliseconds(200))
                try mac.press(kVK_Escape)
                #expect(mac.executor.cancelCount == count)
                await action.value
                mac.deliver()
            }
            #expect(mac.arrivals.isEmpty)
            #expect(mac.controller.mode == .normal)
            #expect(mac.controller.isInterceptionEnabled)
        }
    }

    /// Everything up to the first `await` happens without giving the main thread a chance to run anything
    /// else, so this is what happens while it's stuck.
    @Test("The kill switch cancels the action at once and lets keys pass, without the main thread")
    func killSwitchCancelsWithoutMain() async throws {
        try await withTemporaryDefaults { defaults in
            let mac = try FakeMac(defaults)
            try mac.press(Self.ciw + Self.foo)
            await mac.waitForAction()

            mac.controller.triggerKillSwitch()
            #expect(mac.executor.cancelCount == 1)
            #expect(mac.controller.isInterceptionEnabled, "the main thread hasn't heard of it yet")
            try mac.press(kVK_ANSI_A)
            #expect(mac.arrivals == [Arrival(keyCode: kVK_ANSI_A)])
        }
    }

    @Test("The kill switch drops the held keys, in whatever order the outcome and the switch arrive",
        arguments: [ActionOutcome.done, .failed("test")])
    func killSwitchDropsHeldKeys(_ outcome: ActionOutcome) async throws {
        try await withTemporaryDefaults { defaults in
            let mac = try FakeMac(defaults)
            try mac.press(Self.ciw + Self.foo)
            await mac.waitForAction()
            let action = try #require(mac.controller.runningAction)
            mac.executor.answer(outcome)
            mac.controller.triggerKillSwitch()
            await action.value
            await withCheckedContinuation { continuation in
                DispatchQueue.main.async { continuation.resume() }
            }
            mac.deliver()

            #expect(!mac.controller.isInterceptionEnabled)
            #expect(mac.controller.mode == .insert)
            #expect(mac.arrivals.allSatisfy { $0 == .edit }, "nothing that was held")
        }
    }

    @Test("Turning interception off or changing a setting cancels the action and drops the held keys",
        arguments: [true, false])
    func resetDropsHeldKeys(turnOff: Bool) async throws {
        try await withTemporaryDefaults { defaults in
            let mac = try FakeMac(defaults)
            try mac.press(Self.ciw + Self.foo)
            await mac.waitForAction()
            let action = try #require(mac.controller.runningAction)

            if turnOff {
                mac.controller.isInterceptionEnabled = false
            } else {
                mac.controller.isNormalModeEscapeEnabled.toggle()
            }
            #expect(mac.executor.cancelCount == 1)
            try mac.press(kVK_ANSI_A)
            await action.value
            mac.deliver()
            #expect(mac.arrivals == [Arrival(keyCode: kVK_ANSI_A)])
        }
    }

    // MARK: - Apps

    @Test("Held keys are dropped if another app has the focus when the outcome arrives",
        arguments: ["com.apple.Notes", "com.mitchellh.ghostty"])
    func appSwitchDropsHeldKeys(newApp: String) async throws {
        try await withTemporaryDefaults { defaults in
            let mac = try FakeMac(defaults)
            try mac.press(Self.ciw + Self.foo)
            mac.gate.update(bundleID: newApp)
            try await mac.finishAction()
            mac.deliver()
            #expect(mac.arrivals == [.edit])
        }
    }

    @Test("In an app that is turned off, keys pass even while an action from another app still runs")
    func disabledAppIsNotHeldUp() async throws {
        try await withTemporaryDefaults { defaults in
            let mac = try FakeMac(defaults)
            try mac.press(kVK_ANSI_X)
            await mac.waitForAction()
            mac.gate.update(bundleID: "com.mitchellh.ghostty")
            try mac.press(kVK_ANSI_F)
            #expect(mac.arrivals == [Arrival(keyCode: kVK_ANSI_F)])
        }
    }
}
