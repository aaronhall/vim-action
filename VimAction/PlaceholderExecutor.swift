//
//  PlaceholderExecutor.swift
//  VimAction
//

import os
import VimEngine

/// Stands in until the editing code is rebuilt: it changes nothing and says so, which keeps the engine in
/// Normal mode.
nonisolated struct PlaceholderExecutor: ActionPerforming {
    func perform(_ action: VimAction, on target: FocusTarget) async -> ActionOutcome {
        Logger.eventTap.debug("no editing yet — dropped \(String(describing: action), privacy: .public)")
        return .unsupported
    }
}
