import SwiftUI
import K2Core

/// The primary screen: what is on the reader, what is on the tag, and what to write to it.
///
/// Replaces `MainForm` (`SPEC/03-ui.md` §5.1). Structural differences, all deliberate:
///
/// * **Resizable.** The Windows window is a fixed 383 × 657 with `MaximizeBox = false`
///   (`MainForm.Designer.cs:376,393-395`) and grows/shrinks by 40 px when a preference changes.
///   Both are WinForms hacks; this is a normal resizable scroll view.
/// * **Disabled, not hidden.** Windows hides `btnFrame`, `btnColor`, `materialWeight` and the
///   toggles whenever the reader is not connected (`MainForm.cs:310-317`), so the layout jumps.
///   Listed as non-goal 3; here controls stay put and go disabled.
/// * **Every state is drawn.** The Windows app has one clickable status label and a toast; each
///   distinguishable hardware and tag state here has its own rendering.
struct TagView: View {

    @ObservedObject var monitor: ReaderMonitor
    @ObservedObject var model: TagViewModel
    @ObservedObject var settings: AppSettings

    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(spacing: 0) {
            ReaderStatusBar(monitor: monitor, model: model)
            Divider()
            content
            Divider()
            ActionBar(monitor: monitor, model: model)
        }
        .background(Theme.background)
        .navigationTitle("Tag")
        .navigationSubtitle(navigationSubtitle)
        .onChange(of: monitor.state.card) { _, card in
            model.cardChanged(to: card)
        }
        .onChange(of: monitor.insertionCount) { _, _ in
            Task { await runAutoAction() }
        }
        .task {
            await model.prepareCatalog()
        }
        .task(id: model.draft.colorHex) {
            await model.refreshDraftColorName()
        }
        .sheet(item: $model.pendingPlan) { plan in
            WriteConfirmationSheet(plan: plan, settings: settings) { confirmed in
                if confirmed {
                    Task { await model.commitWrite(plan) }
                } else {
                    model.cancelPendingWrite()
                }
            }
        }
    }

    private var navigationSubtitle: String {
        switch monitor.state {
        case .starting: return "Starting…"
        case .subsystemUnavailable: return "PC/SC unavailable"
        case .noReader: return "No reader"
        case let .idle(devices, _): return devices.first ?? "Reader ready"
        case let .cardPresent(identity): return identity.uidSpaced
        }
    }

    private func runAutoAction() async {
        guard monitor.state.card?.isUsable == true else { return }
        switch settings.autoAction {
        case .off: break
        case .read: await model.read()
        case .write: await model.prepareWrite()
        }
    }

    // MARK: - Body switch

    @ViewBuilder
    private var content: some View {
        switch monitor.state {
        case .starting:
            CenteredMessage {
                ProgressView("Connecting…")
                    .controlSize(.large)
            }

        case let .subsystemUnavailable(message):
            CenteredMessage {
                ContentUnavailableView {
                    Label("Smart Card Service Unavailable", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(message)
                } actions: {
                    Button("Try Again") { Task { await monitor.retry() } }
                        .buttonStyle(.borderedProminent)
                }
            }

        case .noReader:
            CenteredMessage {
                // `MainForm` shows "No Reader Found / Click here to connect" as a clickable
                // *label* (`MainForm.cs:352`) — inaccessible and undiscoverable. The strings
                // survive; the affordance becomes a real button (`SPEC/03-ui.md` §8.2).
                ContentUnavailableView {
                    Label("No Reader Found", systemImage: "wave.3.right.circle")
                } description: {
                    Text("Connect a PC/SC reader over USB. "
                         + "It is picked up automatically within a second of being plugged in.")
                } actions: {
                    Button("Try Again") { Task { await monitor.retry() } }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut("r", modifiers: [.command, .option])
                }
            }

        case let .idle(devices, note):
            CenteredMessage {
                ContentUnavailableView {
                    Label("Place a Tag on the Reader", systemImage: "dot.radiowaves.left.and.right")
                } description: {
                    VStack(spacing: Theme.Spacing.s) {
                        // Device names, never a PC/SC slot count: one ACR1552 publishes two slots
                        // and calling that "2 readers" is a lie about the user's hardware.
                        Text(devices.isEmpty
                             ? "The reader is ready."
                             : "\(ListFormatter.localizedString(byJoining: devices)) is ready.")
                        if let note {
                            Text(note)
                                .font(.callout)
                                .foregroundStyle(Theme.warning)
                        }
                    }
                }
            }

        case let .cardPresent(identity):
            if identity.isUsable {
                tagBody(identity)
            } else {
                CenteredMessage {
                    UnsupportedCardView(identity: identity)
                }
            }
        }
    }

    @ViewBuilder
    private func tagBody(_ identity: CardIdentity) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.l) {
                TagIdentityCard(identity: identity, model: model, settings: settings)
                TagContentsCard(model: model)
                WriteFormCard(model: model, enabled: !model.activity.isRunning)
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

// MARK: - Reader status bar

private struct ReaderStatusBar: View {
    @ObservedObject var monitor: ReaderMonitor
    @ObservedObject var model: TagViewModel

    var body: some View {
        HStack(spacing: Theme.Spacing.m) {
            pill
            if let identity = monitor.state.card {
                // The device, not the PC/SC slot it happened to land on.
                Text(identity.deviceName)
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryLabel)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if let firmware = identity.firmware, !firmware.isEmpty {
                    // Non-goal 4: the Windows app overwrites the *window title* with this string
                    // (`MainForm.cs:250-253`). It belongs in an inspector row.
                    Text(firmware)
                        .font(Theme.monoSmall)
                        .foregroundStyle(Theme.tertiaryLabel)
                        .help("Reader firmware")
                }
            } else if let name = monitor.state.deviceNames.first {
                Text(name)
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryLabel)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: Theme.Spacing.s)

            Button {
                Task { await monitor.retry() }
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .buttonStyle(.borderless)
            .help("Rescan for readers")
            .accessibilityLabel("Rescan for readers")
        }
        .padding(.horizontal, Theme.Spacing.l)
        .padding(.vertical, Theme.Spacing.s)
        .background(Theme.surface)
    }

    private var pill: some View {
        switch monitor.state {
        case .starting:
            return StatusPill(symbol: "hourglass", text: "Starting", tone: .neutral, isBusy: true)
        case .subsystemUnavailable:
            return StatusPill(symbol: "exclamationmark.triangle.fill",
                              text: "PC/SC unavailable", tone: .bad)
        case .noReader:
            return StatusPill(symbol: "cable.connector.slash", text: "No reader", tone: .bad)
        case .idle:
            return StatusPill(symbol: "dot.radiowaves.left.and.right",
                              text: "Ready — no tag", tone: .neutral)
        case let .cardPresent(identity):
            return identity.isUsable
                ? StatusPill(symbol: "checkmark.seal.fill", text: "Tag present", tone: .good)
                : StatusPill(symbol: "questionmark.circle.fill",
                             text: "Unsupported tag", tone: .caution)
        }
    }
}

// MARK: - Action bar

private struct ActionBar: View {
    @ObservedObject var monitor: ReaderMonitor
    @ObservedObject var model: TagViewModel
    @State private var tagAction: TagAction = .read

    var body: some View {
        HStack(spacing: Theme.Spacing.m) {
            if model.activity.isRunning {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityHidden(true)
                Text(model.activity.label)
                    .font(.callout)
                    .foregroundStyle(Theme.secondaryLabel)
                    .accessibilityAddTraits(.updatesFrequently)
            }

            Spacer(minLength: 0)

            // One sliding switch instead of two buttons. Sliding to Write opens the confirmation
            // sheet; it never commits bytes on its own (DECISIONS D-006).
            TagActionSwitch(selection: $tagAction,
                            canRead: model.canRead,
                            canWrite: model.canWrite) { action in
                switch action {
                case .read: Task { await model.read() }
                case .write: Task { await model.prepareWrite() }
                }
            }

            // The keyboard shortcuts stay, hosted on hidden buttons so ⌘R / ⇧⌘W keep working
            // and stay discoverable in the Tag menu.
            Button("Read Tag") {
                tagAction = .read
                Task { await model.read() }
            }
            .keyboardShortcut("r", modifiers: .command)
            .disabled(!model.canRead)
            .hidden()
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)

            Button("Write Tag…") {
                tagAction = .write
                Task { await model.prepareWrite() }
            }
            .keyboardShortcut("w", modifiers: [.command, .shift])
            .disabled(!model.canWrite)
            .hidden()
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
        }
        .padding(.horizontal, Theme.Spacing.xl)
        .padding(.vertical, Theme.Spacing.m)
        .background(Theme.surface)
    }

    private var writeHelp: String {
        guard monitor.state.card?.isUsable == true else {
            return "Place a supported tag on the reader first"
        }
        if let first = model.draft.validationIssues.first { return first }
        return "Review the changes before anything is written (⇧⌘W)"
    }
}

// MARK: - Cards

private struct TagIdentityCard: View {
    let identity: CardIdentity
    @ObservedObject var model: TagViewModel
    @ObservedObject var settings: AppSettings

    var body: some View {
        Card("Tag", symbol: "tag", accessory: AnyView(lockPill)) {
            VStack(alignment: .leading, spacing: Theme.Spacing.s) {
                // "Tag ID:" in Windows; the trailing-space padding artifact is dropped per §8.6.
                ValueRow(label: "Tag ID", value: identity.uidSpaced)
                ValueRow(label: "Card type", value: identity.type.description,
                         monospaced: false, copyable: false)
                if settings.showKeyMaterial, let read = model.lastRead {
                    ValueRow(label: "Sector 1 key",
                             value: read.sector1Key.description,
                             annotation: "key \(read.sector1KeyType.description)")
                    ValueRow(label: "Derived key", value: read.derivedKey.description)
                }
                if let failure = identity.uidFailure {
                    Label(failure, systemImage: "exclamationmark.triangle")
                        .font(.callout)
                        .foregroundStyle(Theme.danger)
                }
            }
        }
    }

    /// Windows shows a padlock PNG whose only label is a balloon tooltip (`MainForm.cs:261-265`).
    /// Here the state is a pill with an icon *and* a word, and the keys live in a labelled row
    /// behind the "show key material" preference rather than in a tooltip.
    @ViewBuilder
    private var lockPill: some View {
        if let read = model.lastRead {
            if read.isProgrammed {
                StatusPill(symbol: "lock.fill", text: "Keyed", tone: .caution)
                    .help("Sector 1 carries the UID-derived key: this tag has been programmed.")
            } else {
                StatusPill(symbol: "lock.open.fill", text: "Factory key", tone: .neutral)
                    .help("Sector 1 still opens with the factory key FFFFFFFFFFFF.")
            }
        } else {
            StatusPill(symbol: "questionmark.circle", text: "Not read", tone: .neutral)
        }
    }
}

private struct TagContentsCard: View {
    @ObservedObject var model: TagViewModel

    var body: some View {
        Card("Spool Data", symbol: "doc.text.magnifyingglass") {
            content
        }
    }

    @ViewBuilder
    private var content: some View {
        if model.activity == .reading {
            HStack(spacing: Theme.Spacing.s) {
                ProgressView().controlSize(.small)
                Text("Reading tag…").foregroundStyle(Theme.secondaryLabel)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else if let failure = model.readFailure {
            // Tag present but locked or otherwise unreadable — a state the Windows app only
            // ever shows as a 2-second toast.
            VStack(alignment: .leading, spacing: Theme.Spacing.s) {
                Label("Could not read this tag", systemImage: "lock.trianglebadge.exclamationmark")
                    .font(.headline)
                    .foregroundStyle(Theme.danger)
                Text(failure)
                    .font(.callout)
                    .foregroundStyle(Theme.secondaryLabel)
                    .textSelection(.enabled)
                Text("Sector 1 did not open with either the UID-derived key or the factory key. "
                     + "The tag may carry a third-party key, or it may not be seated on the reader.")
                    .font(.callout)
                    .foregroundStyle(Theme.tertiaryLabel)
            }
        } else if let condition = model.condition {
            switch condition {
            case .blank:
                VStack(alignment: .leading, spacing: Theme.Spacing.s) {
                    Label("Blank tag", systemImage: "square.dashed")
                        .font(.headline)
                    Text("Sector 1 opened with the factory key and holds no spool record. "
                         + "Writing will program it for the first time.")
                        .font(.callout)
                        .foregroundStyle(Theme.secondaryLabel)
                }
            case let .programmed(record):
                ProgrammedTagDetail(record: record,
                                    printerType: model.lastRead?.printerType,
                                    onLoad: { Task { await model.loadDraftFromTag() } })
            case let .unrecognisedPayload(reason):
                VStack(alignment: .leading, spacing: Theme.Spacing.s) {
                    Label("Unrecognised payload", systemImage: "questionmark.square.dashed")
                        .font(.headline)
                        .foregroundStyle(Theme.warning)
                    Text("This tag was programmed by an app in this family, but its sector 1 "
                         + "does not decode to a spool record.")
                        .font(.callout)
                        .foregroundStyle(Theme.secondaryLabel)
                    Text(reason)
                        .font(Theme.monoSmall)
                        .foregroundStyle(Theme.tertiaryLabel)
                        .textSelection(.enabled)
                }
            }
        } else {
            Text("Not read yet. Press Read Tag, or turn on automatic reading in Settings.")
                .font(.callout)
                .foregroundStyle(Theme.secondaryLabel)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct ProgrammedTagDetail: View {
    let record: SpoolRecord
    let printerType: String?
    let onLoad: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            ValueRow(label: "Material ID", value: record.materialId)
            HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.m) {
                Text("Colour")
                    .font(.callout)
                    .foregroundStyle(Theme.secondaryLabel)
                    .frame(width: 132, alignment: .leading)
                ColorSwatch(color: Color(tagHex: record.rgbHex) ?? .gray, hex: record.rgbHex)
                Spacer(minLength: 0)
                CopyButton(value: record.rgbHex, what: "Colour")
            }
            ValueRow(label: "Weight",
                     value: record.knownLength?.label ?? "1 KG",
                     monospaced: false,
                     copyable: false,
                     annotation: record.knownLength == nil
                         ? "unrecognised length \(record.filamentLength)" : nil)
            ValueRow(label: "Serial number", value: record.serialNumber)
            ValueRow(label: "Vendor ID", value: record.vendorId,
                     annotation: record.vendorId == SpoolRecord.crealityVendorId ? "Creality" : nil)
            ValueRow(label: "Date group", value: record.date.encoded)
            ValueRow(label: "Printer (sector 2)",
                     value: (printerType?.isEmpty == false ? printerType! : "—"),
                     monospaced: false, copyable: false)
            ValueRow(label: "Raw record", value: record.encoded)

            HStack {
                Spacer()
                Button("Load into Write Form", action: onLoad)
                    .help("Copies this tag's values into the write form below")
            }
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

                    // 5 — colour. `ColorPicker` replaces the Win32 `ColorDialog`; the sRGB
                    // conversion that keeps the encoded hex faithful lives in `Color.rgb8`.
                    ColorPicker("Colour", selection: $model.draft.color, supportsOpacity: false)
                        .help("Opens the standard macOS colour panel")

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
    @State private var isSavingBackup = false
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
                    Text("Read the tag again to see its current contents before retrying.")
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

// MARK: - Unsupported card

private struct UnsupportedCardView: View {
    let identity: CardIdentity

    var body: some View {
        ContentUnavailableView {
            Label("Unsupported Tag", systemImage: "questionmark.circle")
        } description: {
            VStack(spacing: Theme.Spacing.s) {
                // Windows says only "Tag not compatible" and disposes the reader handle
                // (`MainForm.cs:222-230`). Saying *what* was found costs nothing and is the
                // difference between a dead end and a diagnosis.
                Text(reason)
                Text(identity.atr.isEmpty ? "No ATR returned" : "ATR  " + identity.atr.hexStringSpaced)
                    .font(Theme.monoSmall)
                    .foregroundStyle(Theme.tertiaryLabel)
                    .textSelection(.enabled)
            }
        } actions: {
            if !identity.atr.isEmpty {
                Button("Copy ATR") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(identity.atr.hexStringSpaced, forType: .string)
                }
            }
        }
    }

    private var reason: String {
        if !identity.type.isSupported {
            return "\(identity.type.description) cannot carry the Creality spool layout. "
                 + "These tags are MIFARE Classic 1K."
        }
        if identity.uid.count != 4 {
            return "This tag has a \(identity.uid.count)-byte UID. "
                 + "The sector-key derivation consumes exactly four UID bytes, "
                 + "so a longer UID would silently produce the wrong key."
        }
        return identity.uidFailure ?? "The tag did not identify itself."
    }
}

// MARK: - Write confirmation

/// The gate every write passes through.
///
/// DECISIONS D-006 in one screen: what is on the tag now, what will be on it afterwards, which
/// rows actually change, that a full backup is taken first, and — when the tag is blank and
/// programming it would rewrite the sector-1 trailer — a separate, explicit opt-in that starts off.
///
/// Cancel is the default button, preserving the deliberate "default = safe" choice the Windows
/// message boxes make (`MainForm.cs:657, 802`).
private struct WriteConfirmationSheet: View {
    let plan: WritePlan
    @ObservedObject var settings: AppSettings
    let completion: (Bool) -> Void

    /// Per-write acknowledgement. Always starts off, even for someone programming a batch, so a
    /// trailer write is never a single click.
    @State private var trailerAcknowledged = false
    @FocusState private var cancelFocused: Bool

    /// Two independent gates on a trailer write, per D-006: the persistent advanced opt-in in
    /// Settings, and this one write's acknowledgement.
    private var canWrite: Bool {
        guard plan.requiresTrailerWrite else { return true }
        return settings.advancedTagOperations && trailerAcknowledged
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.l) {
            header
            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Spacing.l) {
                    diffTable
                    if plan.requiresTrailerWrite { trailerWarning }
                    backupNote
                }
                .padding(.vertical, Theme.Spacing.s)
            }
            .frame(maxHeight: 340)

            Divider()
            footer
        }
        .padding(Theme.Spacing.xl)
        .frame(width: 620)
        .background(Theme.background)
        .onAppear { cancelFocused = true }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            Text("Write to tag \(plan.uid.hexStringSpaced)?")
                .font(.title3.bold())
            Text(subtitle)
                .font(.callout)
                .foregroundStyle(Theme.secondaryLabel)
            if !plan.materialLabel.isEmpty {
                Text(plan.materialLabel)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(Theme.accent)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var subtitle: String {
        switch plan.currentCondition {
        case .blank:
            return "This tag is blank. Writing programs it for the first time."
        case .programmed:
            return "This tag already holds a spool record. The values below will be replaced."
        case .unrecognisedPayload:
            return "This tag holds data that does not decode as a spool record. It will be replaced."
        }
    }

    private var diffTable: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            Text("Changes")
                .font(.headline)
            VStack(spacing: 0) {
                ForEach(plan.rows) { row in
                    HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.m) {
                        Text(row.label)
                            .font(.callout)
                            .foregroundStyle(Theme.secondaryLabel)
                            .frame(width: 150, alignment: .leading)
                        Text(row.before)
                            .font(Theme.monoSmall)
                            .foregroundStyle(row.changed ? Theme.secondaryLabel : Theme.tertiaryLabel)
                            .strikethrough(row.changed, color: Theme.secondaryLabel)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Image(systemName: row.changed ? "arrow.right" : "equal")
                            .imageScale(.small)
                            .foregroundStyle(row.changed ? Theme.accent : Theme.tertiaryLabel)
                            .accessibilityHidden(true)
                        Text(row.after)
                            .font(Theme.monoSmall)
                            .fontWeight(row.changed ? .bold : .regular)
                            .foregroundStyle(row.changed ? Theme.label : Theme.tertiaryLabel)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.vertical, Theme.Spacing.xs)
                    .padding(.horizontal, Theme.Spacing.s)
                    .background(row.changed ? Theme.accent.opacity(0.08) : Color.clear)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(row.changed
                        ? "\(row.label) changes from \(row.before) to \(row.after)"
                        : "\(row.label) unchanged at \(row.after)")
                }
            }
            .background(Theme.surfaceRecessed,
                        in: RoundedRectangle(cornerRadius: Theme.cornerRadiusSmall))
            .overlay(RoundedRectangle(cornerRadius: Theme.cornerRadiusSmall)
                .strokeBorder(Theme.separator, lineWidth: Theme.hairline))

            if plan.changedRows.isEmpty && !plan.requiresTrailerWrite {
                Label("Nothing would change. Writing is safe but pointless.",
                      systemImage: "info.circle")
                    .font(.callout)
                    .foregroundStyle(Theme.secondaryLabel)
            }
        }
    }

    private var trailerWarning: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            Label("This rewrites the sector 1 keys", systemImage: "key.horizontal.fill")
                .font(.headline)
                .foregroundStyle(Theme.warning)
            Text("Sector 1 is still on the factory key, so programming it writes block 7 — the "
                 + "sector trailer — with the key derived from this tag's UID. The access bits are "
                 + "read and preserved, never authored, and the write is refused outright if they "
                 + "read back as zeros. Even so, a trailer write cannot be undone by this app.")
                .font(.callout)
                .foregroundStyle(Theme.secondaryLabel)
                .fixedSize(horizontal: false, vertical: true)
            Divider()
            // Gate 1 — the persistent advanced opt-in. Nothing in this app writes a sector
            // trailer while it is off, and it is revocable from Settings ▸ Advanced.
            Toggle("Allow writing sector keys (advanced)", isOn: $settings.advancedTagOperations)
                .toggleStyle(.checkbox)
                .help("Also in Settings ▸ Advanced. Stays on until you turn it off.")
            // Gate 2 — this write only. Resets every time the sheet opens.
            Toggle("I understand this permanently changes the tag's sector 1 key",
                   isOn: $trailerAcknowledged)
                .toggleStyle(.checkbox)
                .disabled(!settings.advancedTagOperations)
        }
        .padding(Theme.Spacing.m)
        .background(Theme.warning.opacity(0.10),
                    in: RoundedRectangle(cornerRadius: Theme.cornerRadiusSmall))
        .overlay(RoundedRectangle(cornerRadius: Theme.cornerRadiusSmall)
            .strokeBorder(Theme.warning.opacity(0.4), lineWidth: Theme.hairline))
    }

    private var backupNote: some View {
        Label("Every sector that can be authenticated is dumped before the first write. "
              + "You can save that dump from the result panel afterwards.",
              systemImage: "arrow.counterclockwise.circle")
            .font(.callout)
            .foregroundStyle(Theme.secondaryLabel)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var footer: some View {
        HStack(spacing: Theme.Spacing.m) {
            Text("Tag ID \(plan.uid.hexStringSpaced)")
                .font(Theme.monoSmall)
                .foregroundStyle(Theme.tertiaryLabel)
            Spacer()
            Button("Cancel") { completion(false) }
                .keyboardShortcut(.cancelAction)
                .focused($cancelFocused)
            Button(plan.requiresTrailerWrite ? "Program Tag" : "Write Tag") { completion(true) }
                .buttonStyle(.borderedProminent)
                .disabled(!canWrite)
                .help(canWrite
                      ? "Writes the values above to the tag"
                      : "Allow sector-key writes and confirm the change first")
        }
    }
}

// MARK: - Layout helper

private struct CenteredMessage<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack {
            Spacer()
            content
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(Theme.Spacing.xl)
    }
}
