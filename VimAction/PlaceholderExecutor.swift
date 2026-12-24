//
//  PlaceholderExecutor.swift
//  VimAction
//

import os
import VimEngine

/// The executor an `EventTapController` gets when none is given: it changes nothing and says so, which
/// keeps the engine in Normal mode. The app gives it `ShortcutExecutor` (see `AppState`), so a test that
/// forgets to inject one can't send real keys.
nonisolated struct PlaceholderExecutor: ActionPerforming {
    func perform(_ action: VimAction, on target: FocusTarget) async -> ActionOutcome {
        Logger.eventTap.debug("no executor — dropped \(String(describing: action), privacy: .public)")
        return .unsupported
    }
}
