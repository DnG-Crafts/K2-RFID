import SwiftUI
import K2Core

/// Write mode: compose what should go on a tag, then send it through the confirmation sheet.
///
/// **Composing is independent of the reader.** Every control here works with an empty reader,
/// because deciding what to write and having a tag in hand are separate acts — the common flow is
/// to read a spool, take that tag off, and only then reach for the blank one. The single thing a
/// tag is required for is the write itself, and ``TagView``'s action bar says so in words rather
/// than leaving a dead button to be puzzled over.
///
/// Nothing in this file writes. The primary action calls `prepareWrite()`, which re-reads the tag
/// and raises the confirmation sheet; the bytes only move from the sheet's own button
/// (DECISIONS D-006).
struct WriteModeView: View {
    @ObservedObject var monitor: ReaderMonitor
    @ObservedObject var model: TagViewModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.l) {
                if model.prefill != nil {
                    PrefillBanner(model: model)
                }
                WriteFormCard(model: model, enabled: !model.activity.isRunning)
                DestinationCard(monitor: monitor, model: model)
                if let outcome = model.writeOutcome {
                    WriteOutcomeCard(outcome: outcome)
                }
            }
            .padding(Theme.Spacing.xl)
            .frame(maxWidth: 720, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
    }
}

// MARK: - Provenance

/// Where the values in the form came from, and how to get rid of them.
///
/// Prefilling silently would be a trap: "write the same configuration to a new tag" and "write a
/// new configuration" produce identical-looking forms, and only one of them is what the user
/// meant. So the origin is stated, staleness is stated once the values are edited, and both
/// escapes — restore the tag's values, or empty the form back to defaults — are one click.
private struct PrefillBanner: View {
    @ObservedObject var model: TagViewModel

    var body: some View {
        if let prefill = model.prefill {
            HStack(alignment: .top, spacing: Theme.Spacing.m) {
                Image(systemName: symbol)
                    .foregroundStyle(Theme.accent)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                    Text(title(prefill))
                        .font(.callout.weight(.medium))
                    Text(subtitle)
                        .font(.callout)
                        .foregroundStyle(Theme.secondaryLabel)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: Theme.Spacing.s)

                VStack(alignment: .trailing, spacing: Theme.Spacing.xs) {
                    if !model.draftMatchesPrefill {
                        Button("Use Tag Values") {
                            Task { await model.applyPrefill() }
                        }
                        .help("Loads the values read from tag \(prefill.uidSpaced) back into the form")
                    }
                    Button("Reset to Defaults") {
                        Task { await model.resetDraft() }
                    }
                    .help("Empties the form back to the app defaults. The tag's values stay "
                          + "available above.")
                }
                .buttonStyle(.link)
                .font(.callout)
            }
            .padding(Theme.Spacing.m)
            .background(Theme.accent.opacity(0.08),
                        in: RoundedRectangle(cornerRadius: Theme.cornerRadiusSmall))
            .overlay(RoundedRectangle(cornerRadius: Theme.cornerRadiusSmall)
                .strokeBorder(Theme.accent.opacity(0.30), lineWidth: Theme.hairline))
            .accessibilityElement(children: .contain)
            .accessibilityLabel("\(title(prefill)). \(subtitle)")
        }
    }

    private var symbol: String {
        model.draftMatchesPrefill ? "tag.circle.fill" : "pencil.circle.fill"
    }

    private func title(_ prefill: TagPrefill) -> String {
        guard model.draftSourceUID == prefill.uid else {
            return "Tag \(prefill.uidSpaced) was read"
        }
        return model.draftIsEdited
            ? "Edited — started from tag \(prefill.uidSpaced)"
            : "From tag \(prefill.uidSpaced)"
    }

    private var subtitle: String {
        guard let prefill = model.prefill else { return "" }
        guard model.draftSourceUID == prefill.uid else {
            return "Its values are not in this form. Load them to write the same spool again."
        }
        return model.draftIsEdited
            ? "The form no longer matches that tag. The edited values are what will be written."
            : "These values were read from that tag. Write them to a fresh tag, or change "
              + "anything below first."
    }
}

// MARK: - Destination

/// What this write would land on, including "nothing yet".
///
/// The write form is usable with an empty reader, which means the screen has to answer "and where
/// is this going?" explicitly rather than leaving it to be inferred from a greyed-out button.
private struct DestinationCard: View {
    @ObservedObject var monitor: ReaderMonitor
    @ObservedObject var model: TagViewModel

    var body: some View {
        Card("Destination", symbol: "dot.radiowaves.left.and.right", accessory: AnyView(pill)) {
            VStack(alignment: .leading, spacing: Theme.Spacing.s) {
                content
                Divider()
                Label("The tag is read again and a full before/after diff is shown before "
                      + "anything is written.",
                      systemImage: "checkmark.shield")
                    .font(.callout)
                    .foregroundStyle(Theme.secondaryLabel)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch monitor.state {
        case .starting:
            Text("Connecting to the reader…")
                .font(.callout)
                .foregroundStyle(Theme.secondaryLabel)

        case let .subsystemUnavailable(message):
            note("The smart card service is unavailable, so nothing can be written yet.",
                 detail: message)

        case .noReader:
            note("No reader is connected. Plug one in, then place a tag on it.")

        case .idle:
            note("No tag on the reader. Keep composing — place a tag when you are ready to write.")

        case let .cardPresent(identity):
            if identity.isUsable {
                VStack(alignment: .leading, spacing: Theme.Spacing.s) {
                    ValueRow(label: "Tag ID", value: identity.uidSpaced)
                    ValueRow(label: "Card type", value: identity.type.description,
                             monospaced: false, copyable: false)
                    Text(conditionText)
                        .font(.callout)
                        .foregroundStyle(Theme.secondaryLabel)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                note("The tag on the reader is not one this app can write.",
                     detail: identity.type.description)
            }
        }
    }

    private func note(_ text: String, detail: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            Label(text, systemImage: "info.circle")
                .font(.callout)
                .foregroundStyle(Theme.secondaryLabel)
                .fixedSize(horizontal: false, vertical: true)
            if let detail {
                Text(detail)
                    .font(Theme.monoSmall)
                    .foregroundStyle(Theme.tertiaryLabel)
                    .textSelection(.enabled)
            }
        }
    }

    private var conditionText: String {
        guard model.lastRead != nil, let condition = model.condition else {
            return "This tag has not been read yet. It is read as part of the write, so the "
                 + "confirmation still shows exactly what changes."
        }
        switch condition {
        case .blank:
            return "This tag is blank. Writing programs it for the first time, which also "
                 + "rewrites its sector 1 keys."
        case .programmed:
            return "This tag already holds a spool record. Writing replaces it."
        case .unrecognisedPayload:
            return "This tag holds data that does not decode as a spool record. Writing "
                 + "replaces it."
        }
    }

    @ViewBuilder
    private var pill: some View {
        if let identity = monitor.state.card, identity.isUsable {
            StatusPill(symbol: "checkmark.seal.fill", text: "Tag ready", tone: .good)
        } else {
            StatusPill(symbol: "dot.radiowaves.left.and.right", text: "No tag", tone: .neutral)
        }
    }
}

// MARK: - Write form

/// The write form: the Windows `printer → brand → material → weight → colour` cascade
/// (`MainForm.cs:723-736, 938-956, 698-712`), rebuilt as a grouped `Form`.
///
/// The cascade is preserved exactly — picking a printer family reloads the catalogue and
/// repopulates brands; picking a brand repopulates materials and selects the first; picking a
/// material resolves the `base.id` that is written to the tag. What changed:
///
/// * The four Windows combos carry **no labels at all** (`MainForm.Designer.cs:116-178`). They
///   have labels here, as §8.2 requires.
/// * The resolved material ID is shown, read-only, so it is obvious what will land on the tag.
/// * If no catalogue is available for the family, the form degrades to manual ID entry instead of
///   becoming unusable.
/// * It no longer requires a tag to be present. It is a composition surface, not a tag editor.
private struct WriteFormCard: View {
    @ObservedObject var model: TagViewModel
    @ObservedObject private var catalog: MaterialCatalog
    let enabled: Bool

    init(model: TagViewModel, enabled: Bool) {
        self.model = model
        self.catalog = model.catalog
        self.enabled = enabled
    }

    var body: some View {
        Card("Write", symbol: "square.and.pencil", accessory: AnyView(catalogPill)) {
            VStack(alignment: .leading, spacing: Theme.Spacing.m) {
                Form {
                    // 1 — printer family. Selects the catalogue *and* is the sector-2 string,
                    // exactly as `printerModel` does on Windows.
                    Picker("Printer", selection: printerBinding) {
                        Text("None").tag(PrinterType?.none)
                        ForEach(PrinterType.allCases, id: \.self) { type in
                            Text(type.displayName).tag(PrinterType?.some(type))
                        }
                    }
                    .help("Chooses the material catalogue, and is written to sector 2 in plaintext.")

                    if model.usesCatalog {
                        // 2 — brand.
                        Picker("Brand", selection: vendorBinding) {
                            ForEach(catalog.vendors, id: \.self) { Text($0).tag($0) }
                        }
                        .disabled(catalog.vendors.isEmpty)

                        // 3 — material. The selection resolves the id written to the tag.
                        Picker("Material", selection: materialBinding) {
                            ForEach(model.materialsForSelectedVendor) { filament in
                                Text(label(for: filament)).tag(filament.id)
                            }
                        }
                        .disabled(model.materialsForSelectedVendor.isEmpty)

                        LabeledContent("Material ID") {
                            HStack(spacing: Theme.Spacing.s) {
                                Text(model.draft.materialID.isEmpty ? "—" : model.draft.materialID)
                                    .font(Theme.mono)
                                    .textSelection(.enabled)
                                Button("Enter Manually") { model.manualMaterialEntry = true }
                                    .buttonStyle(.link)
                                    .font(.callout)
                            }
                        }
                    } else {
                        TextField("Material ID", text: $model.draft.materialID,
                                  prompt: Text("00001"))
                            .textFieldStyle(.roundedBorder)
                            .font(Theme.mono)
                            .help("The five-character base.id from the material database")
                        if catalog.isReady {
                            Button("Use the Catalogue") {
                                model.manualMaterialEntry = false
                                model.selectMaterial(id: model.draft.materialID)
                            }
                            .buttonStyle(.link)
                        }
                    }

                    // 4 — weight. Static list, identical to `materialWeight`'s five items.
                    Picker("Weight", selection: $model.draft.weight) {
                        ForEach(FilamentLength.allCases, id: \.self) { length in
                            Text(length.label).tag(length)
                        }
                    }

                    TextField("Serial number", text: $model.draft.serialNumber)
                        .textFieldStyle(.roundedBorder)
                        .font(Theme.mono)
                        .help("Six digits. The Windows app always writes 000001.")
                }
                .formStyle(.grouped)
                .scrollDisabled(true)
                // The row count varies with the cascade (7 rows with a catalogue, 5 without), and
                // a `Form` inside a `ScrollView` has no intrinsic height to fall back on. The
                // ceiling is set above the tallest arrangement: too much whitespace is a far
                // better failure than a clipped control.
                .frame(maxHeight: 460)

                // 5 — colour. Lives outside the `Form` rather than in it: it is several rows of
                // swatches tall, and the `Form` is already capped at a height chosen for
                // single-line rows (see above) inside a `ScrollView` that gives it no intrinsic
                // height to grow into. `Other…` inside it is the same `ColorPicker` that used to
                // be the whole control, so the Win32 `ColorDialog` behaviour
                // (`MainForm.cs:698-712`) is still one click away — and `Color.rgb8` still does
                // the sRGB conversion that keeps the encoded hex faithful.
                FilamentColorControl(color: $model.draft.color,
                                     catalogue: catalogueSwatch,
                                     recents: recentSwatches)

                Divider()

                HStack(spacing: Theme.Spacing.s) {
                    ColorSwatch(color: model.draft.color, hex: model.draft.colorHex)
                    if let name = model.draftColorName {
                        Text(name)
                            .font(.callout)
                            .foregroundStyle(Theme.secondaryLabel)
                    }
                    Spacer()
                    if !model.draft.materialLabel.isEmpty {
                        Text(model.draft.materialLabel)
                            .font(.callout)
                            .foregroundStyle(Theme.secondaryLabel)
                    }
                }

                if case let .unavailable(reason) = catalog.state {
                    Label("Catalogue unavailable — \(reason) Enter the material ID by hand.",
                          systemImage: "tray.slash")
                        .font(.callout)
                        .foregroundStyle(Theme.secondaryLabel)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if !model.draft.validationIssues.isEmpty {
                    VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                        ForEach(model.draft.validationIssues, id: \.self) { issue in
                            Label(issue, systemImage: "exclamationmark.circle")
                                .font(.callout)
                                .foregroundStyle(Theme.warning)
                        }
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel("Form problems")
                }
            }
        }
        .disabled(!enabled)
    }

    // MARK: Colour palette sources

    /// The selected filament's own colour, when the database carries something that is not the
    /// `#ffffff`/`#000000` placeholder every shipped record holds. Correct precedence, and in
    /// practice it will almost never fire — see ``PaletteSwatch/catalogue(for:)``.
    private var catalogueSwatch: PaletteSwatch? {
        PaletteSwatch.catalogue(for: catalog.filament(id: model.draft.materialID))
    }

    /// What this user has actually read or written, most recent first.
    private var recentSwatches: [PaletteSwatch] {
        model.recentColors.map { PaletteSwatch(hex: $0, source: .recent) }
    }

    // MARK: Cascade bindings
    //
    // Plain `Binding`s rather than `@Published` `didSet` chains: each step has to run the *next*
    // step, and a `didSet` cascade would re-enter itself the moment a step assigned to a property
    // an earlier step also writes.

    private var printerBinding: Binding<PrinterType?> {
        Binding(get: { model.draft.printerType },
                set: { new in Task { await model.printerTypeChanged(to: new) } })
    }

    private var vendorBinding: Binding<String> {
        Binding(get: { model.selectedVendor },
                set: { model.selectVendor($0) })
    }

    private var materialBinding: Binding<String> {
        Binding(get: { model.draft.materialID },
                set: { model.selectMaterial(id: $0) })
    }

    private func label(for filament: Filament) -> String {
        filament.materialType.isEmpty || filament.name.contains(filament.materialType)
            ? filament.name
            : "\(filament.name) · \(filament.materialType)"
    }

    @ViewBuilder
    private var catalogPill: some View {
        switch catalog.state {
        case .loading:
            StatusPill(symbol: "hourglass", text: "Loading catalogue", tone: .neutral, isBusy: true)
        case .ready:
            StatusPill(symbol: "square.stack.3d.up",
                       text: "\(catalog.filaments.count) filaments", tone: .neutral)
        case .unavailable:
            StatusPill(symbol: "tray.slash", text: "No catalogue", tone: .caution)
        case .idle:
            EmptyView()
        }
    }
}

// MARK: - Write outcome

private struct WriteOutcomeCard: View {
    let outcome: WriteOutcome
    @Environment(\.toastCenter) private var toasts

    var body: some View {
        switch outcome {
        case let .succeeded(summary):
            Card("Write Succeeded", symbol: "checkmark.seal") {
                VStack(alignment: .leading, spacing: Theme.Spacing.s) {
                    Label("Data written to tag", systemImage: "checkmark.circle.fill")
                        .font(.headline)
                        .foregroundStyle(Theme.success)
                    ValueRow(label: "Tag ID", value: summary.uid.hexStringSpaced)
                    ValueRow(label: "Blocks written",
                             value: summary.blocksWritten.map(String.init).joined(separator: ", "),
                             copyable: false)
                    ValueRow(label: "Sector 2",
                             value: summary.wroteSector2 ? "written" : "skipped — could not authenticate",
                             monospaced: false, copyable: false)
                    if summary.wroteTrailer {
                        Label("Sector 1 keys were rewritten (first-time programming).",
                              systemImage: "key.fill")
                            .font(.callout)
                            .foregroundStyle(Theme.warning)
                    }
                    Divider()
                    Label("A backup of \(summary.backupSectorCount) readable "
                          + "sector\(summary.backupSectorCount == 1 ? "" : "s") was taken "
                          + "before the first write.",
                          systemImage: "arrow.counterclockwise.circle")
                        .font(.callout)
                        .foregroundStyle(Theme.secondaryLabel)
                    if !summary.backupFailedSectors.isEmpty {
                        Text("Sectors that could not be backed up: "
                             + summary.backupFailedSectors.map(String.init).joined(separator: ", "))
                            .font(.callout)
                            .foregroundStyle(Theme.tertiaryLabel)
                    }
                    HStack {
                        Spacer()
                        Button("Save Backup…") { saveBackup(summary) }
                            .help("Writes the pre-write sector dump to a text file")
                    }
                }
            }
        case let .failed(message):
            Card("Write Failed", symbol: "xmark.octagon") {
                VStack(alignment: .leading, spacing: Theme.Spacing.s) {
                    Label("Nothing was changed, or the write stopped part-way.",
                          systemImage: "exclamationmark.octagon.fill")
                        .font(.headline)
                        .foregroundStyle(Theme.danger)
                    Text(message)
                        .font(.callout)
                        .textSelection(.enabled)
                        .foregroundStyle(Theme.secondaryLabel)
                    Text("Switch to Read to see the tag's current contents before retrying.")
                        .font(.callout)
                        .foregroundStyle(Theme.tertiaryLabel)
                }
            }
        }
    }

    private func saveBackup(_ summary: WriteSummary) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "tag-\(summary.uid.hexString)-backup.txt"
        panel.allowedContentTypes = [.plainText]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try summary.backupDump.write(to: url, atomically: true, encoding: .utf8)
            toasts?.success("Backup saved")
        } catch {
            toasts?.error("Could not save the backup — \(error.localizedDescription)")
        }
    }
}
