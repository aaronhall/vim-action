//
//  Clipboard.swift
//  VimAction
//

import AppKit

/// System clipboard access. The menu's 'Copy Bundle ID' is the only caller.
enum Clipboard {
    static func write(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}
