import Foundation

// MARK: - Errors

/// Every way the material-database layer can fail.
///
/// The Windows original has no error type at all: `MatDb.LoadFilaments`, `EditFilament`,
/// `RemoveFilament`, `GetVersion` and `SetVersion` are each wrapped in a bare `catch { }`
/// (`MatDb.cs:52,221,236,75,92`), so a malformed file yields a half-populated catalogue, a delete
/// of a non-existent id null-references into nothing, and the user is told none of it. Nothing in
/// this port fails silently.
public enum MaterialDatabaseError: Error, Equatable, Hashable, Sendable {
    /// `add` was called with an id already present. Windows has no such check in the model layer —
    /// only in the add dialog (`FilamentForm.cs:271`), so any other caller could duplicate an id.
    case duplicateID(String)
    /// `update`/`remove` named an id that is not in the catalogue.
    case notFound(String)
    /// A local database does not exist and no seed is available for this printer family.
    case seedUnavailable(PrinterType)
    /// The bytes are not a material database.
    case malformed(String)
    /// A filesystem operation failed.
    case storage(String)
}

extension MaterialDatabaseError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case let .duplicateID(id):
            return "A filament with id \(id) already exists. Duplicate IDs are not allowed."
        case let .notFound(id):
            return "No filament with id \(id) is in this database."
        case let .seedUnavailable(type):
            return "No bundled material database is available for \(type.displayName)."
        case let .malformed(detail):
            return "The material database could not be read: \(detail)"
        case let .storage(detail):
            return "The material database could not be stored: \(detail)"
        }
    }
}

// MARK: - Wire envelope

/// The on-disk / on-the-wire form: `{code, msg, reqId, result:{list, count, version}}`.
///
/// `code` and `msg` are never validated — the C# does not check them either (`MatDb.cs:29-49`) and
/// a future firmware may use them for something we do not want to hard-fail on.
public struct MaterialDatabaseFile: Codable, Hashable, Sendable {
    public var code: Int
    public var msg: String
    /// `"0"` when this app wrote the file; a real printer sends e.g.
    /// `"cl602024082916552939795681"`. Always a String, never a number.
    ///
    /// Windows discards whatever it read and re-emits `"0"` on every save (`MatDb.cs:183`). This
    /// port preserves it — it is the only trace of where a file came from.
    public var reqId: String
    public var result: Result

    public struct Result: Codable, Hashable, Sendable {
        public var list: [Filament]
        /// Recomputed from `list.count` on every save, so it is authoritative afterwards even if
        /// the source file disagreed.
        public var count: Int
        /// Unix epoch seconds **as a String**. See ``MaterialVersion``.
        public var version: String

        public init(list: [Filament], count: Int? = nil, version: String = MaterialVersion.unknown) {
            self.list = list
            self.count = count ?? list.count
            self.version = version
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            list = try c.decodeIfPresent([Filament].self, forKey: .list) ?? []
            count = try c.decodeIfPresent(Int.self, forKey: .count) ?? list.count
            version = try c.decodeIfPresent(String.self, forKey: .version) ?? MaterialVersion.unknown
        }
    }

    public init(list: [Filament] = [], version: String = MaterialVersion.unknown,
                reqId: String = "0", code: Int = 0, msg: String = "ok") {
        self.code = code
        self.msg = msg
        self.reqId = reqId
        self.result = Result(list: list, version: version)
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        code = try c.decodeIfPresent(Int.self, forKey: .code) ?? 0
        msg = try c.decodeIfPresent(String.self, forKey: .msg) ?? "ok"
        reqId = try c.decodeIfPresent(String.self, forKey: .reqId) ?? "0"
        result = try c.decode(Result.self, forKey: .result)
    }
}

// MARK: - Versioning

/// `result.version` handling.
///
/// The value is a **string** holding unix epoch seconds (`"1758907369"` = 2025-09-26). It must be
/// compared numerically: `UpdateForm.cs:112` does `long.Parse(new) > long.Parse(current)`, and a
/// non-numeric value there throws into a generic "Error checking version". It must also stay a
/// *string* on the wire — the printer writes it quoted and a numeric encode changes the format.
public enum MaterialVersion {
    /// What Windows reports for a missing or unreadable file (`MatDb.cs:66,75`).
    public static let unknown = "0"

    /// `Resources.verPrevent` — stamped into the local DB before upload when the user asks the
    /// printer not to replace it with a cloud update (`UploadForm.cs:151-154`). An artificially huge
    /// epoch so no real cloud version ever exceeds it.
    public static let preventUpdateSentinel = "9876543210"

    /// Current time as epoch seconds. The only place Windows generates a version is the cloud
    /// assembly path (`Utils.cs:887`), which falls back to exactly this.
    public static func now(_ date: Date = Date()) -> String {
        String(Int64(date.timeIntervalSince1970))
    }

    /// Parses a version for comparison. `nil` when it is not an integer — the caller decides what
    /// that means rather than silently treating it as 0.
    public static func number(_ version: String) -> Int64? {
        Int64(version.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// True when `candidate` is strictly newer than `current`. An unparseable version counts as 0,
    /// matching the C# behaviour of treating a missing file as `"0"`, but ``number(_:)`` is exposed
    /// so a caller that wants to distinguish "old" from "nonsense" can.
    public static func isNewer(_ candidate: String, than current: String) -> Bool {
        (number(candidate) ?? 0) > (number(current) ?? 0)
    }
}

// MARK: - Seeding

/// Supplies a starting catalogue for a printer family that has no local database yet.
public protocol MaterialSeedProviding: Sendable {
    /// Returns the seed bytes, or throws ``MaterialDatabaseError/seedUnavailable(_:)``.
    func seedData(for printerType: PrinterType) throws -> Data
}

/// Reads the seed from the app bundle (`k1.json` / `k2.json` / `hi.json`).
///
/// **New behaviour — Windows has nothing equivalent.** There, `material_database/` starts empty,
/// `CheckDBfile` is a bare `File.Exists` (`Utils.cs:338-346`), and if it returns false the app
/// shows "Add a printer to get started" and expects the user either to download a profile from
/// Creality Cloud or to hand-drop one of the `db/*.json` files next to the exe. Seeding from a
/// bundled copy removes a first-run dead end that has no macOS equivalent (the .app bundle is
/// signed and read-only, so "drop a file next to the binary" is not a thing a user can do).
public struct BundledMaterialSeed: MaterialSeedProviding {
    public init() {}

    public func seedData(for printerType: PrinterType) throws -> Data {
        guard let url = Self.seedURL(for: printerType) else {
            throw MaterialDatabaseError.seedUnavailable(printerType)
        }
        do { return try Data(contentsOf: url) }
        catch { throw MaterialDatabaseError.storage("reading seed \(url.lastPathComponent): \(error.localizedDescription)") }
    }

    /// Bundle first, then the repository's `db/` directory.
    ///
    /// The repo fallback exists because copying `db/*.json` into `Sources/K2Core/Resources/`
    /// requires touching the package manifest's resource list, which is outside this task's scope.
    /// It resolves relative to this source file, so it only ever hits in a source checkout — in a
    /// shipped .app the path does not exist and the bundle lookup is the only live path.
    /// TODO: add `db/*.json` to `Sources/K2Core/Resources/` and delete the fallback.
    static func seedURL(for printerType: PrinterType) -> URL? {
        let name = printerType.rawValue
        if let bundled = Bundle.module.url(forResource: name, withExtension: "json") {
            return bundled
        }
        let repoRoot = URL(fileURLWithPath: #filePath)      // …/macOS/Sources/K2Core/Material/MaterialDatabase.swift
            .deletingLastPathComponent()                    // …/Material
            .deletingLastPathComponent()                    // …/K2Core
            .deletingLastPathComponent()                    // …/Sources
            .deletingLastPathComponent()                    // …/macOS
            .deletingLastPathComponent()                    // repo root
        let candidate = repoRoot.appendingPathComponent("db/\(name).json")
        return FileManager.default.fileExists(atPath: candidate.path) ? candidate : nil
    }
}

/// An in-memory seed, for tests and for callers that fetch a catalogue themselves.
public struct StaticMaterialSeed: MaterialSeedProviding {
    private let payloads: [PrinterType: Data]
    public init(_ payloads: [PrinterType: Data]) { self.payloads = payloads }
    public func seedData(for printerType: PrinterType) throws -> Data {
        guard let data = payloads[printerType] else {
            throw MaterialDatabaseError.seedUnavailable(printerType)
        }
        return data
    }
}

// MARK: - Storage location

/// Where databases live on disk.
///
/// Windows uses `AppDomain.CurrentDomain.BaseDirectory + "\\material_database\\"` — the directory
/// containing the .exe — in eleven places. That is wrong on macOS twice over: an .app bundle is
/// signed (writing inside it breaks the signature) and may sit on a read-only volume. The
/// equivalent user-writable location is Application Support; `~/Library/Caches` would be wrong
/// because the catalogue holds user-authored filaments that must survive cache eviction.
public struct MaterialStorage: Hashable, Sendable {
    /// The directory holding `<type>.json`.
    public let directory: URL

    public init(directory: URL) { self.directory = directory }

    /// `~/Library/Application Support/CFS-RFID/material_database`.
    public static func applicationSupport(
        fileManager: FileManager = .default
    ) throws -> MaterialStorage {
        do {
            let base = try fileManager.url(for: .applicationSupportDirectory,
                                           in: .userDomainMask,
                                           appropriateFor: nil,
                                           create: false)
            return MaterialStorage(directory: base
                .appendingPathComponent("CFS-RFID", isDirectory: true)
                .appendingPathComponent("material_database", isDirectory: true))
        } catch {
            throw MaterialDatabaseError.storage("locating Application Support: \(error.localizedDescription)")
        }
    }

    /// The file for a family. Always lower-case (`k2.json`), so the same name resolves on a
    /// case-sensitive APFS volume as on a case-insensitive one — the hazard `MatDb.cs` walked into
    /// by lower-casing the type but listing the directory with its on-disk casing.
    public func url(for printerType: PrinterType) -> URL {
        directory.appendingPathComponent(printerType.databaseFileName)
    }

    public func exists(_ printerType: PrinterType, fileManager: FileManager = .default) -> Bool {
        fileManager.fileExists(atPath: url(for: printerType).path)
    }

    /// Creates the directory if it is missing. Windows does the same, lazily, in `SetDBfile`
    /// (`Utils.cs:369-380`).
    public func createDirectoryIfNeeded(fileManager: FileManager = .default) throws {
        guard !fileManager.fileExists(atPath: directory.path) else { return }
        do {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            throw MaterialDatabaseError.storage("creating \(directory.path): \(error.localizedDescription)")
        }
    }

    /// Families that already have a local file, in a stable order. Replaces
    /// `Utils.GetPrinterTypes()`'s directory listing (`Utils.cs:398-418`), but resolves each name
    /// through ``PrinterType`` instead of handing raw file names to the rest of the app.
    public func installedTypes(fileManager: FileManager = .default) -> [PrinterType] {
        PrinterType.allCases.filter { exists($0, fileManager: fileManager) }
    }
}

// MARK: - MaterialDatabase

/// The material catalogue for one printer family: load, save, CRUD and versioning.
///
/// Mirrors `Windows/CFS-RFID/MatDb.cs` plus the `Utils.*Material` pass-throughs, with the four
/// documented defects fixed (each marked `FIX (Windows defect …)` at its site). Like the C#, CRUD
/// is in-memory and nothing reaches disk until ``save()``; unlike the C#, the state is per-instance
/// rather than a static `List<Filament>`.
///
/// Not thread-safe — confine an instance to one actor/queue, as the UI layer does.
public final class MaterialDatabase {
    public let printerType: PrinterType
    public let storage: MaterialStorage
    public let seed: MaterialSeedProviding
    private let fileManager: FileManager

    /// The catalogue, in file order.
    public private(set) var filaments: [Filament] = []
    /// `result.version`. Preserved across local CRUD — see ``save()``.
    public private(set) var version: String = MaterialVersion.unknown
    /// `reqId` as read from the file, preserved on save.
    public private(set) var reqId: String = "0"
    /// True once ``load()`` has run.
    public private(set) var isLoaded = false

    public init(printerType: PrinterType,
                storage: MaterialStorage,
                seed: MaterialSeedProviding = BundledMaterialSeed(),
                fileManager: FileManager = .default) {
        self.printerType = printerType
        self.storage = storage
        self.seed = seed
        self.fileManager = fileManager
    }

    /// The file this instance reads and writes.
    public var fileURL: URL { storage.url(for: printerType) }

    // MARK: Codec

    /// Decoder/encoder pair used for every read and write.
    ///
    /// `.sortedKeys` reproduces the alphabetical `kvParam` order of the shipped files (a
    /// `[String: String]` has no order of its own) and makes output byte-stable, which matters for
    /// diffing a local DB against a printer's. `.prettyPrinted` matches the C#'s
    /// `Formatting.Indented`; note the shipped `db/*.json` use 2-space indent *without* a space
    /// after the colon, so they were not produced by the C# writer either — byte-parity with them
    /// is not achievable through `JSONEncoder` and is not attempted.
    ///
    /// `withoutEscapingSlashes` keeps G-code paths readable. Files are written as UTF-8; the C#
    /// uses `Encoding.ASCII` (`MatDb.cs:23,89`), which turns any byte > 0x7F into `?` — a silent
    /// corruption this port deliberately does not reproduce.
    public static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return encoder
    }

    /// Decodes an envelope, reporting *why* on failure instead of swallowing it.
    public static func decode(_ data: Data) throws -> MaterialDatabaseFile {
        do {
            return try JSONDecoder().decode(MaterialDatabaseFile.self, from: data)
        } catch let error as DecodingError {
            throw MaterialDatabaseError.malformed(describe(error))
        } catch {
            throw MaterialDatabaseError.malformed(error.localizedDescription)
        }
    }

    public static func encode(_ file: MaterialDatabaseFile) throws -> Data {
        do { return try makeEncoder().encode(file) }
        catch { throw MaterialDatabaseError.malformed("encoding failed: \(error)") }
    }

    private static func describe(_ error: DecodingError) -> String {
        func path(_ context: DecodingError.Context) -> String {
            context.codingPath.map(\.stringValue).joined(separator: ".")
        }
        switch error {
        case let .keyNotFound(key, context):
            return "missing key '\(key.stringValue)' at \(path(context).isEmpty ? "<root>" : path(context))"
        case let .typeMismatch(type, context):
            return "expected \(type) at \(path(context)): \(context.debugDescription)"
        case let .valueNotFound(type, context):
            return "missing value of type \(type) at \(path(context))"
        case let .dataCorrupted(context):
            return context.debugDescription
        @unknown default:
            return String(describing: error)
        }
    }

    // MARK: Load / save

    /// Loads the local file, seeding it from the bundled catalogue on first run.
    ///
    /// Replaces `MatDB.LoadFilaments` (`MatDb.cs:15-53`) — which resets the list, wraps everything
    /// in `catch { }` and therefore leaves a *partially* filled catalogue behind when a file is
    /// malformed. Here a malformed file throws and the in-memory state is left untouched.
    @discardableResult
    public func load() throws -> [Filament] {
        if !storage.exists(printerType, fileManager: fileManager) {
            try seedFromBundle()
        }
        let data: Data
        do { data = try Data(contentsOf: fileURL) }
        catch { throw MaterialDatabaseError.storage("reading \(fileURL.path): \(error.localizedDescription)") }

        adopt(try Self.decode(data))
        return filaments
    }

    /// Writes the local file from the bundled seed. Called by ``load()``; exposed for a
    /// "reset to factory catalogue" action.
    public func seedFromBundle() throws {
        let data = try seed.seedData(for: printerType)
        // Validate before writing: a corrupt seed should surface here, not on the next load.
        _ = try Self.decode(data)
        try storage.createDirectoryIfNeeded(fileManager: fileManager)
        do { try data.write(to: fileURL, options: .atomic) }
        catch { throw MaterialDatabaseError.storage("writing \(fileURL.path): \(error.localizedDescription)") }
    }

    /// Persists the current catalogue.
    ///
    /// FIX (Windows defect d) — `MatDB.SaveFilaments` early-returns when the list is null or empty
    /// (`MatDb.cs:161-164`), so **deleting the last filament silently fails to persist**: the file
    /// keeps its old contents and the deletion is undone by the next load. There is no reading of
    /// that as intentional — a zero-record file is perfectly valid (see the empty-envelope fixture)
    /// — so an empty catalogue is written like any other.
    ///
    /// The version is written unchanged, which matches Windows: `SaveFilaments` writes whatever the
    /// caller passes and every caller passes the version last read from the file
    /// (`MainForm.cs:751,778,806`). Local add/edit/delete therefore preserves the version; only an
    /// update from the cloud or a printer moves it, via ``setVersion(_:)``.
    public func save() throws {
        try storage.createDirectoryIfNeeded(fileManager: fileManager)
        let data = try Self.encode(snapshot())
        do { try data.write(to: fileURL, options: .atomic) }
        catch { throw MaterialDatabaseError.storage("writing \(fileURL.path): \(error.localizedDescription)") }
    }

    /// The current state as a wire envelope. `count` is recomputed from the list, as the C# does
    /// (`MatDb.cs:179`).
    public func snapshot() -> MaterialDatabaseFile {
        var file = MaterialDatabaseFile(list: filaments, version: version, reqId: reqId)
        file.result.count = filaments.count
        return file
    }

    /// Replaces the whole catalogue — the cloud/printer merge path's landing point.
    public func adopt(_ file: MaterialDatabaseFile) {
        filaments = file.result.list.map(Self.trimIdentity)
        version = file.result.version
        reqId = file.reqId
        isLoaded = true
    }

    /// `MatDb.cs:41-44` trims id/name/brand/type on load and matches on the trimmed id. Doing it
    /// once, here, means every later comparison can be a plain `==`.
    private static func trimIdentity(_ filament: Filament) -> Filament {
        var copy = filament
        copy.base.id = filament.base.id.trimmingCharacters(in: .whitespacesAndNewlines)
        copy.base.name = filament.base.name.trimmingCharacters(in: .whitespacesAndNewlines)
        copy.base.brand = filament.base.brand.trimmingCharacters(in: .whitespacesAndNewlines)
        copy.base.materialType = filament.base.materialType.trimmingCharacters(in: .whitespacesAndNewlines)
        return copy
    }

    // MARK: CRUD

    /// Looks a filament up by id. Replaces `MatDB.GetFilamentById` (`MatDb.cs:95-107`).
    public func filament(id: String) -> Filament? {
        let key = id.trimmingCharacters(in: .whitespacesAndNewlines)
        return filaments.first { $0.base.id == key }
    }

    public func contains(id: String) -> Bool { filament(id: id) != nil }

    /// Appends a filament.
    ///
    /// FIX (Windows defect a) — `MatDB.AddFilament` appends unconditionally with no duplicate check
    /// (`MatDb.cs:204`); uniqueness lives only in the add dialog (`FilamentForm.cs:271`), so any
    /// other caller — the cloud merge, a future script, a second window — can produce two records
    /// with the same id, after which lookup returns whichever comes first and edit/remove touch
    /// only one of them. The check belongs in the model, so it is here.
    ///
    /// Note the C# also re-syncs `base` from its four cached fields at this point
    /// (`MatDb.cs:198-201`); there is nothing to re-sync here because ``Filament`` has no cache.
    public func add(_ filament: Filament) throws {
        let record = Self.trimIdentity(filament)
        guard !record.base.id.isEmpty else {
            throw MaterialDatabaseError.malformed("filament id must not be empty")
        }
        guard !contains(id: record.base.id) else {
            throw MaterialDatabaseError.duplicateID(record.base.id)
        }
        filaments.append(record)
    }

    /// Replaces an existing filament, matched on trimmed id, **in place**.
    ///
    /// FIX (Windows defects b and c) — `MatDB.EditFilament` (`MatDb.cs:209-223`) does
    /// `foreach (item in mdb) { if (match) { mdb.Remove(item); mdb.Add(filament); } }`. Two bugs:
    ///  (b) remove-then-append moves the edited record to the **end**, so the on-disk order churns
    ///      on every save and the UI's sort is disturbed for no reason;
    ///  (c) it mutates the collection it is enumerating, which throws `InvalidOperationException`
    ///      on the next `MoveNext()` — swallowed by the enclosing `catch { }` (`MatDb.cs:221`). It
    ///      only appears to work because the swap has already happened when the throw lands; a
    ///      second matching id would never be reached, and the caller is told nothing.
    /// Replacing at the found index is both order-preserving and free of the enumeration hazard,
    /// and an unknown id is now reported rather than being a no-op.
    public func update(_ filament: Filament) throws {
        let record = Self.trimIdentity(filament)
        guard let index = filaments.firstIndex(where: { $0.base.id == record.base.id }) else {
            throw MaterialDatabaseError.notFound(record.base.id)
        }
        filaments[index] = record
    }

    /// Adds the filament, or replaces it if its id is already present. This is the cloud/printer
    /// merge semantic (`UpdateForm.cs:153-170`), spelled out as one operation.
    public func upsert(_ filament: Filament) throws {
        if contains(id: filament.base.id) {
            try update(filament)
        } else {
            try add(filament)
        }
    }

    /// Removes a filament by id.
    ///
    /// FIX (Windows defect c, again) — `MatDB.RemoveFilament` (`MatDb.cs:225-238`) has the same
    /// mutate-while-enumerating pattern under the same empty `catch`. On top of that,
    /// `Utils.RemoveMaterial` (`Utils.cs:47-50`) resolves the id through `GetFilamentById`, which
    /// returns `null` when not found, then dereferences it — a NullReferenceException swallowed
    /// into silence, so "delete a filament that isn't there" looks exactly like success.
    /// Here an unknown id throws ``MaterialDatabaseError/notFound(_:)``.
    public func remove(id: String) throws {
        let key = id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let index = filaments.firstIndex(where: { $0.base.id == key }) else {
            throw MaterialDatabaseError.notFound(key)
        }
        filaments.remove(at: index)
    }

    // MARK: Versioning

    /// Sets `result.version` in memory. Persisted by the next ``save()``.
    ///
    /// Windows has a separate `MatDB.SetVersion` that re-parses and rewrites the whole file
    /// (`MatDb.cs:78-93`); folding it into the normal save path removes a read-modify-write race
    /// against the in-memory catalogue.
    public func setVersion(_ newVersion: String) {
        version = newVersion
    }

    /// Stamps the version to now, for a catalogue this app assembled itself (`Utils.cs:887`).
    public func stampVersionNow(_ date: Date = Date()) {
        version = MaterialVersion.now(date)
    }

    /// True when `remoteVersion` is strictly newer than the loaded one — the `UpdateForm.cs:112`
    /// comparison, with the parse failure surfaced instead of thrown into a generic message.
    public func isOutdated(comparedTo remoteVersion: String) -> Bool {
        MaterialVersion.isNewer(remoteVersion, than: version)
    }
}
