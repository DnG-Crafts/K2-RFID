import Foundation

/// High-level MIFARE Classic 1K operations over the ACS pseudo-APDU set.
///
/// These pseudo-APDUs (class `FF`) are implemented by ACS readers including the ACR122U that the
/// Windows app targets and the ACR1552 used here, so the same code drives both. Reader-specific
/// escapes (buzzer, firmware string) are deliberately kept optional and non-fatal — see D-004.
public final class MifareClassicCard {
    public static let blockSize = 16
    public static let blockCount = 64
    public static let sectorCount = 16
    public static let blocksPerSector = 4

    private let transport: APDUTransport
    /// Volatile key slot on the reader that `loadKey` writes into.
    private let keySlot: UInt8 = 0x00

    public init(transport: APDUTransport) {
        self.transport = transport
    }

    // MARK: - Geometry

    /// First block index of a sector.
    public static func firstBlock(ofSector sector: Int) -> Int { sector * blocksPerSector }
    /// Trailer (last) block index of a sector. Holds keys and access bits.
    public static func trailerBlock(ofSector sector: Int) -> Int { sector * blocksPerSector + 3 }
    /// Sector containing a block.
    public static func sector(ofBlock block: Int) -> Int { block / blocksPerSector }
    /// True if the block is a sector trailer — writing one can permanently lock the sector.
    public static func isTrailer(block: Int) -> Bool { block % blocksPerSector == 3 }
    /// Block 0 is the read-only manufacturer block (UID + vendor data).
    public static func isManufacturer(block: Int) -> Bool { block == 0 }

    // MARK: - Identity

    /// Reads the card UID (`FF CA 00 00 00`).
    public func readUID() throws -> [UInt8] {
        try transport.transmit([0xFF, 0xCA, 0x00, 0x00, 0x00]).checked()
    }

    /// Reader firmware string (`FF 00 48 00 00`). Best-effort: many readers answer only on a
    /// direct connection, which macOS does not support (D-005), so failure is not an error.
    public func readerFirmware() -> String? {
        guard let r = try? transport.transmit([0xFF, 0x00, 0x48, 0x00, 0x00]), r.isSuccess,
              !r.data.isEmpty else { return nil }
        return String(bytes: r.data, encoding: .ascii)
    }

    /// Toggles the reader's card-detection buzzer. Best-effort; unsupported on some models.
    @discardableResult
    public func setBuzzer(_ on: Bool) -> Bool {
        guard let r = try? transport.transmit([0xFF, 0x00, 0x52, on ? 0xFF : 0x00, 0x00]) else { return false }
        return r.isSuccess
    }

    // MARK: - Authentication

    /// Loads a key into the reader's volatile key slot (`FF 82`).
    public func loadKey(_ key: MifareKey) throws {
        var apdu: [UInt8] = [0xFF, 0x82, 0x00, keySlot, 0x06]
        apdu.append(contentsOf: key.bytes)
        try transport.transmit(apdu).checked()
    }

    /// Authenticates to a block using the currently loaded key (`FF 86`, the 10-byte form).
    /// Returns false on `69 82` (wrong key) rather than throwing, so callers can try more keys.
    public func authenticate(block: Int, keyType: MifareKeyType) throws -> Bool {
        let apdu: [UInt8] = [0xFF, 0x86, 0x00, 0x00, 0x05,
                             0x01, 0x00, UInt8(block), keyType.rawValue, keySlot]
        let r = try transport.transmit(apdu)
        if r.isSuccess { return true }
        // 69 82 = security status not satisfied: the key is simply wrong.
        if r.sw1 == 0x69 && r.sw2 == 0x82 { return false }
        throw PCSCError.statusWord(sw1: r.sw1, sw2: r.sw2)
    }

    /// Loads each candidate key and tries both key types until one authenticates.
    ///
    /// Returns the combination that worked. Order matters: callers should pass the most likely
    /// key first. On this hardware, key B with the default key opens factory sectors while key A
    /// does not, so both types are tried.
    ///
    /// The card is reset after every failed attempt. This is not defensive padding — a failed
    /// MIFARE auth poisons the session, so without the reset the *second* key always appears to
    /// fail too, and a whole card reads as unauthenticatable after one wrong guess. See
    /// `APDUTransport.reset()`.
    @discardableResult
    public func authenticateAny(
        sector: Int,
        keys: [MifareKey],
        keyTypes: [MifareKeyType] = [.keyB, .keyA]
    ) throws -> (key: MifareKey, keyType: MifareKeyType) {
        let block = Self.firstBlock(ofSector: sector)
        for key in keys {
            for type in keyTypes {
                // Reload after a reset: the reader's volatile key slot does not survive it.
                try loadKey(key)
                if (try? authenticate(block: block, keyType: type)) == true {
                    return (key, type)
                }
                try? transport.reset()
            }
        }
        throw PCSCError.authenticationFailed(sector: sector)
    }

    // MARK: - Read / write

    /// Reads one 16-byte block (`FF B0`). The sector must already be authenticated.
    public func readBlock(_ block: Int) throws -> [UInt8] {
        let data = try transport.transmit([0xFF, 0xB0, 0x00, UInt8(block), UInt8(Self.blockSize)]).checked()
        guard data.count == Self.blockSize else { throw PCSCError.truncatedResponse(length: data.count) }
        return data
    }

    /// Writes one 16-byte block (`FF D6`). The sector must already be authenticated.
    ///
    /// Refuses to write block 0 (read-only manufacturer block). Trailer writes are permitted only
    /// with `allowTrailer: true`, because a bad trailer write permanently bricks the sector (D-006).
    public func writeBlock(_ block: Int, data: [UInt8], allowTrailer: Bool = false) throws {
        guard data.count == Self.blockSize else {
            throw PCSCError.unsupported("write needs exactly \(Self.blockSize) bytes, got \(data.count)")
        }
        guard !Self.isManufacturer(block: block) else {
            throw PCSCError.unsupported("block 0 is the read-only manufacturer block")
        }
        guard !Self.isTrailer(block: block) || allowTrailer else {
            throw PCSCError.unsupported("block \(block) is a sector trailer; refusing to write without explicit opt-in")
        }
        var apdu: [UInt8] = [0xFF, 0xD6, 0x00, UInt8(block), UInt8(Self.blockSize)]
        apdu.append(contentsOf: data)
        try transport.transmit(apdu).checked()
    }

    // MARK: - Whole-card operations

    /// Result of reading one sector.
    public struct SectorDump {
        public let sector: Int
        public let blocks: [Int: [UInt8]]
        public let key: MifareKey?
        public let keyType: MifareKeyType?
        public let authFailed: Bool
    }

    /// Reads every sector it can authenticate to, skipping those it cannot.
    ///
    /// Used both for the tag-memory inspector and for the safety backup taken before any write.
    public func dumpAll(keys: [MifareKey] = [.default]) throws -> [SectorDump] {
        var out: [SectorDump] = []
        for sector in 0..<Self.sectorCount {
            let auth = try? authenticateAny(sector: sector, keys: keys)
            guard let auth else {
                out.append(SectorDump(sector: sector, blocks: [:], key: nil, keyType: nil, authFailed: true))
                continue
            }
            var blocks: [Int: [UInt8]] = [:]
            for offset in 0..<Self.blocksPerSector {
                let block = Self.firstBlock(ofSector: sector) + offset
                if let data = try? readBlock(block) { blocks[block] = data }
            }
            out.append(SectorDump(sector: sector, blocks: blocks, key: auth.key,
                                  keyType: auth.keyType, authFailed: false))
        }
        return out
    }
}
