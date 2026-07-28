import SwiftUI
import K2Core

/// App preferences.
///
/// Replaces `SettingsForm` (`SPEC/03-ui.md` §5.2). Two structural changes, both required by §8.1:
///
/// * It is the **`Settings` scene**, reachable with ⌘, and with no Close button. The Windows form
///   is a modal dialog whose `Close` button returns `DialogResult.Cancel` even though every change
///   was already committed — a confusing contract that macOS simply does not have.
/// * The underscore-string separator (`SettingsForm.Designer.cs:242`) is a real `Divider`
///   (non-goal 5).
///
/// Every change is applied immediately, exactly as the Windows form does — there is no Apply.
struct SettingsPane: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var monitor: ReaderMonitor

    var body: some View {
        TabView {
            general
                .tabItem { Label("General", systemImage: "gearshape") }
            advanced
                .tabItem { Label("Advanced", systemImage: "exclamationmark.shield") }
            reader
                .tabItem { Label("Reader", systemImage: "wave.3.right") }
        }
        .frame(width: 480, height: 320)
    }

    // MARK: General

    private var general: some View {
        Form {
            // The Windows `AutoRead`/`AutoWrite` pair used to be a three-state picker here. Both
            // are gone (see `AppSettings`): reading is unconditional, writing is never automatic.
            // What is left is a statement of the behaviour, because it is worth knowing and there
            // is nothing to decide.
            Section {
                Label("A tag is read as soon as it is placed on the reader, whenever the Tag "
                      + "screen is in Read mode.",
                      systemImage: "tray.and.arrow.down")
                    .font(.callout)
                Label("Writing is never automatic. Values are composed in Write mode and every "
                      + "write is confirmed against a before/after diff first.",
                      systemImage: "hand.raised")
                    .font(.callout)
            } header: {
                Text("Automatic Actions")
            } footer: {
                Text("Presenting a tag can never change it.")
                    .font(.callout)
                    .foregroundStyle(Theme.secondaryLabel)
            }
        }
        .formStyle(.grouped)
    }

    // MARK: Advanced

    private var advanced: some View {
        Form {
            Section {
                Toggle("Show key material", isOn: $settings.showKeyMaterial)
                Text("Reveals the UID-derived sector key on the tag panel and unmasks the key "
                     + "bytes of every sector trailer in the memory inspector. Access bits are "
                     + "always visible either way.")
                    .font(.callout)
                    .foregroundStyle(Theme.secondaryLabel)
            } header: {
                Text("Diagnostics")
            }

            Section {
                Toggle("Allow writing sector keys", isOn: $settings.advancedTagOperations)
                Label("Programming a blank tag rewrites its sector 1 trailer — the keys and "
                      + "access bits — and cannot be undone. That write is refused while this is "
                      + "off, and even with it on every such write asks for a separate "
                      + "acknowledgement of its own.",
                      systemImage: "exclamationmark.triangle")
                    .font(.callout)
                    .foregroundStyle(Theme.warning)
            } header: {
                Text("Destructive Operations")
            }
        }
        .formStyle(.grouped)
    }

    // MARK: Reader

    private var reader: some View {
        Form {
            Section {
                LabeledContent("Status") { Text(statusText) }
                if let card = monitor.state.card {
                    // The device. An ACR1552 publishes two PC/SC slots from one box; both are
                    // polled, neither is shown as a separate reader.
                    LabeledContent("Reader") { Text(card.deviceName).font(Theme.monoSmall) }
                    LabeledContent("Firmware") {
                        Text(card.firmware ?? "not reported").font(Theme.monoSmall)
                    }
                    LabeledContent("Card") { Text(card.type.description) }
                } else if let name = monitor.state.deviceNames.first {
                    LabeledContent("Reader") { Text(name).font(Theme.monoSmall) }
                }
                LabeledContent("Poll interval") { Text(ReaderMonitor.pollIntervalDescription) }
            } header: {
                Text("Smart Card Reader")
            } footer: {
                Text("macOS does not support SCARD_SHARE_DIRECT, so reader firmware and other "
                     + "reader escapes are only answerable while a card is present.")
                    .font(.callout)
                    .foregroundStyle(Theme.secondaryLabel)
            }

            Section {
                Button("Rescan Now") { Task { await monitor.retry() } }
            }
        }
        .formStyle(.grouped)
    }

    private var statusText: String {
        switch monitor.state {
        case .starting: return "Starting"
        case let .subsystemUnavailable(message): return message
        case .noReader: return "No reader connected"
        case let .idle(devices, _):
            return devices.isEmpty ? "Reader ready, no tag"
                                   : "\(ListFormatter.localizedString(byJoining: devices)) — no tag"
        case .cardPresent: return "Tag present"
        }
    }
}
