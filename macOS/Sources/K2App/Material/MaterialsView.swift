import AppKit
import SwiftUI
import K2Core

/// The material-database browser: a sortable `Table` of every filament in the selected printer
/// family's catalogue, with add / edit / delete.
///
/// Replaces the four unlabelled Windows combo boxes (`MainForm` printer → vendor → material →
/// weight, SPEC/03-ui.md §5.1). Those cascaded because the only way to reach a filament was to
/// narrow three dropdowns; a table shows the whole catalogue at once, sorts on any column and
/// supports multi-select, which the original could not do at all.
///
/// This is a plain `View` — the shell (UI-01) hosts it in the detail column and supplies the
/// window, the sidebar and the menu bar.
struct MaterialsView: View {
    @ObservedObject var model: MaterialsViewModel

    @State private var hasLoaded = false

    var body: some View {
        VStack(spacing: 0) {
            saveFailureBanner
            content
        }
        .navigationTitle("Material Database")
        .toolbar { toolbarContent }
        .searchable(text: $model.searchText, placement: .toolbar, prompt: "Search filaments")
        .task {
            guard !hasLoaded else { return }
            hasLoaded = true
            await model.load()
        }
        .sheet(item: $model.editor) { mode in
            FilamentEditorView(mode: mode, model: model)
        }
        .confirmationDialog(
            deletionTitle,
            isPresented: Binding(
                get: { !model.pendingDeletion.isEmpty },
                set: { if !$0 { model.pendingDeletion = [] } }
            ),
            titleVisibility: .visible
        ) {
            // Destructive role + Cancel as the default button preserves the deliberate
            // `MessageBox.DefaultButton.Button2` choice at `MainForm.cs:802`.
            Button("Delete", role: .destructive) {
                Task { await model.confirmDeletion() }
            }
            Button("Cancel", role: .cancel) { model.pendingDeletion = [] }
        } message: {
            Text(deletionMessage)
        }
        .toast($model.toast)
    }

    // MARK: - Content states

    @ViewBuilder
    private var content: some View {
        switch model.loadState {
        case .idle, .loading:
            loadingState
        case let .failed(message):
            failureState(message)
        case .loaded:
            if model.rows.isEmpty {
                emptyDatabaseState
            } else if model.filteredRows.isEmpty {
                noSearchResultsState
            } else {
                table
            }
        }
    }

    private var loadingState: some View {
        VStack(spacing: 12) {
            ProgressView()
                .controlSize(.large)
            Text("Loading \(model.printerType.displayName) database…")
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
    }

    private func failureState(_ message: String) -> some View {
        ContentUnavailableView {
            Label("Database Could Not Be Read", systemImage: "exclamationmark.triangle")
        } description: {
            Text(message)
        } actions: {
            Button("Try Again") { Task { await model.load() } }
                .buttonStyle(.borderedProminent)
                .tint(Theme.accent)
            Button("Reveal in Finder") { revealStorage() }
        }
    }

    /// The Windows equivalent is a toast reading "Add a printer to get started" followed by a
    /// dialog that opens itself one second later (`MainForm.cs:93-103`). A message that vanishes on
    /// a timer plus a window that appears unbidden is two bad ideas; this is one durable state with
    /// the action attached to it.
    private var emptyDatabaseState: some View {
        ContentUnavailableView {
            Label("No Filaments", systemImage: "tray")
        } description: {
            Text("The \(model.printerType.displayName) database is empty. Add a filament, or download a catalogue from your printer.")
        } actions: {
            Button("Add Filament…") { model.editor = .add(template: nil) }
                .buttonStyle(.borderedProminent)
                .tint(Theme.accent)
        }
    }

    private var noSearchResultsState: some View {
        ContentUnavailableView {
            Label("No Matches", systemImage: "magnifyingglass")
        } description: {
            Text("No filament matches “\(model.searchText)”.")
        } actions: {
            Button("Clear Search") { model.searchText = "" }
        }
    }

    @ViewBuilder
    private var saveFailureBanner: some View {
        if let failure = model.saveFailure {
            // Persistent, dismissible, actionable — deliberately *not* a toast. A failed write is
            // the one message the user must not miss on a 2-second timer.
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(Theme.danger)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Changes are not saved to disk")
                        .font(.headline)
                    Text(failure)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
                Spacer(minLength: 8)
                Button("Retry") { Task { await model.retrySave() } }
                Button {
                    model.saveFailure = nil
                } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Dismiss")
                .help("Dismiss")
            }
            .padding(12)
            .background(Theme.danger.opacity(0.12), in: RoundedRectangle(cornerRadius: Theme.cornerRadius))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.cornerRadius)
                    .strokeBorder(Theme.danger.opacity(0.4))
            )
            .padding([.horizontal, .top], 12)
            .accessibilityElement(children: .contain)
        }
    }

    // MARK: - Table

    private var table: some View {
        Table(model.filteredRows, selection: $model.selection, sortOrder: $model.sortOrder) {
            TableColumn("Colour") { row in
                swatch(for: row)
            }
            .width(min: 34, ideal: 34, max: 40)

            TableColumn("ID", value: \.id) { row in
                Text(row.id)
                    .font(.system(.body, design: .monospaced))
            }
            .width(min: 60, ideal: 70)

            TableColumn("Brand", value: \.brand) { row in
                Text(row.brand)
            }
            .width(min: 80, ideal: 110)

            TableColumn("Name", value: \.name) { row in
                Text(row.name)
            }
            .width(min: 100, ideal: 180)

            TableColumn("Type", value: \.materialType) { row in
                Text(row.materialType)
            }
            .width(min: 60, ideal: 90)

            TableColumn("Min °C", value: \.minTemp) { row in
                Text(row.minTemp, format: .number)
                    .monospacedDigit()
            }
            .width(min: 50, ideal: 60)

            TableColumn("Max °C", value: \.maxTemp) { row in
                Text(row.maxTemp, format: .number)
                    .monospacedDigit()
            }
            .width(min: 50, ideal: 60)

            TableColumn("Colour Name", value: \.colorName) { row in
                Text(row.colorName.isEmpty ? row.colorHex : row.colorName)
                    .foregroundStyle(row.colorName.isEmpty ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
            }
            .width(min: 90, ideal: 130)

            TableColumn("Traits", value: \.traits) { row in
                // Text, not an icon or a tint: soluble/support must not be colour-only encoding.
                Text(row.traits.isEmpty ? "—" : row.traits)
                    .foregroundStyle(row.traits.isEmpty ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.secondary))
            }
            .width(min: 70, ideal: 120)
        }
        .tableStyle(.inset(alternatesRowBackgrounds: true))
        .contextMenu(forSelectionType: FilamentRow.ID.self) { ids in
            contextMenu(for: ids)
        } primaryAction: { ids in
            if let id = ids.first, let row = model.rows.first(where: { $0.id == id }) {
                model.editor = .edit(row.filament)
            }
        }
        // Plain Delete/Backspace, scoped to the table's focus — safe next to the search field,
        // unlike a bare `.keyboardShortcut(.delete)` on a button, which would fire while typing.
        .onDeleteCommand {
            model.requestDeletionOfSelection()
        }
        .accessibilityLabel("Filaments in the \(model.printerType.displayName) database")
    }

    private func swatch(for row: FilamentRow) -> some View {
        RoundedRectangle(cornerRadius: 3)
            .fill(row.swatch ?? Color.clear)
            .overlay(
                RoundedRectangle(cornerRadius: 3)
                    .strokeBorder(Color.primary.opacity(0.25))
            )
            .overlay {
                if row.swatch == nil {
                    // Unparseable hex: say so instead of rendering a plausible-looking blank.
                    Image(systemName: "questionmark")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 18, height: 18)
            // The swatch is decorative; the value is carried by the Colour Name column too, so a
            // VoiceOver user never depends on the colour itself.
            .accessibilityLabel(row.colorName.isEmpty ? "Colour \(row.colorHex)" : "Colour \(row.colorName)")
            .help(row.colorName.isEmpty ? row.colorHex : "\(row.colorName) (\(row.colorHex))")
    }

    @ViewBuilder
    private func contextMenu(for ids: Set<FilamentRow.ID>) -> some View {
        let selected = model.rows.filter { ids.contains($0.id) }
        if selected.count == 1, let only = selected.first {
            Button("Edit Filament…") { model.editor = .edit(only.filament) }
            Button("Duplicate as New…") { model.editor = .add(template: only.filament) }
            Divider()
            Button("Copy Colour Hex") { copy(only.colorHex) }
            Button("Copy Filament ID") { copy(only.id) }
            Divider()
        }
        if !selected.isEmpty {
            Button("Delete…", role: .destructive) { model.requestDeletion(of: selected) }
        }
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            Picker("Printer", selection: $model.printerType) {
                ForEach(PrinterType.allCases, id: \.self) { type in
                    Text(type.displayName).tag(type)
                }
            }
            .pickerStyle(.menu)
            .frame(minWidth: 150)
            .accessibilityLabel("Printer family")
            .help("Which printer family's material database to browse")
        }

        ToolbarItemGroup {
            Button {
                model.editor = .add(template: model.addTemplate)
            } label: {
                Label("Add Filament", systemImage: "plus")
            }
            .keyboardShortcut("n", modifiers: .command)
            .accessibilityLabel("Add filament")
            .help("Add a new filament (⌘N)")
            .disabled(model.loadState != .loaded)

            Button {
                if let filament = model.singleSelection {
                    model.editor = .edit(filament)
                }
            } label: {
                Label("Edit Filament", systemImage: "pencil")
            }
            .keyboardShortcut("e", modifiers: .command)
            .accessibilityLabel("Edit filament")
            .help("Edit the selected filament (⌘E)")
            .disabled(model.singleSelection == nil)

            Button(role: .destructive) {
                model.requestDeletionOfSelection()
            } label: {
                Label("Delete Filament", systemImage: "trash")
            }
            .keyboardShortcut(.delete, modifiers: .command)
            .accessibilityLabel("Delete filament")
            .help("Delete the selected filaments (⌘⌫)")
            .disabled(model.selection.isEmpty)
        }

        ToolbarItem(placement: .status) {
            statusSummary
        }
    }

    private var statusSummary: some View {
        VStack(alignment: .trailing, spacing: 0) {
            Text(model.rows.count == 1 ? "1 filament" : "\(model.rows.count) filaments")
                .font(.caption)
            Text("Version: \(model.versionDescription)")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
        .help("Database version \(model.version)")
    }

    // MARK: - Helpers

    private var deletionTitle: String {
        model.pendingDeletion.count == 1 ? "Delete Filament" : "Delete \(model.pendingDeletion.count) Filaments"
    }

    /// Keeps the Windows body text (`MainForm.cs:796-802`) but names the records instead of relying
    /// on whatever happened to be selected in two dropdowns.
    private var deletionMessage: String {
        let names = model.pendingDeletion.prefix(6).map { "\($0.brand) \($0.name) (\($0.id))" }
        let more = model.pendingDeletion.count - names.count
        var body = "Do you want to delete?\n\n" + names.joined(separator: "\n")
        if more > 0 { body += "\nand \(more) more" }
        return body + "\n\nThis cannot be undone."
    }

    private func copy(_ string: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(string, forType: .string)
        model.toast = ToastMessage("Copied to clipboard")
    }

    private func revealStorage() {
        NSWorkspace.shared.activateFileViewerSelecting([model.storage.directory])
    }
}


// ─────────────────────────────────────────────────────────────────────────────────────────────
// MARK: - TODO(merge): UI-01 fallbacks — DELETE THIS WHOLE BLOCK WHEN MERGING WITH UI-01
//
// UI-01 owns `DesignSystem.swift` (`enum Theme`) and the `.toast(…)` view modifier. Neither file
// exists in this worktree, so these minimal stand-ins exist only so `swift build` is green here.
// They are declared at internal visibility *on purpose*: at merge time the duplicate declarations
// will fail to compile, which is a loud, local, 30-second fix — far better than two silently
// diverging design systems.
//
// Consumed from UI-01: Theme.accent, Theme.danger, Theme.warning, Theme.cornerRadius,
//                      ToastMessage, View.toast(_:)
// Deliberately NOT consumed: Theme.background, Theme.surface, Theme.spacing — the screens use
//                      `.formStyle(.grouped)`, system materials and default spacing, which is what
//                      SPEC/03-ui.md §8.3 asks for ("do not hardcode light values").
// ─────────────────────────────────────────────────────────────────────────────────────────────

// TODO(merge): replace with UI-01's version (DesignSystem.swift)
enum Theme {
    /// Light/dark pair. SPEC/03-ui.md §8.3: keep `#1976D2` as the brand accent but lighten it on
    /// dark, or the app is unreadable in Dark Mode. The dark values are the light hues raised in
    /// lightness until they clear 4.5:1 against the dark window background.
    private static func adaptive(light: (Double, Double, Double),
                                 dark: (Double, Double, Double)) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            let (r, g, b) = isDark ? dark : light
            return NSColor(srgbRed: r / 255, green: g / 255, blue: b / 255, alpha: 1)
        })
    }

    /// `#1976D2` — the Windows primary accent (SPEC/03-ui.md §3.1); `#4A9EEA` on dark.
    static let accent = adaptive(light: (0x19, 0x76, 0xD2), dark: (0x4A, 0x9E, 0xEA))
    /// `#990000` — the error toast fill; lightened to `#FF6B6B` on dark.
    static let danger = adaptive(light: (0x99, 0x00, 0x00), dark: (0xFF, 0x6B, 0x6B))
    /// `#CD5C5C` (IndianRed) — the soft "this is destructive" cue; `#E88B8B` on dark.
    static let warning = adaptive(light: (0xCD, 0x5C, 0x5C), dark: (0xE8, 0x8B, 0x8B))
    static let background = Color(nsColor: .windowBackgroundColor)
    static let surface = Color(nsColor: .controlBackgroundColor)
    static let cornerRadius: CGFloat = 8
    enum spacing {
        static let small: CGFloat = 6
        static let medium: CGFloat = 12
        static let large: CGFloat = 20
    }
}

// TODO(merge): replace with UI-01's version (Common/Toast.swift)
struct ToastMessage: Identifiable, Equatable {
    let id = UUID()
    var text: String
    var isError: Bool

    init(_ text: String, isError: Bool = false) {
        self.text = text
        self.isError = isError
    }
}

// TODO(merge): replace with UI-01's version (Common/Toast.swift)
extension View {
    func toast(_ item: Binding<ToastMessage?>) -> some View {
        overlay(alignment: .bottom) {
            if let message = item.wrappedValue {
                Text(message.text)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(message.isError ? Theme.danger : Color(nsColor: .darkGray),
                                in: Capsule())
                    .padding(.bottom, 30)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .accessibilityAddTraits(.isStaticText)
                    .accessibilityLabel(message.text)
                    .task(id: message.id) {
                        try? await Task.sleep(nanoseconds: message.isError ? 3_500_000_000 : 2_000_000_000)
                        item.wrappedValue = nil
                    }
            }
        }
        .animation(.easeInOut(duration: 0.2), value: item.wrappedValue?.id)
    }
}
