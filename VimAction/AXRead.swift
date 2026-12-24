//
//  AXRead.swift
//  VimAction
//

import ApplicationServices

/// The single entry point for AX reads. Having one type is itself the contract: if the timeout
/// differed per path, there would be no way to audit that "one 50ms constant" holds in code.
nonisolated enum AXRead {
    /// AX messaging timeout — **one constant regardless of path**.
    ///
    /// What keeps the tap alive is not this value but **placement**: AX calls never run on the
    /// callback or the main thread (the resolver uses its dedicated queue), so the cap is only a
    /// breaker that stops a pathological stall from holding a queue. The value rests on
    /// measurement — cold successes take 19–35ms, warm normal reads at most 16ms (Notion
    /// `selectedRange`), and a failing return is bounded at cap+2ms. An earlier 3ms hard cap was
    /// rejected because it killed even warm normal reads (`20260802_ax-reads-off-main-50ms-timeout.md`).
    static let messagingTimeout: Float = 0.05

    /// The app's currently focused element. The timeout is set on both the app and the element.
    ///
    /// **The rule is to take only a pid**: no `AXUIElement` crosses a queue boundary, so a
    /// non-`Sendable` value never crosses isolation in the first place (the same rule as the
    /// CGEvent contract of `ActionExecutor`). The element is created on the calling queue and used
    /// only within that queue.
    static func focusedElement(ofProcess processID: pid_t) -> AXUIElement? {
        let application = applicationElement(ofProcess: processID)
        var value: CFTypeRef?
        guard
            AXUIElementCopyAttributeValue(
                application, kAXFocusedUIElementAttribute as CFString, &value) == .success,
            let value, CFGetTypeID(value) == AXUIElementGetTypeID()
        else {
            return nil
        }
        let element = (value as! AXUIElement)
        AXUIElementSetMessagingTimeout(element, messagingTimeout)
        return element
    }

    /// The application-level element — creation and timeout setup in one place.
    static func applicationElement(ofProcess processID: pid_t) -> AXUIElement {
        let application = AXUIElementCreateApplication(processID)
        AXUIElementSetMessagingTimeout(application, messagingTimeout)
        return application
    }

    /// Attribute value lookup — every failure is a single `nil`. Callers have no reason to branch on
    /// the error code: the resolver has exactly one fallback (`.textArea`).
    static func copyValue(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success
        else {
            return nil
        }
        return value
    }
}
