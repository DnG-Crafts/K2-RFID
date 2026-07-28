import AppKit
import SwiftUI
import K2Core

/// App preferences.
///
/// Port of the Windows `SettingsForm` (SPEC/03-ui.md §5.2). The single most important divergence,
/// called out in §8.1: this is a **`Settings` scene** (⌘,) hosted by the shell, so there is
/// deliberately **no Close button** — `btnClose` was a WinForms necessity, not a design.
///
/// Kept from the original: every setting writes immediately (there is no OK/Apply), the same
/// `UserDefaults` key names as the Windows registry values so a migration is documented and
/// trivial, and the Auto-read / Auto-write mutual exclusion.
///
/// Fixed: `SmPort` was written with the *string* overload and read with the *int* one
/// (`SettingsForm.cs:67`, SPEC/03 §2) — it is an `Int` here. And where Windows accepted an empty
/// host, a non-numeric port or a port above 65535 in silence (`SettingsForm.cs:64-68`), this
/// validates inline.
struct SettingsView: View {
    /// Where the material databases live. Shown so the user can find, back up, or repair them —
    /// the Windows app wrote them next to the .exe and never told anyone.
    let storage: MaterialStorage?

    init(storage: MaterialStorage? = try? MaterialStorage.applicationSupport()) {
        self.storage = storage
    }

    var body: some View {
        TabView {
            GeneralSettingsTab()
                .tabItem { Label("General", systemImage: "gearshape") }
            SpoolmanSettingsTab()
                .tabItem { Label("Spoolman", systemImage: "shippingbox") }
            StorageSettingsTab(storage: storage)
                .tabItem { Label("Storage", systemImage: "internaldrive") }
        }
        .frame(width: 500, height: 320)
    }
}

// MARK: - General

/// The Windows app models "what happens when a tag is scanned" as two switches that forcibly
/// un-check each other (`SettingsForm.cs:42-54`). That is a three-state enum wearing two toggles,
/// and SPEC/03-ui.md §8.2 says so. A segmented picker makes the exclusivity visible instead of
/// making the user discover it by watching a switch flip itself off.
private enum ScanBehaviour: String, CaseIterable, Identifiable {
    case off
    case read
    case write

    var id: String { rawValue }

    var title: String {
        switch self {
        case .off: return "Do nothing"
        case .read: return "Read the tag"
        case .write: return "Write the tag"
        }
    }
}

private struct GeneralSettingsTab: View {
    // Same key names as `HKCU\CFS RFID\Settings` (SPEC/03-ui.md §2).
    @AppStorage("AutoRead") private var autoRead = false
    @AppStorage("AutoWrite") private var autoWrite = false
    @AppStorage("ShowMain") private var showScanOptionsOnMain = false

    private var behaviour: ScanBehaviour {
        if autoRead { return .read }
        if autoWrite { return .write }
        return .off
    }

    var body: some View {
        Form {
            Section {
                Picker("When a tag is scanned", selection: Binding(
                    get: { behaviour },
                    set: { apply($0) }
                )) {
                    ForEach(ScanBehaviour.allCases) { option in
                        Text(option.title).tag(option)
                    }
                }
                .pickerStyle(.segmented)
                .accessibilityLabel("Action to take when a tag is scanned")
            } footer: {
                Text("Reading and writing are mutually exclusive: a scan can do one or the other, never both.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                Toggle(isOn: $showScanOptionsOnMain) {
                    Text("Show scan options on the main window")
                    Text("Puts the same control on the main window so you can change it without opening Settings.")
                }
            }
        }
        .formStyle(.grouped)
        .padding(.vertical, 4)
    }

    private func apply(_ behaviour: ScanBehaviour) {
        autoRead = behaviour == .read
        autoWrite = behaviour == .write
    }
}

// MARK: - Spoolman

private struct SpoolmanSettingsTab: View {
    @AppStorage("EnableSm") private var enabled = false
    @AppStorage("SmHost") private var host = ""
    /// Windows wrote this with the `string` overload and read it with the `int` one
    /// (`SettingsForm.cs:67`). Stored as an `Int` here; 7912 is the documented default.
    @AppStorage("SmPort") private var port = 7912

    @State private var portText = ""
    @State private var didPrepare = false

    private var hostError: String? {
        guard enabled else { return nil }
        let trimmed = host.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return "Enter the address of your Spoolman server." }
        if trimmed.contains(" ") { return "An address cannot contain spaces." }
        return nil
    }

    private var portError: String? {
        guard enabled else { return nil }
        guard let value = Int(portText.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            return "Port must be a number."
        }
        guard (1...65535).contains(value) else {
            return "Port must be between 1 and 65535."
        }
        return nil
    }

    var body: some View {
        Form {
            Section {
                Toggle("Enable Spoolman", isOn: $enabled)
            } footer: {
                Text("Spoolman is an optional self-hosted spool inventory on your own network. When it is off, the “Add to Spoolman” action is hidden.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Server") {
                LabeledContent("Host Address") {
                    VStack(alignment: .leading, spacing: 4) {
                        TextField("spoolman.local", text: $host)
                            .labelsHidden()
                            .accessibilityLabel("Spoolman host address")
                        inlineError(hostError)
                    }
                }
                LabeledContent("Port") {
                    VStack(alignment: .leading, spacing: 4) {
                        TextField("7912", text: $portText)
                            .labelsHidden()
                            .frame(maxWidth: 100)
                            .accessibilityLabel("Spoolman port")
                            .onChange(of: portText) { _, newValue in
                                if let value = Int(newValue.trimmingCharacters(in: .whitespacesAndNewlines)),
                                   (1...65535).contains(value) {
                                    port = value
                                }
                            }
                        inlineError(portError)
                    }
                }
            }
            // Disabled, not hidden: SPEC/03-ui.md §8.3 — the Windows app hides controls it cannot
            // use, which makes the layout jump. This is the one place Windows itself used
            // `Enabled` (`SettingsForm.cs:60-61`), and it was right to.
            .disabled(!enabled)
        }
        .formStyle(.grouped)
        .padding(.vertical, 4)
        .onAppear {
            guard !didPrepare else { return }
            didPrepare = true
            portText = String(port)
        }
    }

    @ViewBuilder
    private func inlineError(_ message: String?) -> some View {
        if let message {
            Label(message, systemImage: "exclamationmark.circle.fill")
                .font(.caption)
                .foregroundStyle(Theme.danger)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel("Error: \(message)")
        }
    }
}

// MARK: - Storage

private struct StorageSettingsTab: View {
    let storage: MaterialStorage?

    var body: some View {
        Form {
            Section {
                if let storage {
                    LabeledContent("Location") {
                        Text(storage.directory.path(percentEncoded: false))
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                            .lineLimit(3)
                            .truncationMode(.middle)
                    }
                    HStack {
                        Button("Reveal in Finder") {
                            NSWorkspace.shared.activateFileViewerSelecting([storage.directory])
                        }
                        .disabled(!FileManager.default.fileExists(atPath: storage.directory.path))
                        Spacer()
                    }
                } else {
                    Label("The Application Support folder could not be located.",
                          systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(Theme.danger)
                }
            } header: {
                Text("Material Databases")
            } footer: {
                Text("""
                One `<family>.json` file per printer family. The Windows app kept these next to the \
                executable; on macOS that is inside a signed app bundle, so they live in Application \
                Support instead and survive updates.
                """)
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .padding(.vertical, 4)
    }
}
