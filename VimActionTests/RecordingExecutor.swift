//
//  RecordingExecutor.swift
//  VimActionTests
//

import Darwin
import os
import VimEngine

/// Records what the controller hands over and answers with a fixed outcome, or with whatever `respond` returns.
nonisolated final class RecordingExecutor: ActionPerforming {
    struct Call: Equatable, Sendable {
        let action: VimAction
        let target: FocusTarget
        let isOnMainThread: Bool
    }

    private let recorded = OSAllocatedUnfairLock<[Call]>(initialState: [])
    private let respond: @Sendable (_ callIndex: Int) async -> ActionOutcome

    init(respond: @escaping @Sendable (_ callIndex: Int) async -> ActionOutcome) {
        self.respond = respond
    }

    convenience init(_ outcome: ActionOutcome = .done) {
        self.init { _ in outcome }
    }

    var calls: [Call] { recorded.withLock { $0 } }
    var actions: [VimAction] { calls.map(\.action) }
    var targets: [FocusTarget] { calls.map(\.target) }

    func perform(_ action: VimAction, on target: FocusTarget) async -> ActionOutcome {
        let call = Call(action: action, target: target, isOnMainThread: pthread_main_np() != 0)
        let index = recorded.withLock { calls in
            calls.append(call)
            return calls.count - 1
        }
        return await respond(index)
    }
}
