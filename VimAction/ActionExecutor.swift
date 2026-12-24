//
//  ActionExecutor.swift
//  VimAction
//

import CoreGraphics

/// A private marker stamped on synthetic events. It is the only contract shared by the poster
/// (`ActionExecutor`) and the reader (the event tap).
///
/// **Drop the marker and the tap reinterprets its own output in an infinite loop** — the most
/// common cause of pathological loops in event-tap tools. So every post goes through
/// `ActionExecutor`, and marking happens only there (a bypass would make the invariant unauditable).
///
/// Type-level `nonisolated` — cuts this file's default isolation (`SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor`)
/// not only for the functions but also for `magic`. The tap callback that reads the marker does not
/// assume main isolation, so the marker must be stampable and readable from any thread.
nonisolated enum SyntheticEventMarker {
    /// Magic value carried in `.eventSourceUserData` — ASCII "VIMA". It only has to differ from
    /// the hardware-event default of 0, so the meaning is just for readability.
    static let magic: Int64 = 0x56_49_4D_41

    /// `fence` is the ID of a fence (see `ActionExecutor.postFence`), or 0 for any other event. It takes
    /// the upper half of the field, which holds 64 bits.
    static func mark(_ event: CGEvent, fence: UInt32 = 0) {
        event.setIntegerValueField(.eventSourceUserData, value: Int64(fence) << 32 | magic)
    }

    static func isMarked(_ event: CGEvent) -> Bool {
        event.getIntegerValueField(.eventSourceUserData) & 0xFFFF_FFFF == magic
    }

    /// The ID if this is one of our fences, otherwise `nil`.
    static func fence(of event: CGEvent) -> UInt32? {
        guard isMarked(event) else { return nil }
        let id = UInt32(
            truncatingIfNeeded: event.getIntegerValueField(.eventSourceUserData) >> 32)
        return id == 0 ? nil : id
    }
}

/// The single channel for posting every synthetic event, and the only place that stamps the marker
/// before posting.
///
/// `EventTapController` sends held keys through it, from the main thread. The code that turns a
/// `VimAction` into events is being rebuilt, and this posting primitive is its exit too.
///
/// Isolation is type-level `nonisolated` + `Sendable` — an action's events are posted outside the tap
/// callback and off the main thread, so this value crosses isolation.
/// Declaring `Sendable` makes a non-`Sendable` stored property a compile error the moment it is added.
///
/// `CGEvent` is not `Sendable`. So the contract is **create the events in the same context as the
/// `post` caller**, so that no non-`Sendable` value crosses isolation in the first place.
nonisolated struct ActionExecutor: Sendable {
    /// Injected post function — production uses `.cgSessionEventTap` (the same tap the main tap
    /// is attached to, so synthetic events come back to the tap = why the marker is needed). Tests
    /// replace it to verify only the marker invariant without injecting real keystrokes into the machine.
    private let postEvent: @Sendable (CGEvent) -> Void

    init(postEvent: @escaping @Sendable (CGEvent) -> Void = { $0.post(tap: .cgSessionEventTap) }) {
        self.postEvent = postEvent
    }

    /// Posts the sequence in order. Each event is marked right before it is posted — no unmarked
    /// synthetic event ever exists.
    func post(_ events: [CGEvent]) {
        for event in events {
            SyntheticEventMarker.mark(event)
            postEvent(event)
        }
    }

    /// Posts a fence: an event that does nothing. Once the tap sees it come back, everything posted before
    /// it has gone through the tap as well.
    ///
    /// It's a modifier event, because the tap already listens to those, and it repeats the modifiers that
    /// are held right now. So it changes nothing, even if it slips through to an app.
    func postFence(_ id: UInt32) {
        guard let event = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: false) else {
            return
        }
        event.type = .flagsChanged
        event.flags = CGEventSource.flagsState(.combinedSessionState)
        SyntheticEventMarker.mark(event, fence: id)
        postEvent(event)
    }
}
