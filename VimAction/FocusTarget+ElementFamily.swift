//
//  FocusTarget+ElementFamily.swift
//  VimAction
//

import Foundation
import VimEngine

nonisolated extension FocusTarget {
    /// The target as far as `FocusedElementResolver` knows it today. It judges apps too generously
    /// (aaronhall/vim-action#34 replaces it): `textArea` is also its answer when reading failed, so `yes`
    /// can be wrong, and it never checks how precisely a field can be edited.
    ///
    /// `family` and `processID` must come from the same resolver, so they never point at different apps.
    init(family: ElementFamily, processID: pid_t?, bundleID: String?) {
        let inputBox: InputBox =
            switch family {
            case .textArea, .textField: .yes
            case .nonText: .no
            case .unresolved: .unknown
            }
        self.init(
            processID: processID, bundleID: bundleID, inputBox: inputBox, editPath: .unknown,
            isSingleLine: family == .textField)
    }
}
