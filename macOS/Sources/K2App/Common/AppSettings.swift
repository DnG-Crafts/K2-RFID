import Foundation
import SwiftUI
import Combine

/// User preferences, backed by `UserDefaults`.
///
/// Key names for anything new are prefixed so they never collide with the Windows registry values
/// under `HKCU\CFS RFID\Settings` (`SPEC/03-ui.md` §2 and §8.4).
///
/// ## The Windows `AutoRead` / `AutoWrite` pair is deliberately not ported
///
/// Windows has two mutually exclusive switches, each forcing the other off
/// (`MainForm.cs:958-974`), both defaulting to off. Neither survives:
///
/// * **`AutoRead`.** Read mode now reads a tag the moment it arrives, unconditionally. A
///   preference for it would only be able to turn the Read screen's entire purpose *off*, and its
///   Windows default (off) is precisely the behaviour users reported as broken — a tag on the
///   reader, its UID on screen, and "not read yet" underneath.
/// * **`AutoWrite`.** Windows writes the moment a tag lands, with no confirmation
///   (`MainForm.cs:276-279`). DECISIONS D-006 forbids an unconfirmed write outright, and nothing
///   about presenting a tag may start a write or raise the confirmation sheet. There is no
///   setting here because there is no behaviour to configure.
///
/// A preference that contradicts what the app actually does is worse than none, so both are gone
/// rather than left as controls that do nothing.
@MainActor
final class AppSettings: ObservableObject {

    private let defaults: UserDefaults

    /// Reveals operations that can permanently alter a tag's keys or access bits.
    /// Off by default; nothing behind it is reachable while it is off.
    @Published var advancedTagOperations: Bool {
        didSet { defaults.set(advancedTagOperations, forKey: Keys.advancedTagOperations) }
    }

    /// Show sector trailers and key bytes in the memory inspector.
    @Published var showKeyMaterial: Bool {
        didSet { defaults.set(showKeyMaterial, forKey: Keys.showKeyMaterial) }
    }

    enum Keys {
        static let advancedTagOperations = "K2AdvancedTagOperations"
        static let showKeyMaterial = "K2ShowKeyMaterial"
        static let sidebarSelection = "K2SidebarSelection"
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        advancedTagOperations = defaults.bool(forKey: Keys.advancedTagOperations)
        showKeyMaterial = defaults.bool(forKey: Keys.showKeyMaterial)
    }
}
