import Foundation
import Combine
import K2Core

// MARK: - Observable state

/// What the reader hardware is doing right now.
///
/// Every case is a designed screen, not an error path — see `TagView`. In particular
/// `.subsystemUnavailable` and `.noReader` are distinct: the first means the PC/SC service itself
/// would not start, the second means it started and nothing is plugged in.
enum ReaderState: Equatable {
    /// Before the first poll completes.
    case starting
    /// `SCardEstablishContext` failed. PC/SC is broken, not merely empty.
    case subsystemUnavailable(String)
    /// PC/SC is up and reports zero readers.
    case noReader
    /// One or more reader **devices** are attached; none has a card. `note` carries an unusual
    /// connect failure (a sharing violation, say) so it is visible instead of looking like
    /// "no tag".
    case idle(devices: [String], note: String?)
    /// A card is on a reader.
    case cardPresent(CardIdentity)

    /// Physical devices, never PC/SC slots. See ``ReaderNaming``.
    var deviceNames: [String] {
        switch self {
        case let .idle(devices, _): return devices
        case let .cardPresent(identity): return [identity.deviceName]
        default: return []
        }
    }

    var card: CardIdentity? {
        if case let .cardPresent(identity) = self { return identity }
        return nil
    }

    var hasReader: Bool {
        switch self {
        case .idle, .cardPresent: return true
        case .starting, .noReader, .subsystemUnavailable: return false
        }
    }
}

/// Maps PC/SC slot names onto physical devices.
///
/// A single ACR1552 publishes two slots — `ACS ACR1552 1S CL Reader(1)` and `…(2)` — and a card
/// only ever lands on one of them. Presenting those as "2 readers" is simply wrong: the user owns
/// one device. Every slot is still polled; only the *presentation* is collapsed.
///
/// The Windows app sidesteps this by monitoring every slot and never showing a count at all
/// (`MainForm.cs:333`). This port shows the device name and, likewise, no slot count.
///
/// K2Core is growing a `ReaderDevice` type with the same grouping rule on `feat/macos-app`; when
/// it lands this enum becomes a thin forwarder and can be deleted.
enum ReaderNaming {

    /// Strips a trailing `(N)` slot suffix. Names without one are returned unchanged.
    static func deviceName(forSlot slot: String) -> String {
        var name = slot.trimmingCharacters(in: .whitespaces)
        guard name.hasSuffix(")"), let open = name.lastIndex(of: "(") else { return name }
        let digits = name[name.index(after: open)..<name.index(before: name.endIndex)]
        guard !digits.isEmpty, digits.allSatisfy(\.isNumber) else { return name }
        name = String(name[name.startIndex..<open])
        return name.trimmingCharacters(in: .whitespaces)
    }

    /// Distinct device names, in the order their first slot appeared.
    static func devices(from slots: [String]) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        for slot in slots {
            let device = deviceName(forSlot: slot)
            if seen.insert(device).inserted { out.append(device) }
        }
        return out
    }
}

/// What a single probe of a present card established, before any tag-level work.
struct CardIdentity: Equatable {
    /// The PC/SC slot the card was found on. Internal plumbing — do not show this to the user.
    let readerName: String
    let atr: [UInt8]
    let type: CardType
    let uid: [UInt8]
    /// Set when `FF CA` failed — a card is physically there but will not identify itself.
    let uidFailure: String?
    /// Reader firmware string, when the reader answers `FF 00 48`. Best-effort (D-004/D-005).
    /// Shown in the reader inspector, never in the window title — see the non-goals list.
    let firmware: String?

    /// The physical device the slot belongs to. This is the only reader name the UI shows.
    var deviceName: String { ReaderNaming.deviceName(forSlot: readerName) }

    /// A card this app can actually work with: a Classic 1K with the 4-byte UID the key
    /// derivation consumes.
    var isUsable: Bool { type.isSupported && uid.count == 4 }

    var uidHex: String { uid.hexString }
    /// `3A 63 33 03` — the exact spacing the Windows app renders (`MainForm.cs:248`).
    var uidSpaced: String { uid.hexStringSpaced }
}

// MARK: - Monitor

/// Polls PC/SC for reader presence and card insertion/removal, and hands out card sessions.
///
/// ## Why polling
///
/// `SCARD_SHARE_DIRECT` is unavailable on macOS (probe returned `SCARD_E_UNSUPPORTED_FEATURE`
/// on both ACR1552 slots — DECISIONS D-005), so there is no way to hold a handle on an empty
/// reader and wait for a card on it. Presence is therefore established the only way that works:
/// attempt a **shared** connect and see whether it succeeds. Poll interval is 333 ms (~3/sec),
/// which is the same order as `K2Diag`'s 300 ms wait loop and is imperceptible in the UI while
/// costing a fraction of a millisecond of USB traffic.
///
/// ## Why unplug is handled explicitly
///
/// The Windows `Monitor` exposes a `StatusChanged` event that `MainForm` never subscribes to
/// (`Monitor.cs:16-32`, `SPEC/03-ui.md` §6), so pulling the USB reader out changes nothing on
/// screen and the only recovery affordance — `lblConnect` — is hidden while "connected". That is
/// a real defect and it is not reproduced. Here:
///
/// * The reader list is re-read on every tick, so an unplug becomes `.noReader` within ~333 ms.
/// * `PCSCContext.readerNames()` returns an empty list rather than throwing when the context has
///   gone stale, which is indistinguishable from "nothing plugged in". So while the list is
///   empty the context is torn down and re-established every ~2 s. That is what makes replug —
///   and a `pcscd` restart, which happens when the last reader is removed — recover on its own
///   with no user action.
/// * A card that disappears with its reader is cleared, not left on screen.
///
/// ## Threading
///
/// All PC/SC work runs on one serial queue owned by ``PCSCEngine``; the published state lives on
/// the main actor. Polls and card operations share that queue, so a read or write can never
/// interleave with a presence probe on the same card.
@MainActor
final class ReaderMonitor: ObservableObject {

    /// The current hardware state. Drives every empty state in `TagView`.
    @Published private(set) var state: ReaderState = .starting
    /// True while a card operation (read/write/dump) holds the reader.
    @Published private(set) var isBusy = false
    /// When the state last changed. Used to show "as of" in the reader inspector.
    @Published private(set) var lastChange: Date = .now
    /// Rises each time a card is newly seen. Views observe it to auto-run "read on insert".
    @Published private(set) var insertionCount: Int = 0

    /// Poll interval. ~3 polls per second.
    static let pollInterval: Duration = .milliseconds(333)

    private let engine = PCSCEngine()
    private var loop: Task<Void, Never>?

    init() {}

    deinit { loop?.cancel() }

    // MARK: Lifecycle

    func start() {
        guard loop == nil else { return }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.tick()
                try? await Task.sleep(for: ReaderMonitor.pollInterval)
            }
        }
    }

    /// Stops polling and releases the PC/SC context. Called from `applicationWillTerminate` and
    /// on scene teardown — the Windows app hard-exits with `Environment.Exit(0)` and never
    /// releases its context (`MainForm.cs:928-931`); that is one of the listed non-goals.
    func stop() {
        loop?.cancel()
        loop = nil
        Task { await engine.shutdown() }
    }

    /// Forces an immediate poll, and rebuilds the PC/SC context first.
    ///
    /// This is what the "Try Again" button in the no-reader empty state calls. Rebuilding the
    /// context is the part that matters: it recovers from a stopped `pcscd` that a plain re-poll
    /// would keep reporting as "no readers".
    func retry() async {
        await engine.invalidateContext()
        await tick()
    }

    // MARK: Polling

    private func tick() async {
        guard !isBusy else { return }
        let snapshot = await engine.poll()
        apply(snapshot)
    }

    private func apply(_ snapshot: ReaderState) {
        guard snapshot != state else { return }
        let hadCard = state.card
        state = snapshot
        lastChange = .now
        if let now = snapshot.card, now.uid != hadCard?.uid {
            insertionCount &+= 1
        }
    }

    // MARK: Card operations

    /// Runs `body` against a freshly connected session for whichever reader currently holds a
    /// card, pausing presence polling for the duration.
    ///
    /// Throws ``PCSCError/noReader`` or ``PCSCError/noCard`` rather than silently doing nothing,
    /// so callers can present a real message. The session is disconnected on the way out whether
    /// `body` succeeded or threw.
    // `T` is deliberately unconstrained: the domain result types (`TagReadResult`,
    // `TagWriteResult`, `[SectorDump]`) are `public` structs in K2Core and so do not pick up
    // implicit `Sendable` across the module boundary. Confinement is structural here — the value
    // is produced on the engine queue and consumed on the main actor, never shared.
    func withCard<T>(
        _ body: @escaping (CardSession, CardIdentity) throws -> T
    ) async throws -> T {
        isBusy = true
        defer { isBusy = false }
        let result = try await engine.performOnCard(body)
        // The probe inside `performOnCard` is authoritative and cheaper than waiting a tick.
        apply(.cardPresent(result.identity))
        return result.value
    }
}

// MARK: - Engine

/// Owns the `SCARDCONTEXT` and serialises every PC/SC call onto one queue.
///
/// `PCSCContext` documents itself as not thread-safe; this is the confinement it asks for.
/// An actor would put blocking `SCardConnect` calls on the cooperative pool, so a dedicated
/// serial `DispatchQueue` is used instead and the async surface is continuation-based.
private final class PCSCEngine: @unchecked Sendable {

    private let queue = DispatchQueue(label: "com.obsidiang.k2rfid.pcsc", qos: .userInitiated)

    // Everything below is touched only on `queue`.
    private var context: PCSCContext?
    private var contextFailure: String?
    private var knownCard: CardIdentity?
    /// Consecutive polls that saw zero readers. Drives context rebuilding.
    private var emptyPolls = 0
    /// Rebuild the context every N empty polls (~2 s at 333 ms).
    private let rebuildAfterEmptyPolls = 6

    struct CardOperation<T> {
        let value: T
        let identity: CardIdentity
    }

    // MARK: Async surface

    func poll() async -> ReaderState {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: self.pollSync()) }
        }
    }

    func invalidateContext() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            queue.async {
                self.context = nil
                self.contextFailure = nil
                self.knownCard = nil
                self.emptyPolls = 0
                continuation.resume()
            }
        }
    }

    func shutdown() async { await invalidateContext() }

    func performOnCard<T>(
        _ body: @escaping (CardSession, CardIdentity) throws -> T
    ) async throws -> CardOperation<T> {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                continuation.resume(with: Result { try self.performOnCardSync(body) })
            }
        }
    }

    // MARK: Queue-confined implementation

    private func ensureContext() -> PCSCContext? {
        if let context { return context }
        do {
            let fresh = try PCSCContext()
            context = fresh
            contextFailure = nil
            return fresh
        } catch {
            context = nil
            contextFailure = error.localizedDescription
            return nil
        }
    }

    private func pollSync() -> ReaderState {
        guard let context = ensureContext() else {
            return .subsystemUnavailable(contextFailure ?? "PC/SC is unavailable.")
        }

        let names = (try? context.readerNames()) ?? []

        guard !names.isEmpty else {
            knownCard = nil
            emptyPolls += 1
            // `readerNames()` reports a dead context as an empty list, so an empty list is
            // ambiguous: nothing plugged in, or a context that outlived `pcscd`. Rebuilding
            // periodically resolves both without a user-visible difference.
            if emptyPolls % rebuildAfterEmptyPolls == 0 {
                self.context = nil
            }
            return .noReader
        }
        emptyPolls = 0

        // Presence comes from SCardGetStatusChange, which reads the reader's state without
        // opening a card session. The previous implementation proved presence by connecting and
        // disconnecting on every poll; at 3 Hz that churns the contactless field enough that the
        // reader intermittently drops a tag that is sitting perfectly still, so the UI flickered
        // between "tag present" and "no tag". We now only open a session when there is something
        // new to identify.
        let occupied = names.filter { context.isCardPresent(reader: $0) }

        guard !occupied.isEmpty else {
            knownCard = nil
            return .idle(devices: ReaderNaming.devices(from: names), note: nil)
        }

        // Fast path: the same tag is still on the same reader, so skip the ATR/UID APDUs
        // and, importantly, do not touch the card at all.
        if let known = knownCard, occupied.contains(known.readerName) {
            return .cardPresent(known)
        }
        knownCard = nil

        var note: String?
        for name in occupied {
            do {
                let session = try context.connect(reader: name)
                let identity = probe(session, readerName: name)
                session.disconnect()
                knownCard = identity
                return .cardPresent(identity)
            } catch let error as PCSCError {
                // A card is present but we could not open it — a sharing violation, or it was
                // lifted between the state check and the connect. Worth surfacing; not fatal.
                if error != .noCard { note = error.localizedDescription }
            } catch {
                note = error.localizedDescription
            }
        }
        // Grouped: one entry per physical device, not per PC/SC slot.
        return .idle(devices: ReaderNaming.devices(from: names), note: note)
    }

    private func performOnCardSync<T>(
        _ body: (CardSession, CardIdentity) throws -> T
    ) throws -> CardOperation<T> {
        guard let context = ensureContext() else {
            throw PCSCError.unsupported(contextFailure ?? "PC/SC is unavailable")
        }
        let names = (try? context.readerNames()) ?? []
        guard !names.isEmpty else {
            knownCard = nil
            throw PCSCError.noReader
        }

        // Prefer the reader that last held a card, so a two-slot reader does not swap mid-flow.
        // Built by partition rather than `sorted`, whose predicate must be a strict weak ordering.
        var ordered = names
        if let preferred = knownCard?.readerName, let index = ordered.firstIndex(of: preferred) {
            ordered.remove(at: index)
            ordered.insert(preferred, at: 0)
        }

        var lastError: Error = PCSCError.noCard
        for name in ordered {
            let session: CardSession
            do { session = try context.connect(reader: name) }
            catch { lastError = error; continue }
            defer { session.disconnect() }

            let identity = probe(session, readerName: name)
            knownCard = identity
            return CardOperation(value: try body(session, identity), identity: identity)
        }
        knownCard = nil
        throw lastError
    }

    /// Identifies a card that is known to be connected. Never throws: a card that will not answer
    /// `FF CA` is a state the UI has to render, not an exception.
    private func probe(_ session: CardSession, readerName: String) -> CardIdentity {
        let atr = (try? session.atr()) ?? []
        let card = MifareClassicCard(transport: session)
        var uid: [UInt8] = []
        var uidFailure: String?
        do { uid = try card.readUID() } catch { uidFailure = error.localizedDescription }
        return CardIdentity(readerName: readerName,
                            atr: atr,
                            type: CardType.from(atr: atr),
                            uid: uid,
                            uidFailure: uidFailure,
                            firmware: card.readerFirmware())
    }
}
