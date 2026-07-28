import Foundation
import SwiftUI
import Combine

/// User preferences, backed by `UserDefaults`.
///
/// Key names are kept identical to the Windows registry values under
/// `HKCU\CFS RFID\Settings` (`SPEC/03-ui.md` §2 and §8.4) so a documented migration stays trivial:
/// `AutoRead`, `AutoWrite`. Everything new is prefixed so the two sets never collide.
///
/// The Windows `AutoRead`/`AutoWrite` pair is mutually exclusive, enforced by each toggle forcing
/// the other off (`MainForm.cs:958-974`). That is a three-state enum wearing two switches, so it
/// is modelled as one here (`SPEC/03-ui.md` §8.2) and projected back onto the two original keys
/// on write.
@MainActor
final class AppSettings: ObservableObject {

    /// What happens automatically when a tag lands on the reader.
    enum AutoAction: String, CaseIterable, Identifiable {
        case off
        case read
        case write

        var id: String { rawValue }

        var label: String {
            switch self {
            case .off: return "Nothing"
            case .read: return "Read the tag"
            case .write: return "Prepare a write"
            }
        }

        var help: String {
            switch self {
            case .off: return "Reading and writing are always manual."
            case .read: return "Reads the tag as soon as it is placed on the reader."
            case .write:
                // Deliberate divergence: Windows writes immediately with no confirmation
                // (`MainForm.cs:276-279`). DECISIONS D-006 forbids an unconfirmed write, so the
                // automatic path stops at the confirmation sheet.
                return "Reads the tag and opens the write confirmation. It never writes on its own."
            }
        }
    }

    private let defaults: UserDefaults

    @Published var autoAction: AutoAction {
        didSet {
            defaults.set(autoAction == .read, forKey: Keys.autoRead)
            defaults.set(autoAction == .write, forKey: Keys.autoWrite)
        }
    }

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
        /// Windows parity.
        static let autoRead = "AutoRead"
        /// Windows parity.
        static let autoWrite = "AutoWrite"
        static let advancedTagOperations = "K2AdvancedTagOperations"
        static let showKeyMaterial = "K2ShowKeyMaterial"
        static let sidebarSelection = "K2SidebarSelection"
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if defaults.bool(forKey: Keys.autoRead) {
            autoAction = .read
        } else if defaults.bool(forKey: Keys.autoWrite) {
            autoAction = .write
        } else {
            autoAction = .off
        }
        advancedTagOperations = defaults.bool(forKey: Keys.advancedTagOperations)
        showKeyMaterial = defaults.bool(forKey: Keys.showKeyMaterial)
    }
}
