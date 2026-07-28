import Foundation

// MARK: - Errors

/// Failures specific to the Creality spool-tag layer, as opposed to the PC/SC transport.
public enum TagError: Error, Equatable, CustomStringConvertible {
    /// The card on the reader is not a MIFARE Classic 1K, so it cannot carry this layout.
    case unsupportedCard(CardType)
    /// The UID is not 4 bytes. The key derivation consumes exactly 4 UID bytes, and both the
    /// Windows and Android apps reject anything longer (`Reader.cs:17-26`,
    /// `MainActivity.java:426`), so a 7-byte-UID tag would silently get the wrong sector key.
    case unsupportedUID(length: Int)
    /// The sector trailer read back with all-zero access bytes, which almost certainly means the
    /// read failed rather than that the card really holds `00 00 00 00`. Writing it back would
    /// author access bits from scratch and could permanently lock the sector.
    case unsafeTrailer(block: Int)
    /// The tag was written, but reading it back did not return what was written. The write did
    /// not take, whatever the reader reported.
    case verificationFailed(block: Int, detail: String)
    /// The printer-type string does not fit sector 2, or is not ASCII.
    case invalidPrinterType(String)

    public var description: String {
        switch self {
        case let .unsupportedCard(type):
            return "\(type) is not supported — Creality spool tags are MIFARE Classic 1K"
        case let .unsupportedUID(length):
            return "expected a 4-byte UID, got \(length) bytes; this tag family uses 4-byte UIDs only"
        case let .unsafeTrailer(block):
            return "refusing to write block \(block): its access bytes read back as zeros, which would risk locking the sector permanently"
        case let .verificationFailed(block, detail):
            return "write verification failed at block \(block): \(detail). The tag may be partly written — re-read it before relying on it"
        case let .invalidPrinterType(value):
            return "printer type \"\(value)\" must be at most \(TagService.sector2Length) ASCII characters"
        }
    }
}

extension TagError: LocalizedError {
    public var errorDescription: String? { description }
}

// MARK: - Results

/// Everything one read of a spool tag produced.
public struct TagReadResult: Equatable {
    /// The 4-byte UID, in transmission order — the same order `CreateKey` consumes.
    public let uid: [UInt8]
    /// `AES-ECB(q3bu^t1nqfZ(pf$1, UID×4)[0..<6]`, the sector-1 key this tag should carry.
    public let derivedKey: MifareKey
    /// True when sector 1 opened with `derivedKey` rather than the factory key — i.e. this tag has
    /// already been programmed by an app in this family.
    public let isProgrammed: Bool
    /// Which key and key type actually opened sector 1. Worth surfacing: on the hardware here,
    /// key B succeeds where key A does not, and that is still unexplained.
    public let sector1Key: MifareKey
    public let sector1KeyType: MifareKeyType
    /// The 48 decrypted bytes of blocks 4, 5 and 6.
    public let decryptedSector1: [UInt8]
    /// The parsed record, or nil if the decrypted bytes are not a valid record (a blank tag, a
    /// foreign tag, or a wrong key that still authenticated).
    public let record: SpoolRecord?
    /// Why parsing failed, when `record` is nil.
    public let recordError: SpoolRecordError?
    /// The 48 plaintext bytes of blocks 8, 9 and 10, or nil if sector 2 could not be authenticated.
    public let sector2: [UInt8]?
    /// The printer-type string from sector 2, trimmed. Nil when sector 2 was unreadable.
    public let printerType: String?
}

/// Everything one write of a spool tag produced, including the pre-write backup.
public struct TagWriteResult {
    public let uid: [UInt8]
    public let derivedKey: MifareKey
    /// A dump of every sector that could be authenticated, taken **before** the first write APDU.
    /// This is the only route back if a write goes wrong, so it is not optional and not lazy.
    public let backup: [MifareClassicCard.SectorDump]
    /// True when sector 1 already carried the derived key before this write.
    public let wasAlreadyProgrammed: Bool
    /// True when the sector-1 trailer was rewritten (first-time programming only).
    public let wroteTrailer: Bool
    /// False when sector 2 could not be authenticated and blocks 8..10 were skipped.
    public let wroteSector2: Bool
    /// The blocks actually written, block index → 16 bytes. Useful for a verify pass.
    public let writtenBlocks: [Int: [UInt8]]
}

// MARK: - TagService

/// Read/write orchestration for Creality spool tags over a MIFARE Classic 1K.
///
/// The on-tag layout (`SPEC/01-tag-codec.md` §1):
///
/// | Sector | Blocks | Content | Key |
/// |---|---|---|---|
/// | 1 | 4, 5, 6 | 48-byte record, AES-128-ECB | derived from UID |
/// | 1 | 7 | trailer; key A = key B = derived key | derived (default before programming) |
/// | 2 | 8, 9, 10 | 48-byte printer-type string, **plaintext** | factory `FFFFFFFFFFFF` |
/// | 2 | 11 | trailer | never written — sector 2 stays on the factory key |
///
/// ## Deliberate deviations from the Windows app
///
/// 1. **Key type is not hard-coded.** Windows passes `keyType = 0x60` (key A) at all eleven call
///    sites and never tries key B (`SPEC` §0-Q2). On the ACR1552 + tag used here, key A fails
///    `69 82` and key B succeeds — unexplained, and tracked as SPEC OPEN QUESTION 8. So every
///    authentication tries key A first and falls back to key B with the same key value. This
///    changes which authenticate APDU is emitted, never a byte written to the tag.
/// 2. **The read path falls back to the factory key.** Windows authenticates sector 1 with the
///    derived key only and throws otherwise (`Utils.cs:256,271`); Android uses
///    `encrypted ? encKey : KEY_DEFAULT` (`MainActivity.java:545`). Two of the three
///    implementations (Android, and Windows' own *write* path at `MainForm.cs:464-470`) do try
///    both, so this follows the majority: derived key first, then factory.
/// 3. **Status words are checked on every read.** `Reader.ReadBinaryBlocks` never inspects SW and
///    returns 16 zero bytes on failure (`Reader.cs:55-61`), which means a failed trailer read
///    would have the app write `encKey ‖ 00 00 00 00 ‖ encKey` and clobber the access bits. SPEC
///    OPEN QUESTION 4 recommends checking and aborting; that is what happens here, plus an
///    explicit `unsafeTrailer` guard.
/// 4. **A full backup is taken before any write.** No reference implementation does this.
public final class TagService {

    /// Sector holding the encrypted record.
    public static let recordSector = 1
    /// Sector holding the plaintext printer-type string.
    public static let printerSector = 2
    public static let recordBlocks = [4, 5, 6]
    public static let printerBlocks = [8, 9, 10]
    /// Bytes 48..95 of the payload — the plaintext region.
    public static let sector2Length = 48
    /// Sector 2 is space-padded (`PadRight(96, ' ')`, `MainForm.cs:454`), not NUL-padded.
    public static let sector2PadByte: UInt8 = 0x20

    private let card: MifareClassicCard
    private let cardType: CardType
    /// Order in which key types are attempted. Key A first matches the Windows app; the key B
    /// fallback is the deviation described above. Exposed so hardware bring-up can flip it.
    private let keyTypeOrder: [MifareKeyType]

    /// - Parameter cardType: deliberately has no default. Writing a Creality record to a card that
    ///   is not a Classic 1K would be a silent, possibly destructive mistake, so the caller has to
    ///   state what it connected to.
    public init(card: MifareClassicCard,
                cardType: CardType,
                keyTypeOrder: [MifareKeyType] = [.keyA, .keyB]) {
        self.card = card
        self.cardType = cardType
        self.keyTypeOrder = keyTypeOrder
    }

    /// Convenience for a live PC/SC session: reads the ATR to identify the card.
    public convenience init(session: CardSession, keyTypeOrder: [MifareKeyType] = [.keyA, .keyB]) throws {
        let atr = try session.atr()
        self.init(card: MifareClassicCard(transport: session),
                  cardType: CardType.from(atr: atr),
                  keyTypeOrder: keyTypeOrder)
    }

    // MARK: - Read

    /// Reads a tag end to end: derive the key, open sector 1, decrypt, parse, then read sector 2.
    ///
    /// Sector-1 authentication failure throws. A sector 1 that authenticates but does not decrypt
    /// to a valid record does **not** throw — `record` comes back nil with `recordError` set, so a
    /// blank or foreign tag can still be inspected rather than becoming an opaque failure.
    /// Sector 2 being unreadable is likewise non-fatal, matching the Windows app, which skips it
    /// silently (`MainForm.cs:501-511`); here it is at least reported as `sector2 == nil`.
    public func readTag() throws -> TagReadResult {
        try requireSupportedCard()
        let uid = try readUID()
        let derivedKey = try CrealityCrypto.deriveSectorKey(uid: uid)

        // Derived key first, factory key second — see deviation 2.
        let auth = try card.authenticateAny(sector: Self.recordSector,
                                            keys: [derivedKey, .default],
                                            keyTypes: keyTypeOrder)
        let cipherBlocks = try Self.recordBlocks.map { try card.readBlock($0) }
        let decrypted = try CrealityCrypto.decryptPayload(cipherBlocks)

        var record: SpoolRecord?
        var recordError: SpoolRecordError?
        do {
            record = try SpoolRecord(validating: decrypted)
        } catch let error as SpoolRecordError {
            recordError = error
        }

        let sector2 = try? readSector2(derivedKey: derivedKey)

        return TagReadResult(uid: uid,
                             derivedKey: derivedKey,
                             isProgrammed: auth.key == derivedKey,
                             sector1Key: auth.key,
                             sector1KeyType: auth.keyType,
                             decryptedSector1: decrypted,
                             record: record,
                             recordError: recordError,
                             sector2: sector2,
                             printerType: sector2.map(Self.printerType(fromSector2:)))
    }

    private func readSector2(derivedKey: MifareKey) throws -> [UInt8] {
        // Sector 2 is left on the factory key by every implementation, so that is tried first.
        // The derived key is offered as a fallback in case a future firmware keys it.
        _ = try card.authenticateAny(sector: Self.printerSector,
                                     keys: [.default, derivedKey],
                                     keyTypes: keyTypeOrder)
        return try Self.printerBlocks.flatMap { try card.readBlock($0) }
    }

    // MARK: - Write

    /// Encrypts and writes a record, then writes sector 2, taking a full backup first.
    ///
    /// Order of operations, and why:
    /// 1. Refuse anything that is not a Classic 1K with a 4-byte UID.
    /// 2. **Dump every readable sector.** This happens before the first write APDU and its result
    ///    is returned to the caller whatever else happens — it is the only way back.
    /// 3. Authenticate sector 1 with the derived key, falling back to the factory key. Which one
    ///    worked decides whether this is a first-time programming.
    /// 4. Write blocks 4, 5, 6 with the encrypted record.
    /// 5. On a first-time programming only, read block 7, splice the derived key into bytes 0..5
    ///    and 10..15, leave bytes 6..9 (access bits + GPB) exactly as they were read, and write it
    ///    back through `allowTrailer: true`. Access bits are never authored, only preserved.
    /// 6. Authenticate sector 2 with the factory key and write blocks 8, 9, 10 in plaintext.
    ///
    /// Block 0 is never written; `MifareClassicCard.writeBlock` refuses it structurally.
    @discardableResult
    public func writeTag(record: SpoolRecord, printerType: String = "") throws -> TagWriteResult {
        try requireSupportedCard()
        let uid = try readUID()
        let derivedKey = try CrealityCrypto.deriveSectorKey(uid: uid)
        let sector2Payload = try Self.sector2Payload(printerType: printerType)

        // SAFETY: full dump before anything is written. Both known keys are offered so a
        // half-programmed tag still backs up completely.
        let backup = try card.dumpAll(keys: [derivedKey, .default])

        let auth = try card.authenticateAny(sector: Self.recordSector,
                                            keys: [derivedKey, .default],
                                            keyTypes: keyTypeOrder)
        let wasProgrammed = auth.key == derivedKey

        var written: [Int: [UInt8]] = [:]
        let cipherBlocks = try CrealityCrypto.encryptPayload(record.paddedPayload)
        for (block, data) in zip(Self.recordBlocks, cipherBlocks) {
            try card.writeBlock(block, data: data)
            written[block] = data
        }

        var wroteTrailer = false
        if !wasProgrammed {
            let trailerBlock = MifareClassicCard.trailerBlock(ofSector: Self.recordSector)
            let trailer = try updatedTrailer(block: trailerBlock, key: derivedKey)
            try card.writeBlock(trailerBlock, data: trailer, allowTrailer: true)
            written[trailerBlock] = trailer
            wroteTrailer = true
        }

        var wroteSector2 = false
        // Windows skips sector 2 in silence if it cannot authenticate (`MainForm.cs:501-511`).
        // The skip is preserved so a tag with a keyed sector 2 still gets a valid sector 1, but
        // it is reported rather than hidden.
        if (try? card.authenticateAny(sector: Self.printerSector,
                                      keys: [.default, derivedKey],
                                      keyTypes: keyTypeOrder)) != nil {
            for (index, block) in Self.printerBlocks.enumerated() {
                let chunk = Array(sector2Payload[(index * 16)..<((index + 1) * 16)])
                try card.writeBlock(block, data: chunk)
                written[block] = chunk
            }
            wroteSector2 = true
        }

        // VERIFY. A MIFARE write that returns 90 00 has been accepted by the reader, which is not
        // the same as the bytes being on the tag: a card leaving the field mid-transaction, or a
        // sector whose keys changed underneath us, both produce a "successful" write that did not
        // land. Reading the record back and comparing is the only honest confirmation, and
        // reporting a silent failure as success is the worst outcome available here.
        try verifyRecord(expected: cipherBlocks, derivedKey: derivedKey, wroteTrailer: wroteTrailer)

        return TagWriteResult(uid: uid,
                              derivedKey: derivedKey,
                              backup: backup,
                              wasAlreadyProgrammed: wasProgrammed,
                              wroteTrailer: wroteTrailer,
                              wroteSector2: wroteSector2,
                              writtenBlocks: written)
    }

    /// Re-reads blocks 4–6 and confirms they hold exactly what was just written.
    ///
    /// Authentication is re-run first, because a trailer write changes the sector's keys: after
    /// programming, only the derived key opens the sector, and continuing on the pre-write
    /// session would read through stale authentication.
    private func verifyRecord(expected: [[UInt8]], derivedKey: MifareKey, wroteTrailer: Bool) throws {
        // After a trailer write the sector answers only to the derived key. Before one, the key
        // is unchanged, so offer both rather than assuming which applies.
        let keys: [MifareKey] = wroteTrailer ? [derivedKey] : [derivedKey, .default]
        guard (try? card.authenticateAny(sector: Self.recordSector,
                                         keys: keys,
                                         keyTypes: keyTypeOrder)) != nil else {
            throw TagError.verificationFailed(
                block: Self.recordBlocks.first ?? 4,
                detail: wroteTrailer
                    ? "the tag would not re-open with the key just written to it"
                    : "the tag would not re-open after writing")
        }

        for (block, want) in zip(Self.recordBlocks, expected) {
            let got: [UInt8]
            do {
                got = try card.readBlock(block)
            } catch {
                throw TagError.verificationFailed(block: block,
                                                  detail: "could not read it back (\(error.localizedDescription))")
            }
            guard got == want else {
                throw TagError.verificationFailed(
                    block: block,
                    detail: "expected \(want.hexString) but the tag holds \(got.hexString)")
            }
        }
    }

    /// Reads a sector trailer and returns it with both keys replaced and the access bits intact.
    ///
    /// Read-modify-write, never authored from scratch. On a real card key A reads back as zeros
    /// (chip behaviour) and is overwritten anyway; bytes 6..9 are the ones that must survive, and
    /// an all-zero access field is treated as a failed read rather than as data — writing
    /// `00 00 00` access bits is one of the few genuinely unrecoverable mistakes available here.
    private func updatedTrailer(block: Int, key: MifareKey) throws -> [UInt8] {
        var trailer = try card.readBlock(block)
        guard trailer.count == MifareClassicCard.blockSize else {
            throw PCSCError.truncatedResponse(length: trailer.count)
        }
        guard Array(trailer[6...9]) != [0x00, 0x00, 0x00, 0x00] else {
            throw TagError.unsafeTrailer(block: block)
        }
        trailer.replaceSubrange(0..<6, with: key.bytes)     // key A
        trailer.replaceSubrange(10..<16, with: key.bytes)   // key B
        return trailer                                       // bytes 6..9 untouched
    }

    // MARK: - Sector 2 helpers

    /// Builds bytes 48..95 of the payload: the printer-type string, space-padded to 48 bytes.
    ///
    /// Windows writes `printerModel.Text` and pads the whole 96-byte payload with `' '`
    /// (`MainForm.cs:453-454`). Arduino writes the literal `"00000000"` there instead
    /// (`Spool_ID.ino:395`) and is reported to work, so the field looks advisory.
    public static func sector2Payload(printerType: String) throws -> [UInt8] {
        let bytes = Array(printerType.utf8)
        guard bytes.count <= sector2Length, bytes.allSatisfy({ $0 < 0x80 }) else {
            throw TagError.invalidPrinterType(printerType)
        }
        return bytes + [UInt8](repeating: sector2PadByte, count: sector2Length - bytes.count)
    }

    /// Recovers the printer type from sector 2's bytes.
    ///
    /// Trims spaces **and** NULs. `.NET String.Trim()` does not strip `\0` (`SPEC` §11.2 pitfall
    /// 7), so on a formatted tag the Windows app gets 48 NUL characters back; Android works around
    /// it by testing `startsWith("\0")` (`MainActivity.java:915`). Trimming both here means a
    /// formatted tag reports an empty printer type instead of a string of control characters.
    public static func printerType(fromSector2 bytes: [UInt8]) -> String {
        String(decoding: bytes, as: UTF8.self)
            .trimmingCharacters(in: CharacterSet(charactersIn: " \0"))
    }

    // MARK: - Guards

    private func requireSupportedCard() throws {
        guard cardType.isSupported else { throw TagError.unsupportedCard(cardType) }
    }

    private func readUID() throws -> [UInt8] {
        let uid = try card.readUID()
        guard uid.count == 4 else { throw TagError.unsupportedUID(length: uid.count) }
        return uid
    }
}
