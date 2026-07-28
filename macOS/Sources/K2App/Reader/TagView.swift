import SwiftUI
import K2Core

/// The primary screen: what is on the reader, what is on the tag, and what to write to it.
///
/// ## Two modes, one switch
///
/// The screen is a **mode selector**, not a pair of actions. The Read/Write switch in the action
/// bar is always enabled and always visible; it chooses which of two screens is showing:
///
/// * **Read** — the reading experience. Empty reader → "Place a Tag on the Reader"; tag present →
///   it is read automatically and its decoded record is shown; locked, unsupported and
///   unparseable tags each get their own state.
/// * **Write** — ``WriteModeView``: the material cascade, prefilled from the last read, usable
///   with nothing on the reader at all.
///
/// Both modes' state lives in ``TagViewModel``, so switching is free in both directions: nothing
/// composed is lost by looking at a tag, and nothing read is lost by composing a write.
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
            // Read mode reads on arrival, once per tag. `autoReadIfNeeded` is keyed on the UID, so
            // this can fire as often as the monitor republishes without re-reading.
            Task { await model.autoReadIfNeeded(card: card) }
        }
        .onChange(of: monitor.insertionCount) { _, _ in
            Task { await model.autoReadIfNeeded(card: monitor.state.card) }
        }
        // Switching *into* Read with a tag already sitting there reads it too — otherwise the
        // screen would show a tag it is refusing to look at.
        .onChange(of: model.mode) { _, _ in
            Task { await model.autoReadIfNeeded(card: monitor.state.card) }
        }
        .task {
            await model.prepareCatalog()
            // Coming back to this screen with a tag already sitting on the reader fires no
            // `onChange` — the value never changed, the view did. Read it anyway; the UID key
            // still makes this a no-op if that tag has already been read.
            await model.autoReadIfNeeded(card: monitor.state.card)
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
        case let .idle(devices, _):
            if let retained = model.retainedRead { return "Last read \(retained.uid.hexStringSpaced)" }
            return devices.first ?? "Reader ready"
        case let .cardPresent(identity): return identity.uidSpaced
        }
    }

    // MARK: - Mode switch

    @ViewBuilder
    private var content: some View {
        switch model.mode {
        case .read:
            readMode
        case .write:
            // Deliberately not a function of `monitor.state`: the form is usable with an empty
            // reader, a missing reader, and a PC/SC subsystem that never started.
            WriteModeView(monitor: monitor, model: model)
        }
    }

    // MARK: - Read mode

    @ViewBuilder
    private var readMode: some View {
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
            // The tag has gone, but what was read off it has not. Lifting a tag used to wipe the
            // screen back to the empty state mid-read-through; the record now stays, clearly
            // labelled as a memory rather than as the tag in hand.
            if let retained = model.retainedRead {
                retainedBody(retained, note: note)
            } else {
                CenteredMessage {
                    ContentUnavailableView {
                        Label("Place a Tag on the Reader",
                              systemImage: "dot.radiowaves.left.and.right")
                    } description: {
                        VStack(spacing: Theme.Spacing.s) {
                            // Device names, never a PC/SC slot count: one ACR1552 publishes two
                            // slots and calling that "2 readers" is a lie about the user's
                            // hardware.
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
            }
            .padding(Theme.Spacing.xl)
            .frame(maxWidth: 720, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
    }

    /// The same record, after its tag has been lifted.
    ///
    /// Deliberately the *same* two-card layout as ``tagBody(_:)`` — this is not a lesser view of a
    /// lesser thing, it is the read the user just took. Only the top card changes: it names itself
    /// the last tag read, carries that tag's UID, and offers the way out.
    @ViewBuilder
    private func retainedBody(_ retained: TagReadResult, note: String?) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.l) {
                RetainedTagCard(read: retained, model: model, settings: settings)
                TagContentsCard(model: model)
                if let note {
                    Label(note, systemImage: "exclamationmark.triangle")
                        .font(.callout)
                        .foregroundStyle(Theme.warning)
                        .fixedSize(horizontal: false, vertical: true)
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
            // Two different "no tag" states, and conflating them is what made lifting a tag feel
            // like the app had forgotten. Neutral rather than a warning tone on purpose: the tag
            // being off the reader is normal, and the word says so.
            if model.retainedRead != nil {
                return StatusPill(symbol: "tag.slash", text: "Tag removed", tone: .neutral)
            }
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

/// The mode switch, the current mode's primary action, and — when that action cannot run — the
/// reason in words.
///
/// The reason is rendered, not left to a tooltip. A disabled button with the explanation hidden
/// behind a hover is exactly the dead end this restructure exists to remove, and a tooltip is not
/// an answer for anyone using VoiceOver or a keyboard.
private struct ActionBar: View {
    @ObservedObject var monitor: ReaderMonitor
    @ObservedObject var model: TagViewModel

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

            if let reason = blockReason {
                Label(reason, systemImage: "info.circle")
                    .font(.callout)
                    .foregroundStyle(Theme.secondaryLabel)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 320, alignment: .trailing)
                    .multilineTextAlignment(.trailing)
            }

            // One sliding switch instead of two buttons, and a *mode* switch: it changes what the
            // screen shows and never touches the tag (DECISIONS D-006).
            TagActionSwitch(selection: $model.mode)

            primaryAction

            shortcutHosts
        }
        .padding(.horizontal, Theme.Spacing.xl)
        .padding(.vertical, Theme.Spacing.m)
        .background(Theme.surface)
    }

    @ViewBuilder
    private var primaryAction: some View {
        switch model.mode {
        case .read:
            // Keyed on the *live* read: with a retained record on screen and no tag on the
            // reader, "Read Again" would be offering something that cannot happen.
            Button(model.lastReadIsLive ? "Read Again" : "Read Tag") {
                Task { await model.read() }
            }
            .buttonStyle(.borderedProminent)
            .disabled(!model.canRead)
            .help(model.canRead
                  ? "Read the spool record from the tag again (⌘R)"
                  : unavailableExplanation)
            .accessibilityHint(model.canRead ? "" : unavailableExplanation)

        case .write:
            Button("Write Tag…") {
                Task { await model.prepareWrite() }
            }
            .buttonStyle(.borderedProminent)
            .disabled(!model.canWrite)
            .help(model.canWrite
                  ? "Review the changes before anything is written (⇧⌘W)"
                  : unavailableExplanation)
            .accessibilityHint(model.canWrite ? "" : unavailableExplanation)
        }
    }

    /// ⌘R and ⇧⌘W work in either mode, so they are hosted on hidden buttons rather than on the
    /// visible primary action — which only exists for one mode at a time.
    @ViewBuilder
    private var shortcutHosts: some View {
        Button("Read Tag") {
            model.mode = .read
            Task { await model.read() }
        }
        .keyboardShortcut("r", modifiers: .command)
        .disabled(!model.canRead)
        .hidden()
        .frame(width: 0, height: 0)
        .accessibilityHidden(true)

        Button("Write Tag…") {
            Task { await model.prepareWrite() }   // switches to Write mode itself
        }
        .keyboardShortcut("w", modifiers: [.command, .shift])
        .disabled(!model.canWrite)
        .hidden()
        .frame(width: 0, height: 0)
        .accessibilityHidden(true)
    }

    /// The same explanation, always a sentence — for the tooltip and the VoiceOver hint on a
    /// button that is disabled for a reason the rendered label is not currently showing.
    private var unavailableExplanation: String {
        if model.activity.isRunning { return model.activity.label }
        return blockReason ?? "Unavailable right now."
    }

    /// Why the current mode's action cannot run, or `nil` when it can.
    private var blockReason: String? {
        if model.activity.isRunning { return nil }   // the spinner already says what is happening
        switch monitor.state {
        case .starting:
            return "Connecting to the reader…"
        case .subsystemUnavailable:
            return "The smart card service is unavailable."
        case .noReader:
            return "Connect a reader, then place a tag on it."
        case .idle:
            guard model.mode == .read else { return "Place a tag on the reader to write" }
            // The record on screen is a memory; saying so here is what stops the disabled Read
            // button from looking like a bug.
            return model.retainedRead == nil
                ? "Place a tag on the reader to read"
                : "Tag removed — put it back on the reader to read it again"
        case let .cardPresent(identity):
            guard identity.isUsable else { return "This tag is not supported." }
            if model.mode == .write, let issue = model.draft.validationIssues.first { return issue }
            return nil
        }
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

/// The identity card for a tag that has been lifted off the reader.
///
/// It is the twin of ``TagIdentityCard`` and shows the same facts, with three differences that
/// exist so the state can never be mistaken for a tag that is still present: the title says which
/// tag it is talking about, a sentence states in words that the tag is gone and what that costs,
/// and there is a way out.
private struct RetainedTagCard: View {
    let read: TagReadResult
    @ObservedObject var model: TagViewModel
    @ObservedObject var settings: AppSettings

    var body: some View {
        Card("Last Tag Read", symbol: "clock.arrow.circlepath", accessory: AnyView(pill)) {
            VStack(alignment: .leading, spacing: Theme.Spacing.s) {
                Label("Tag \(read.uid.hexStringSpaced) is no longer on the reader. Everything "
                      + "below is what was read from it, kept until you clear it or read "
                      + "another tag.",
                      systemImage: "tag.slash")
                    .font(.callout)
                    .foregroundStyle(Theme.secondaryLabel)
                    .fixedSize(horizontal: false, vertical: true)

                ValueRow(label: "Tag ID", value: read.uid.hexStringSpaced)
                if settings.showKeyMaterial {
                    ValueRow(label: "Sector 1 key",
                             value: read.sector1Key.description,
                             annotation: "key \(read.sector1KeyType.description)")
                    ValueRow(label: "Derived key", value: read.derivedKey.description)
                }

                Divider()

                HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.m) {
                    Text("Reading and writing need the tag back on the reader.")
                        .font(.callout)
                        .foregroundStyle(Theme.tertiaryLabel)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: Theme.Spacing.s)
                    Button("Clear") { model.clearRetainedRead() }
                        .keyboardShortcut(.delete, modifiers: .command)
                        .help("Forgets this record and goes back to waiting for a tag (⌘⌫). "
                              + "The write form keeps its values.")
                        .accessibilityHint("Clears the last tag read from this screen")
                }
            }
        }
    }

    /// The same lock state ``TagIdentityCard`` shows — it is a property of the record, not of the
    /// tag being in the field.
    @ViewBuilder
    private var pill: some View {
        if read.isProgrammed {
            StatusPill(symbol: "lock.fill", text: "Keyed", tone: .caution)
                .help("Sector 1 carried the UID-derived key: this tag has been programmed.")
        } else {
            StatusPill(symbol: "lock.open.fill", text: "Factory key", tone: .neutral)
                .help("Sector 1 still opened with the factory key FFFFFFFFFFFF.")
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
            // Reached only in the moment between a tag being seen and the automatic read
            // starting, or after a read was cancelled by the tag leaving mid-flight.
            Text("Not read yet. Reading starts on its own; press Read Tag (⌘R) to try again.")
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
                // Switches to Write mode as well as loading — filling in a form the user cannot
                // see would look like nothing happened.
                Button("Load into Write Form", action: onLoad)
                    .help("Copies this tag's values into the write form and switches to Write")
            }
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
