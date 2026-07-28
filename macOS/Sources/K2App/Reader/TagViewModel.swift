import Foundation
import SwiftUI
import Combine
import K2Core

// MARK: - What is on the tag

/// The condition of the tag currently on the reader, after a read.
///
/// The Windows app collapses all of this into four toasts — `Empty tag`, `Data read from tag`,
/// `Unknown or empty tag`, `Error reading tag` (`MainForm.cs:397-432`) — and shows no persistent
/// indication of which one you are in. Each case here is a distinct rendered state.
enum TagCondition: Equatable {
    /// Sector 1 opened with the factory key and holds no valid record: a fresh, unprogrammed tag.
    case blank
    /// Sector 1 opened and decoded to a valid Creality record.
    case programmed(SpoolRecord)
    /// Sector 1 opened with the derived key — so this tag was written by an app in this family —
    /// but the payload does not parse. A newer layout, or a damaged tag.
    case unrecognisedPayload(String)

    var record: SpoolRecord? {
        if case let .programmed(record) = self { return record }
        return nil
    }
}

extension TagReadResult {
    var condition: TagCondition {
        if let record { return .programmed(record) }
        if isProgrammed {
            return .unrecognisedPayload(recordError?.localizedDescription
                                        ?? "The tag's sector 1 did not decode to a spool record.")
        }
        return .blank
    }
}

// MARK: - The write form

/// The values the user composes before writing, and the rules that turn them into a `SpoolRecord`.
///
/// Kept deliberately independent of the material-catalogue screen: `applySelection` is the seam
/// the Materials screen fills in, and until then the id can be typed directly. Validation happens
/// on commit, never by blocking keystrokes — the Windows app suppresses Ctrl+V in its numeric
/// fields (`FilamentForm.cs:430-442`), which is listed as a non-goal.
struct SpoolDraft: Equatable {
    /// `base.id` from the material database: exactly 5 characters.
    ///
    /// This is the single value written to the tag, and it is what the vendor → material cascade
    /// resolves to — exactly `GetMaterialID(vendor, name)` in `MainForm.cs:949-956`.
    var materialID: String = ""
    /// Human label for `materialID`, e.g. `Creality · Hyper PLA`. Display only.
    var materialLabel: String = ""
    var color: Color = Color(nsColor: NSColor(rgbHex: 0x0000FF))   // `MainForm.cs:60` default
    var weight: FilamentLength = .kg1
    /// Written to sector 2 in plaintext. Advisory — the Arduino firmware writes a constant there.
    var printerType: PrinterType? = .k2
    /// `MainForm.cs:451` hard-codes `000001`; exposed because Android and the Arduino do not.
    var serialNumber: String = SpoolRecord.defaultSerialNumber

    var colorHex: String { color.rgb8.hexString }

    /// The sector-2 string. `nil` printer type writes 48 spaces, matching a tag whose printer
    /// field was never set.
    var printerTypeString: String { printerType?.rawValue.uppercased() ?? "" }

    /// Field-level problems, in the order they should be reported. Empty means the draft is
    /// writable.
    var validationIssues: [String] {
        var issues: [String] = []
        let id = materialID.trimmingCharacters(in: .whitespaces)
        if id.isEmpty {
            issues.append("Enter a material ID.")
        } else if id.utf8.count != 5 {
            issues.append("Material ID must be exactly 5 characters (it is \(id.utf8.count)).")
        } else if !id.allSatisfy(\.isNumber) {
            issues.append("Material ID must be digits only.")
        }
        let serial = serialNumber.trimmingCharacters(in: .whitespaces)
        if serial.utf8.count != 6 || !serial.allSatisfy(\.isNumber) {
            issues.append("Serial number must be exactly 6 digits.")
        }
        return issues
    }

    var isValid: Bool { validationIssues.isEmpty }

    /// Value equality that compares the colour by its encoded hex rather than by `Color`'s own
    /// `Equatable`, which compares colour *providers*: two colours built from different spaces
    /// that quantise to the same 8-bit triple are the same draft as far as a tag is concerned.
    ///
    /// Used to tell "the user has changed the form" from "the form is still what we put in it",
    /// which decides whether a fresh read may adopt the form (see ``TagViewModel/draftIsEdited``).
    func hasSameValues(as other: SpoolDraft) -> Bool {
        materialID == other.materialID
            && weight == other.weight
            && serialNumber == other.serialNumber
            && printerType == other.printerType
            && colorHex == other.colorHex
    }

    /// Builds the record, or throws the first `SpoolRecordError` the domain layer reports.
    func makeRecord() throws -> SpoolRecord {
        try SpoolRecord(materialId: materialID.trimmingCharacters(in: .whitespaces),
                        colorRGB: colorHex,
                        filamentLength: weight,
                        serialNumber: serialNumber.trimmingCharacters(in: .whitespaces))
    }
}

// MARK: - The write plan

/// One row of the pre-write diff.
struct WriteDiffRow: Identifiable, Equatable {
    let id: String
    let label: String
    let before: String
    let after: String
    var changed: Bool { before != after }
}

/// Everything the confirmation sheet needs, computed from a fresh read of the tag in hand.
///
/// DECISIONS D-006: "read-before-write with a full pre-write diff shown to the user; explicit
/// confirmation for any destructive operation; automatic backup dump of all readable sectors
/// before any write; key/trailer modification gated behind an explicit advanced toggle."
/// This type is that decision made concrete — nothing writes without one.
struct WritePlan: Identifiable, Equatable {
    let id = UUID()
    /// The tag this plan was computed against. Re-checked at commit time; a swapped tag aborts.
    let uid: [UInt8]
    let record: SpoolRecord
    /// `Creality · Hyper PLA`, when the catalogue could name the id. Display only.
    let materialLabel: String
    let printerTypeString: String
    let currentCondition: TagCondition
    let rows: [WriteDiffRow]
    /// Sector 1 is still on the factory key, so programming it rewrites the sector trailer
    /// (block 7) with the derived key. Irreversible, and the reason for the extra opt-in.
    let requiresTrailerWrite: Bool
    /// Sector 2's current printer string, or nil when sector 2 could not be read.
    let currentPrinterType: String?
    let derivedKey: MifareKey

    var hasChanges: Bool { rows.contains(where: \.changed) || requiresTrailerWrite }
    var changedRows: [WriteDiffRow] { rows.filter(\.changed) }
}

/// The outcome of a completed write.
enum WriteOutcome: Equatable {
    case succeeded(WriteSummary)
    case failed(String)
}

/// A flattened, `Equatable` view of `TagWriteResult` — the result type itself is not `Equatable`
/// and carries a whole card dump, which the view layer has no business diffing.
struct WriteSummary: Equatable {
    let uid: [UInt8]
    let wasAlreadyProgrammed: Bool
    let wroteTrailer: Bool
    let wroteSector2: Bool
    let blocksWritten: [Int]
    let backupSectorCount: Int
    let backupFailedSectors: [Int]
    /// The backup rendered as a text dump, ready to be written to disk on request.
    let backupDump: String
}

// MARK: - Material catalogue

/// The filament catalogue for one printer family, loaded off the main actor.
///
/// This is the data behind the printer → brand → material cascade that `MainForm` drives with
/// three chained `SelectedIndexChanged` handlers (`MainForm.cs:723-736, 938-956`). The cascade is
/// preserved; only its plumbing changes.
///
/// It is deliberately read-only. Adding, editing and deleting filaments belongs to the Materials
/// screen; this is the tag screen's view of the same `MaterialDatabase`.
@MainActor
final class MaterialCatalog: ObservableObject {

    enum State: Equatable {
        case idle
        case loading
        case ready
        /// No catalogue for this family — typically a shipped bundle with no seed JSON. The write
        /// form falls back to manual ID entry rather than becoming unusable.
        case unavailable(String)
    }

    @Published private(set) var state: State = .idle
    @Published private(set) var printerType: PrinterType?
    @Published private(set) var filaments: [Filament] = []

    /// Distinct brands, sorted. `MainForm` populates this from `GetVendors()`.
    @Published private(set) var vendors: [String] = []

    var isReady: Bool { state == .ready && !filaments.isEmpty }

    /// Filaments for one brand, sorted by name — `GetMaterialsByBrand` (`MainForm.cs:938-947`).
    func materials(forVendor vendor: String) -> [Filament] {
        filaments
            .filter { $0.vendor == vendor }
            .sorted { ($0.name, $0.id) < ($1.name, $1.id) }
    }

    func filament(id: String) -> Filament? {
        filaments.first { $0.id == id }
    }

    /// Loads (and seeds, on first run) the catalogue for a family.
    func load(_ type: PrinterType?) async {
        printerType = type
        guard let type else {
            filaments = []
            vendors = []
            state = .unavailable("No printer family selected.")
            return
        }
        state = .loading

        // `MaterialDatabase` is documented as not thread-safe and is not `Sendable`; it is
        // therefore created, used and destroyed entirely inside the detached task, which returns
        // only the `Sendable` `Filament` values.
        let outcome = await Task.detached(priority: .userInitiated) { () -> Result<[Filament], Error> in
            do {
                let storage = try MaterialStorage.applicationSupport()
                let database = MaterialDatabase(printerType: type, storage: storage)
                return .success(try database.load())
            } catch {
                return .failure(error)
            }
        }.value

        guard printerType == type else { return }   // the user moved on while we loaded

        switch outcome {
        case let .success(list):
            filaments = list
            vendors = Set(list.map(\.vendor)).sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
            state = list.isEmpty
                ? .unavailable("The \(type.displayName) catalogue is empty.")
                : .ready
        case let .failure(error):
            filaments = []
            vendors = []
            state = .unavailable(error.localizedDescription)
        }
    }
}

// MARK: - Prefill

/// A snapshot of the last spool record read off a tag, kept so the write form can offer it once
/// that tag is gone.
///
/// Deliberately a value copy rather than a reference to `TagReadResult`: it has to stay valid
/// after the tag it came from has been lifted off the reader, and it must not be confused with
/// "what is on the tag in hand right now".
struct TagPrefill: Equatable {
    let uid: [UInt8]
    let record: SpoolRecord
    /// Sector 2's plaintext printer string, when sector 2 was readable.
    let printerType: String?

    /// `70 4E 7C 39` — the spacing used everywhere else a UID is shown.
    var uidSpaced: String { uid.hexStringSpaced }
}

// MARK: - View model

/// Drives the tag read/write screen.
///
/// Owns no PC/SC state of its own: every card touch goes through ``ReaderMonitor/withCard(_:)``,
/// which serialises it against presence polling.
@MainActor
final class TagViewModel: ObservableObject {

    enum Activity: Equatable {
        case idle
        case reading
        case preparingWrite
        case writing

        var isRunning: Bool { self != .idle }

        var label: String {
            switch self {
            case .idle: return ""
            case .reading: return "Reading tag…"
            case .preparingWrite: return "Checking tag…"
            case .writing: return "Writing tag…"
            }
        }
    }

    /// Which half of the screen is showing.
    ///
    /// Lives here, not in a view's `@State`, for two reasons. It has to survive the view being
    /// rebuilt — leaving the Tag screen for Materials and coming back would otherwise snap the
    /// screen back to Read — and, more importantly, everything each mode shows (``lastRead``,
    /// ``draft``, ``prefill``, ``writeOutcome``) already lives here, so mode belongs with it.
    /// Switching modes therefore discards nothing in either direction: Write → Read → Write finds
    /// the composed form untouched, Read → Write → Read finds the decoded record untouched.
    @Published var mode: TagMode = .read

    @Published private(set) var activity: Activity = .idle

    /// The last tag this app successfully read, **kept after that tag leaves the reader**.
    ///
    /// It used to be cleared the moment the tag was lifted, which threw away the thing the user
    /// had just gone to the trouble of reading: the screen snapped back to "Place a Tag on the
    /// Reader" while they were still looking at it. It now survives removal, and Read mode keeps
    /// rendering it, labelled as the last tag read (``retainedRead``).
    ///
    /// It is still replaced — not accumulated — the moment a *different* tag arrives, so nothing
    /// on screen ever describes a tag other than the one in hand while a tag is in hand. Use
    /// ``lastReadIsLive`` to tell the two apart.
    @Published private(set) var lastRead: TagReadResult?
    /// Why the last read failed. Distinct from "no tag" — this means a tag was there and would
    /// not open.
    @Published private(set) var readFailure: String?
    @Published private(set) var writeOutcome: WriteOutcome?

    /// The pending confirmation. Non-nil presents the write sheet.
    @Published var pendingPlan: WritePlan?

    @Published var draft = SpoolDraft()

    /// Nearest named colour for the draft swatch, resolved off the main actor.
    @Published private(set) var draftColorName: String?

    // MARK: Prefill from the last read

    /// The last spool record this app successfully read, kept **after** the tag has left the
    /// reader.
    ///
    /// That outliving is the whole point: the flow the write form exists for is "read the spool I
    /// have, take that tag off, put a fresh tag on, write the same thing". ``lastRead`` is cleared
    /// the moment the tag is lifted (it describes the tag in hand); this does not.
    @Published private(set) var prefill: TagPrefill?

    /// The UID whose values are currently loaded into ``draft``, when any. Drives the
    /// "From tag 70 4E 7C 39" provenance note.
    @Published private(set) var draftSourceUID: [UInt8]?

    /// ``draft`` as this class last set it. Anything else means the user has typed or picked
    /// something since, which is what stops a fresh read from overwriting composed work.
    @Published private(set) var draftBaseline = SpoolDraft()

    /// True when the form no longer matches what was last loaded into it.
    var draftIsEdited: Bool { !draft.hasSameValues(as: draftBaseline) }

    /// True when the form holds exactly the values read off ``prefill``'s tag.
    var draftMatchesPrefill: Bool {
        guard let prefill else { return false }
        return draftSourceUID == prefill.uid && !draftIsEdited
    }

    // MARK: Recently used colours

    /// Colours this user has actually written to a tag or read off one, most recent first,
    /// de-duplicated and capped at ``recentColorLimit``. Persisted, so the palette is still
    /// useful on the next launch.
    ///
    /// This exists because there is no filament palette to read out of the material database. All
    /// 98 records in the shipped database carry exactly one `base.colors` entry and it is always
    /// `#ffffff` or `#000000` — a placeholder, which is why the Windows app never reads the field.
    /// The palette that is genuinely useful is therefore the one the user's own use builds up.
    @Published private(set) var recentColors: [String] = []

    static let recentColorLimit = 8

    // MARK: Material cascade

    /// The catalogue behind the brand → material pickers.
    let catalog = MaterialCatalog()

    /// Currently selected brand. Empty when the catalogue is not loaded.
    @Published private(set) var selectedVendor: String = ""

    /// True when the user has chosen to type an ID instead of picking one. Forced on whenever the
    /// catalogue is unavailable, so the write form is never a dead end.
    @Published var manualMaterialEntry = false

    var materialsForSelectedVendor: [Filament] {
        catalog.materials(forVendor: selectedVendor)
    }

    /// Whether the pickers can drive the ID, or the user has to type it.
    var usesCatalog: Bool { catalog.isReady && !manualMaterialEntry }

    /// UID the current `lastRead` belongs to, so a tag swap invalidates the panel.
    private var readUID: [UInt8]?

    /// UID the automatic read has already fired for.
    ///
    /// Keyed on the UID, not on a "has read" flag, so a tag is read once per arrival: it is not
    /// re-read while it sits on the antenna, a *different* tag is read immediately, and a failed
    /// read stays failed instead of retrying in a loop against a tag that will not open.
    private var autoReadUID: [UInt8]?

    private unowned let monitor: ReaderMonitor
    private let toasts: ToastCenter
    private let defaults: UserDefaults

    /// Preference keys owned by this screen. Prefixed like ``AppSettings/Keys`` so they never
    /// collide with the Windows registry values.
    enum StorageKeys {
        static let recentColors = "K2RecentTagColors"
    }

    init(monitor: ReaderMonitor, toasts: ToastCenter, defaults: UserDefaults = .standard) {
        self.monitor = monitor
        self.toasts = toasts
        self.defaults = defaults
        self.recentColors = Self.sanitisedColors(defaults.stringArray(forKey: StorageKeys.recentColors) ?? [])
    }

    // MARK: Derived state

    var condition: TagCondition? { lastRead?.condition }

    /// True when ``lastRead`` describes the tag that is on the reader right now.
    ///
    /// The distinction the retained record depends on: everything that claims to describe the tag
    /// in hand has to check this, and everything that is a memory of a tag must not.
    var lastReadIsLive: Bool {
        guard let lastRead else { return false }
        return monitor.state.card?.uid == lastRead.uid
    }

    /// The last read, when its tag is no longer on the reader — i.e. the record Read mode keeps
    /// showing instead of falling back to its empty state. Nil while the tag is still present.
    var retainedRead: TagReadResult? { lastReadIsLive ? nil : lastRead }

    var canRead: Bool {
        monitor.state.card?.isUsable == true && !activity.isRunning
    }

    var canWrite: Bool {
        monitor.state.card?.isUsable == true && !activity.isRunning && draft.isValid
    }

    // MARK: Material cascade actions

    /// Step 1 of the cascade — `PrinterModel_SelectedIndexChanged` (`MainForm.cs:723-736`):
    /// load that family's catalogue, then repopulate brands and select the first.
    ///
    /// The printer choice does double duty exactly as it does on Windows: it selects the
    /// catalogue *and* it is the string written to sector 2.
    func printerTypeChanged(to type: PrinterType?) async {
        draft.printerType = type
        await catalog.load(type)
        if catalog.isReady {
            manualMaterialEntry = false
            selectVendor(preferredVendor() ?? catalog.vendors.first ?? "")
        } else {
            // No catalogue: the ID field becomes the input, pre-filled with whatever was there.
            manualMaterialEntry = true
            selectedVendor = ""
        }
    }

    /// Step 2 — `VendorName_SelectedIndexChanged` (`MainForm.cs:938-947`): repopulate materials
    /// for the brand and select index 0.
    func selectVendor(_ vendor: String) {
        selectedVendor = vendor
        let materials = catalog.materials(forVendor: vendor)
        if let keep = materials.first(where: { $0.id == draft.materialID }) {
            selectMaterial(keep)          // the current id is still valid under the new brand
        } else {
            selectMaterial(materials.first)
        }
    }

    /// Step 3 — `MaterialName_SelectedIndexChanged` (`MainForm.cs:949-956`):
    /// `GetMaterialID(vendor, name)` becomes the id written to the tag.
    func selectMaterial(_ filament: Filament?) {
        guard let filament else {
            draft.materialLabel = ""
            return
        }
        draft.materialID = filament.id
        draft.materialLabel = "\(filament.vendor) · \(filament.name)"
    }

    func selectMaterial(id: String) {
        selectMaterial(catalog.filament(id: id))
    }

    /// Keeps the current brand across a family switch when that brand still exists.
    private func preferredVendor() -> String? {
        if let current = catalog.filament(id: draft.materialID)?.vendor { return current }
        return catalog.vendors.contains(selectedVendor) ? selectedVendor : nil
    }

    /// Points the cascade at whichever filament carries `id`, if the catalogue knows it.
    /// Used after a read, so "load into write form" lands on the right rows.
    private func syncCascade(toMaterialID id: String) {
        guard let filament = catalog.filament(id: id) else {
            manualMaterialEntry = true
            return
        }
        manualMaterialEntry = false
        selectedVendor = filament.vendor
        draft.materialLabel = "\(filament.vendor) · \(filament.name)"
    }

    // MARK: Card lifecycle

    /// Reacts to the tag on the reader arriving, leaving or being swapped.
    ///
    /// ``prefill``, ``draft`` and ``mode`` deliberately survive all of it: they are the user's
    /// composition and their memory of the last tag, neither of which the hardware owns. As of the
    /// retained-record change, ``lastRead`` survives *removal* for the same reason — what was on
    /// the tag is knowledge, and lifting the tag does not unlearn it. It is still dropped when a
    /// **different** tag arrives, because then it would be a caption under the wrong photograph.
    func cardChanged(to identity: CardIdentity?) {
        guard identity?.uid != readUID else { return }
        readUID = identity?.uid
        pendingPlan = nil
        // A different tag — or an empty reader — re-arms the automatic read.
        if autoReadUID != identity?.uid { autoReadUID = nil }

        guard let identity else {
            // The tag was lifted. The decoded record stays on screen; only the state that
            // describes a live attempt against a tag that is no longer there goes.
            readFailure = nil
            writeOutcome = nil
            return
        }
        // Putting the *same* tag back returns to the live state with nothing reloaded: the record
        // on screen is already this tag's, and `autoReadIfNeeded` will not read it again.
        guard identity.uid != lastRead?.uid else { return }
        lastRead = nil
        readFailure = nil
        writeOutcome = nil
    }

    /// Forgets the retained record, putting Read mode back to "Place a Tag on the Reader".
    ///
    /// ``prefill`` and ``draft`` are deliberately untouched, the mirror of ``resetDraft()``:
    /// emptying one of the two screens must never quietly destroy the other's work. The write
    /// form keeps its values and keeps saying where they came from.
    func clearRetainedRead() {
        lastRead = nil
        readFailure = nil
        // Whatever is put on the reader next — including this same tag — is read from scratch.
        autoReadUID = nil
    }

    // MARK: Read

    /// Reads the tag as soon as one arrives, in Read mode, once per arrival.
    ///
    /// Read mode showing a tag's UID and then waiting to be asked for its contents is the wrong
    /// model: choosing Read *is* the request. This used to be gated behind an "automatic reading"
    /// preference that defaulted to off, which made the screen's whole purpose opt-in; that
    /// preference is gone.
    ///
    /// Write mode is pointedly excluded. Nothing about presenting a tag may start a write or open
    /// the confirmation sheet — D-006 does not bend.
    func autoReadIfNeeded(card: CardIdentity?) async {
        guard mode == .read else { return }
        guard let card, card.isUsable else { return }
        guard autoReadUID != card.uid else { return }
        guard lastRead?.uid != card.uid else { return }
        autoReadUID = card.uid
        await read()
    }

    func read() async {
        guard !activity.isRunning else { return }
        activity = .reading
        readFailure = nil
        defer { activity = .idle }

        do {
            let result = try await monitor.withCard { session, identity in
                guard identity.isUsable else { throw TagError.unsupportedCard(identity.type) }
                return try TagService(session: session).readTag()
            }
            lastRead = result
            readUID = result.uid
            autoReadUID = result.uid
            writeOutcome = nil
            switch result.condition {
            case .blank:
                toasts.info("Empty tag")
            case .programmed:
                toasts.success("Data read from tag")
            case .unrecognisedPayload:
                toasts.warning("Unknown or empty tag")
            }
            if let record = result.record { rememberColor(record.rgbHex) }
            await rememberForWriting(result)
        } catch {
            lastRead = nil
            readFailure = error.localizedDescription
            toasts.error("Error reading tag — \(error.localizedDescription)")
        }
    }

    /// Records a successful read as the write form's prefill, and adopts it when the form has
    /// nothing of the user's in it.
    ///
    /// The condition is the whole design: a pristine form (defaults, or values loaded from an
    /// earlier tag and untouched since) is adopted silently, so read-then-switch-to-write lands on
    /// "write this same spool again". A form the user has edited is never overwritten — Write →
    /// Read → Write has to come back to what they composed — and the read is offered as a button
    /// instead.
    private func rememberForWriting(_ result: TagReadResult) async {
        guard let record = result.record else { return }
        prefill = TagPrefill(uid: result.uid, record: record, printerType: result.printerType)
        guard !draftIsEdited else { return }
        await applyPrefill()
    }

    /// Copies ``prefill`` into the write form. The one path that loads a tag's values.
    func applyPrefill() async {
        guard let prefill else { return }
        if let name = prefill.printerType,
           let resolved = PrinterType(identifying: name),
           resolved != draft.printerType {
            await printerTypeChanged(to: resolved)
        }
        draft.materialID = prefill.record.materialId
        draft.color = Color(tagHex: prefill.record.rgbHex) ?? draft.color
        draft.weight = prefill.record.knownLength ?? .kg1
        draft.serialNumber = prefill.record.serialNumber
        syncCascade(toMaterialID: prefill.record.materialId)
        draftSourceUID = prefill.uid
        draftBaseline = draft
    }

    /// Loads the tag's current contents into the write form and shows it.
    ///
    /// The button behind this sits in Read mode, so it switches modes too — otherwise it would
    /// fill in a form the user cannot see.
    func loadDraftFromTag() async {
        guard let record = condition?.record, let read = lastRead else { return }
        prefill = TagPrefill(uid: read.uid, record: record, printerType: read.printerType)
        await applyPrefill()
        mode = .write
        toasts.info("Tag contents loaded into the write form")
    }

    /// Puts the form back to the app defaults and forgets that it came from a tag.
    ///
    /// ``prefill`` itself survives, so the banner turns from "these are tag X's values" into an
    /// offer to load them again — clearing the form should not also erase the read.
    func resetDraft() async {
        draft = SpoolDraft()
        draftSourceUID = nil
        // Cleared so the cascade falls back to the first brand rather than keeping the one the
        // last tag happened to use — "Reset to Defaults" has to mean it.
        selectedVendor = ""
        await printerTypeChanged(to: draft.printerType)
        draftBaseline = draft
    }

    /// First-run catalogue load. Called once from the view's `.task`.
    func prepareCatalog() async {
        guard catalog.state == .idle else { return }
        await printerTypeChanged(to: draft.printerType)
        // Selecting the first material of the first brand is initialisation, not the user
        // editing the form: re-baseline so the first read is still allowed to adopt it.
        draftBaseline = draft
    }

    // MARK: Write

    /// Step 1 of 2. Reads the tag, computes the diff, and presents the confirmation sheet.
    ///
    /// Nothing is written here. This is the whole point of D-006: a write is never one click.
    func prepareWrite() async {
        guard !activity.isRunning else { return }
        // ⇧⌘W and the Tag menu can fire this from Read mode; the form, the sheet's outcome and any
        // validation complaint all live in Write mode, so show it. Only ever reached from an
        // explicit user action — nothing automatic calls this.
        mode = .write
        guard draft.isValid else {
            toasts.error(draft.validationIssues.joined(separator: " "))
            return
        }

        let record: SpoolRecord
        do { record = try draft.makeRecord() }
        catch {
            toasts.error(error.localizedDescription)
            return
        }

        activity = .preparingWrite
        defer { activity = .idle }

        do {
            let current = try await monitor.withCard { session, identity in
                guard identity.isUsable else { throw TagError.unsupportedCard(identity.type) }
                return try TagService(session: session).readTag()
            }
            lastRead = current
            readUID = current.uid
            pendingPlan = Self.makePlan(current: current,
                                        record: record,
                                        materialLabel: draft.materialLabel,
                                        printerTypeString: draft.printerTypeString)
        } catch {
            toasts.error("Could not read the tag before writing — \(error.localizedDescription)")
        }
    }

    /// Step 2 of 2. Only ever called from the confirmation sheet's Write button.
    func commitWrite(_ plan: WritePlan) async {
        guard !activity.isRunning else { return }
        activity = .writing
        pendingPlan = nil
        defer { activity = .idle }

        do {
            let summary = try await monitor.withCard { session, identity in
                // A tag swapped between confirmation and commit must not inherit the
                // confirmation. This is the one check that makes the diff meaningful.
                guard identity.uid == plan.uid else {
                    throw WriteAbort.tagChanged(expected: plan.uid, found: identity.uid)
                }
                let result = try TagService(session: session)
                    .writeTag(record: plan.record, printerType: plan.printerTypeString)
                return WriteSummary(result)
            }
            writeOutcome = .succeeded(summary)
            rememberColor(plan.record.rgbHex)
            toasts.success("Data written to tag")
            // Re-read so the panel shows what is actually on the tag, not what we intended.
            await read()
        } catch {
            writeOutcome = .failed(error.localizedDescription)
            toasts.error("Write failed — \(error.localizedDescription)")
        }
    }

    func cancelPendingWrite() {
        pendingPlan = nil
    }

    // MARK: Recently used colours

    /// Records a colour the user has actually put on a tag or taken off one.
    ///
    /// Called from the two places a colour is *real* — a successful read of a decoded record, and
    /// a successful write — never from the colour picker, which would fill the list with every
    /// colour dragged past on the way to the intended one.
    func rememberColor(_ rawHex: String) {
        guard let hex = PaletteSwatch.normalisedHex(rawHex) else { return }
        var updated = recentColors.filter { $0 != hex }
        updated.insert(hex, at: 0)
        if updated.count > Self.recentColorLimit {
            updated.removeLast(updated.count - Self.recentColorLimit)
        }
        guard updated != recentColors else { return }
        recentColors = updated
        defaults.set(updated, forKey: StorageKeys.recentColors)
    }

    /// Defends against anything that is not a colour coming back out of `UserDefaults` — a
    /// hand-edited plist, or a value written by a future version with a different shape.
    private static func sanitisedColors(_ raw: [String]) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        for value in raw {
            guard let hex = PaletteSwatch.normalisedHex(value), seen.insert(hex).inserted else { continue }
            out.append(hex)
            if out.count == recentColorLimit { break }
        }
        return out
    }

    // MARK: Colour naming

    /// Resolves the nearest named colour for the draft swatch.
    ///
    /// Runs off the main actor: the lookup is a 31,861-row linear scan, which is 0.037 ms in a
    /// release build but ~14 ms in a debug one (`ColorMatcher` docs) — enough to be felt while
    /// dragging in the colour picker.
    func refreshDraftColorName() async {
        let hex = draft.colorHex
        let name = await Task.detached(priority: .utility) { () -> String? in
            guard let matcher = try? ColorMatcher.shared() else { return nil }
            return try? matcher.nearestName(forHex: hex)
        }.value
        guard hex == draft.colorHex else { return }   // colour moved on while we scanned
        draftColorName = name
    }

    // MARK: Plan construction

    static func makePlan(current: TagReadResult,
                         record: SpoolRecord,
                         materialLabel: String,
                         printerTypeString: String) -> WritePlan {
        let before = current.record
        func row(_ id: String, _ label: String, _ old: String?, _ new: String) -> WriteDiffRow {
            WriteDiffRow(id: id, label: label, before: old ?? "—", after: new)
        }

        var rows: [WriteDiffRow] = [
            row("material", "Material ID", before?.materialId, record.materialId),
            row("colour", "Colour", before.map { "#" + $0.rgbHex }, "#" + record.rgbHex),
            row("weight", "Weight",
                before.map { "\($0.weightGrams) g" },
                "\(record.knownLength?.grams ?? 1000) g"),
            row("length", "Filament length", before?.filamentLength, record.filamentLength),
            row("serial", "Serial number", before?.serialNumber, record.serialNumber),
            row("vendor", "Vendor ID", before?.vendorId, record.vendorId),
            row("batch", "Batch", before?.batch, record.batch),
            row("date", "Date group", before?.date.encoded, record.date.encoded)
        ]
        rows.append(WriteDiffRow(id: "printer",
                                 label: "Printer (sector 2)",
                                 before: current.printerType.flatMap { $0.isEmpty ? nil : $0 } ?? "—",
                                 after: printerTypeString.isEmpty ? "—" : printerTypeString))

        return WritePlan(uid: current.uid,
                         record: record,
                         materialLabel: materialLabel,
                         printerTypeString: printerTypeString,
                         currentCondition: current.condition,
                         rows: rows,
                         requiresTrailerWrite: !current.isProgrammed,
                         currentPrinterType: current.printerType,
                         derivedKey: current.derivedKey)
    }
}

// MARK: - Errors raised by the view-model layer itself

enum WriteAbort: Error, LocalizedError {
    case tagChanged(expected: [UInt8], found: [UInt8])

    var errorDescription: String? {
        switch self {
        case let .tagChanged(expected, found):
            return "The tag on the reader changed after you confirmed "
                 + "(expected \(expected.hexStringSpaced), found \(found.hexStringSpaced)). "
                 + "Nothing was written."
        }
    }
}

// MARK: - Backup rendering

extension WriteSummary {
    init(_ result: TagWriteResult) {
        self.uid = result.uid
        self.wasAlreadyProgrammed = result.wasAlreadyProgrammed
        self.wroteTrailer = result.wroteTrailer
        self.wroteSector2 = result.wroteSector2
        self.blocksWritten = result.writtenBlocks.keys.sorted()
        self.backupSectorCount = result.backup.filter { !$0.authFailed }.count
        self.backupFailedSectors = result.backup.filter(\.authFailed).map(\.sector)
        self.backupDump = WriteSummary.renderBackup(result)
    }

    /// The pre-write dump, in the same shape `k2diag dump` prints, so the two are comparable and
    /// either can be used to reconstruct a tag by hand.
    static func renderBackup(_ result: TagWriteResult) -> String {
        var lines: [String] = [
            "# CFS-RFID pre-write backup",
            "# Taken before the first write APDU (DECISIONS D-006).",
            "# UID:  \(result.uid.hexStringSpaced)",
            "# Key:  \(result.derivedKey.description)",
            "# Date: \(ISO8601DateFormatter().string(from: Date()))",
            ""
        ]
        for dump in result.backup {
            let sector = String(format: "%02d", dump.sector)
            if dump.authFailed {
                lines.append("S\(sector): AUTH FAILED — not backed up")
                continue
            }
            let keyLabel = "\(dump.key?.description ?? "?") key\(dump.keyType?.description ?? "?")"
            lines.append("S\(sector) [\(keyLabel)]:")
            for block in dump.blocks.keys.sorted() {
                let bytes = dump.blocks[block] ?? []
                let marker = MifareClassicCard.isTrailer(block: block) ? "T" : " "
                lines.append("   b\(String(format: "%02d", block))\(marker): "
                             + "\(bytes.hexStringSpaced)  |\(bytes.asciiDump)|")
            }
        }
        lines.append("")
        return lines.joined(separator: "\n")
    }
}
