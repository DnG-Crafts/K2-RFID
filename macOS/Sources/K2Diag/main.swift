import Foundation
import K2Core

// Headless diagnostic CLI for hardware-in-the-loop verification.
// Deliberately separate from the GUI so reader problems can be diagnosed without launching the app.

func usage() {
    print("""
    k2diag — CFS-RFID hardware diagnostics

      k2diag readers            List connected PC/SC readers
      k2diag watch              Wait for a tag and report its type and UID
      k2diag dump [--keys HEX,HEX...]
                                Dump every readable sector (default key FFFFFFFFFFFF)
      k2diag keys               Probe which keys and key types open each sector

    Reads only. This tool never writes to a tag.
    """)
}

func openContext() -> PCSCContext? {
    do { return try PCSCContext() }
    catch { print("PC/SC unavailable: \(error.localizedDescription)"); return nil }
}

/// Polls for a card, since macOS PC/SC gives us no usable direct-connect notification path.
func waitForCard(_ ctx: PCSCContext, timeout: TimeInterval = 60) -> CardSession? {
    let deadline = Date().addingTimeInterval(timeout)
    var announced = false
    while Date() < deadline {
        if let session = try? ctx.connectToAnyCard() { return session }
        if !announced {
            print("Waiting for a tag — place it on the reader…")
            announced = true
        }
        usleep(300_000)
    }
    return nil
}

func describe(_ session: CardSession) -> (CardType, [UInt8]) {
    let atr = (try? session.atr()) ?? []
    let type = CardType.from(atr: atr)
    let card = MifareClassicCard(transport: session)
    let uid = (try? card.readUID()) ?? []
    print("Reader:  \(session.readerName)")
    print("ATR:     \(atr.hexStringSpaced)")
    print("Type:    \(type)")
    print("UID:     \(uid.hexString)")
    return (type, uid)
}

let args = Array(CommandLine.arguments.dropFirst())
let command = args.first ?? "help"

switch command {
case "readers":
    guard let ctx = openContext() else { exit(1) }
    let names = (try? ctx.readerNames()) ?? []
    if names.isEmpty {
        print("No readers connected.")
        exit(2)
    }
    for (i, n) in names.enumerated() { print("[\(i)] \(n)") }

case "watch":
    guard let ctx = openContext() else { exit(1) }
    guard let session = waitForCard(ctx) else { print("Timed out."); exit(2) }
    _ = describe(session)

case "dump":
    guard let ctx = openContext() else { exit(1) }
    guard let session = waitForCard(ctx) else { print("Timed out."); exit(2) }
    let (_, uid) = describe(session)

    // The sector key is derived from this tag's own UID, so it must be computed per tag
    // rather than supplied. Extra keys can still be passed for experimentation.
    var keys: [MifareKey] = []
    if !uid.isEmpty, let derived = try? CrealityCrypto.deriveSectorKey(uid: uid) {
        keys.append(derived)
        print("Derived: \(derived) (from UID via AES-128-ECB)")
    }
    keys.append(.default)
    if let idx = args.firstIndex(of: "--keys"), idx + 1 < args.count {
        keys += args[idx + 1].split(separator: ",").compactMap { MifareKey(hex: String($0)) }
    }
    print("Keys:    \(keys.map(\.description).joined(separator: ", "))\n")

    let card = MifareClassicCard(transport: session)
    let dumps = try card.dumpAll(keys: keys)
    for d in dumps {
        if d.authFailed {
            print("S\(String(format: "%02d", d.sector)): AUTH FAILED with all supplied keys")
            continue
        }
        print("S\(String(format: "%02d", d.sector)) [key\(d.keyType?.description ?? "?") \(d.key?.description ?? "")]:")
        for block in d.blocks.keys.sorted() {
            let data = d.blocks[block]!
            let marker = MifareClassicCard.isTrailer(block: block) ? "T" : " "
            print("   b\(String(format: "%02d", block))\(marker): \(data.hexStringSpaced)  |\(data.asciiDump)|")
        }
        // Sector 1 carries the AES-encrypted spool record; show the decrypted form too.
        if d.sector == 1 {
            let ordered = [4, 5, 6].compactMap { d.blocks[$0] }
            if ordered.count == 3, let plain = try? CrealityCrypto.decryptPayload(ordered) {
                print("   ── decrypted payload ──")
                print("   hex  : \(plain.hexString)")
                print("   ascii: |\(plain.asciiDump)|")
            }
        }
    }

case "keys":
    guard let ctx = openContext() else { exit(1) }
    guard let session = waitForCard(ctx) else { print("Timed out."); exit(2) }
    _ = describe(session)
    // Well-known MIFARE Classic keys, so an unknown tag can be characterised quickly.
    let candidates: [(String, String)] = [
        ("default",     "FFFFFFFFFFFF"),
        ("zeros",       "000000000000"),
        ("NFC Forum",   "D3F7D3F7D3F7"),
        ("MAD",         "A0A1A2A3A4A5"),
        ("Infineon",    "B0B1B2B3B4B5"),
        ("Transport A", "4D3A99C351DD"),
        ("Transport B", "1A982C7E459A"),
    ]
    let card = MifareClassicCard(transport: session)
    print("\nsector  keyA           keyB")
    for sector in 0..<MifareClassicCard.sectorCount {
        var hits: [MifareKeyType: String] = [:]
        for (name, hex) in candidates {
            guard let key = MifareKey(hex: hex) else { continue }
            try? card.loadKey(key)
            for type in MifareKeyType.allCases where hits[type] == nil {
                if (try? card.authenticate(block: MifareClassicCard.firstBlock(ofSector: sector),
                                           keyType: type)) == true {
                    hits[type] = name
                }
            }
        }
        let a = hits[.keyA] ?? "—"
        let b = hits[.keyB] ?? "—"
        print("  \(String(format: "%02d", sector))    \(a.padding(toLength: 14, withPad: " ", startingAt: 0)) \(b)")
    }

default:
    usage()
}
