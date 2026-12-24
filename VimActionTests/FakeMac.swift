//
//  FakeMac.swift
//  VimActionTests
//

import Carbon.HIToolbox
import CoreGraphics
import Foundation
import Testing
import os
import VimEngine
@testable import VimAction

/// An executor that a test finishes by hand. Like a real one, it sends its edit, a `Cmd-X`, right before it
/// answers `done`, and gives up when it's cancelled.
nonisolated final class HandDrivenExecutor: ActionPerforming {
    private struct State {
        var actions: [VimAction] = []
        var answer: AsyncStream<ActionOutcome>.Continuation?
        var cancelCount = 0
    }

    private let state = OSAllocatedUnfairLock(initialState: State())
    private let output: ActionExecutor

    init(output: ActionExecutor) {
        self.output = output
    }

    var actions: [VimAction] { state.withLock { $0.actions } }
    /// Goes up inside the call that cancels, before that call returns.
    var cancelCount: Int { state.withLock { $0.cancelCount } }

    func perform(_ action: VimAction, on target: FocusTarget) async -> ActionOutcome {
        let (answers, answer) = AsyncStream<ActionOutcome>.makeStream()
        return await withTaskCancellationHandler {
            // Only in here, where a cancel is sure to be counted at once: a test that waits for the action
            // may cancel it right after.
            state.withLock {
                $0.actions.append(action)
                $0.answer = answer
            }
            for await outcome in answers {
                if outcome == .done, let edit = CGEvent(
                    keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_ANSI_X), keyDown: true)
                {
                    edit.flags = .maskCommand
                    output.post([edit])
                }
                return outcome
            }
            return .failed("stopped")
        } onCancel: {
            state.withLock { $0.cancelCount += 1 }
        }
    }

    func answer(_ outcome: ActionOutcome) {
        state.withLock { $0.answer }?.yield(outcome)
    }
}

/// The parts of macOS around a controller: the event queue that posted events go through, and an app that
/// notes what reaches it. Posted events stay in the queue until the test delivers them, so a test can press
/// keys in between, which is where the order can go wrong.
@MainActor
final class FakeMac {
    /// An event as the app gets it.
    struct Arrival: Equatable, CustomStringConvertible {
        var type: CGEventType = .keyDown
        let keyCode: Int
        var flags: CGEventFlags = []

        /// The edit that `HandDrivenExecutor` sends.
        static let edit = Arrival(keyCode: kVK_ANSI_X, flags: .maskCommand)
        static func press(_ keyCode: Int, _ flags: CGEventFlags = []) -> [Arrival] {
            [Arrival(keyCode: keyCode, flags: flags), Arrival(type: .keyUp, keyCode: keyCode, flags: flags)]
        }

        var description: String { "\(type == .keyUp ? "up" : "down") \(keyCode) \(flags.rawValue)" }
    }

    let controller: EventTapController
    let executor: HandDrivenExecutor
    let clock = ManualClock()
    let gate = FrontmostAppGate(
        notificationCenter: NotificationCenter(), frontmostBundleID: "com.apple.TextEdit",
        disabledBundleIDs: ["com.mitchellh.ghostty"])
    private(set) var arrivals: [Arrival] = []

    /// Events are posted from the executor's thread too, hence the lock.
    private nonisolated let queue = OSAllocatedUnfairLock<[CGEvent]>(uncheckedState: [])

    /// Starts in Normal mode.
    init(_ defaults: UserDefaults) throws {
        let sender = ActionExecutor { [queue] event in
            queue.withLockUnchecked { $0.append(event) }
        }
        executor = HandDrivenExecutor(output: sender)
        controller = EventTapController(
            defaults: defaults, frontmostAppGate: gate, executor: executor, sender: sender, clock: clock)
        try press(kVK_Escape)
    }

    var postedCount: Int { queue.withLockUnchecked { $0.count } }

    func press(_ keyCode: Int, _ flags: CGEventFlags = [], isRepeat: Bool = false) throws {
        let event = try keyDown(keyCode, flags)
        event.setIntegerValueField(.keyboardEventAutorepeat, value: isRepeat ? 1 : 0)
        pass(event, through: controller.handleKeyDown)
    }

    func press(_ keyCodes: [Int]) throws {
        for keyCode in keyCodes { try press(keyCode) }
    }

    /// Lets everything posted so far go through the tap, and whatever gets posted because of that.
    func deliver() {
        while let event = queue.withLockUnchecked({ $0.isEmpty ? nil : $0.removeFirst() }) {
            switch event.type {
            case .keyDown: pass(event, through: controller.handleKeyDown)
            case .flagsChanged: pass(event, through: controller.handleFlagsChanged)
            default: arrivals.append(Self.arrival(event))  // the tap doesn't listen to anything else
            }
        }
    }

    /// Waits until the executor has got `count` actions in all.
    func waitForAction(_ count: Int = 1) async {
        while executor.actions.count < count { await Task.yield() }
    }

    /// Finishes the running action and waits until the controller has dealt with the outcome.
    func finishAction(_ count: Int = 1, _ outcome: ActionOutcome = .done) async throws {
        await waitForAction(count)
        let action = try #require(controller.runningAction)
        executor.answer(outcome)
        await action.value
    }

    private func pass(_ event: CGEvent, through tap: (CGEvent) -> Unmanaged<CGEvent>?) {
        if tap(event) != nil { arrivals.append(Self.arrival(event)) }
    }

    private static func arrival(_ event: CGEvent) -> Arrival {
        Arrival(
            type: event.type, keyCode: Int(event.getIntegerValueField(.keyboardEventKeycode)),
            flags: event.flags.intersection([.maskShift, .maskCommand, .maskControl, .maskAlternate]))
    }
}
