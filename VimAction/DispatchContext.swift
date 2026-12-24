//
//  DispatchContext.swift
//  VimAction
//

import Foundation

/// **A snapshot of the context at the moment of key input**, carried to the execution sink:
/// element family, target app pid and frontmost app bundle id.
///
/// The callback (main) reads it from the caches and passes it as a value: if the sink read the
/// caches later, on another queue, focus or the frontmost app might have moved in between. Another
/// point is that the sink signature (2 arguments) stays the same as fields grow, so existing test
/// closures do not break.
nonisolated struct DispatchContext: Equatable, Sendable {
    var family: ElementFamily = .textArea
    /// Target app of AX reads made while executing. **The rule is to carry only the pid**: the
    /// executing queue builds the `AXUIElement` from this value, so no non-`Sendable` value crosses
    /// isolation (`20260802_ax-reads-off-main-50ms-timeout.md`).
    ///
    /// Its source being `FocusedElementResolver` is also part of the contract: it must match the
    /// owner of the focused element, so `family` and the pid never point at different apps.
    var processID: pid_t?
    /// How logs identify the app. The source is `FrontmostAppGate`, not the resolver that supplies
    /// `processID`: this value is a log label, not a read or write target.
    var bundleID: String?
}
