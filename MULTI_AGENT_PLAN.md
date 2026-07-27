# MULTI_AGENT_PLAN — macOS port of CFS-RFID

## 0. Handoff reality check

There were **no pre-existing handoff notes** in this repository (`HANDOFF.md`, `_instructions.md`,
status docs — none present). The repo is a clean fork of `DnG-Crafts/K2-RFID` at `7101bac`, with
`Windows/`, `Android/`, `Arduino/`, `db/`, `docs/`, `root/` trees and no prior macOS work, no extra
branches, and no worktrees.

Context for this effort is therefore reconstructed from:
- The Windows C# source (`Windows/CFS-RFID/`, ~6,750 LOC) — the authoritative behavioral spec.
- The root `README.md` tag-format diagram.
- Live probing of the user's attached hardware (see §2).

This document is the plan of record from here on.

## 1. Goal

Ship a native macOS application at functional parity with the Windows WinForms app
(`Windows/CFS-RFID`): read, decode, encode and write Creality K1/K2/HI/CFS filament-spool
RFID tags (MIFARE Classic 1K) over a USB PC/SC reader, manage the local material database,
and push database updates to the printer.

**Hardware requirement:** must work with the user's **ACS ACR1552** (confirmed attached).
The ACR122U supported by the Windows app must also work, since both speak the same ACS
pseudo-APDU set over PC/SC.

## 2. Verified environment facts (probed, not assumed)

| Fact | Result | Consequence |
|---|---|---|
| macOS | 26.5.2 (Darwin 25.5) | Target macOS 14+ |
| Swift | 6.3.3, CLT only | **No Xcode** → SwiftPM build, hand-assembled `.app` |
| `xcodebuild` | unavailable | No `.xcodeproj`, no Interface Builder, no XCTest-via-Xcode |
| SwiftUI + AppKit from SwiftPM | ✅ builds & links | UI stack viable |
| `PCSC.framework` | present, headers in SDK | PC/SC viable |
| `import PCSC` from Swift | ❌ `requires !swift` in modulemap | Needs isolated C shim (validated ✅) |
| `SCARD_CTL_CODE` | not defined on macOS | Define manually as `0x42000000 + code` |
| Reader detected | ✅ `ACS ACR1552 1S CL Reader(1)` and `(2)` | Two contactless slots exposed |
| `SCARD_SHARE_DIRECT` | ❌ `0x80100011` unsupported | Reader-escape cmds need a card present |
| MIFARE APDU suite on ACR1552 | ⏳ pending tag presentation | Gated on hardware-in-the-loop probe |

## 3. Architecture

```
K2RFID.app
└── Sources/
    ├── CPCSC/            C shim isolating PCSC.framework  (narrow k2_* API)
    ├── K2Core/           Pure Swift, zero UI, fully unit-testable
    │   ├── PCSC/         Context, reader enumeration, card session, APDU
    │   ├── Reader/       CardReader protocol + ACS impl + MockReader
    │   ├── Tag/          MIFARE sector model, auth, read/write, codec
    │   ├── Material/     Filament model, MaterialDB, versioning, persistence
    │   ├── Color/        colors.db lookup + image → color extraction
    │   └── Printer/      SSH/SFTP upload + DB update flows
    └── K2App/            SwiftUI views, view models, app lifecycle
```

**Dependency rule:** `K2App → K2Core → CPCSC`. `K2Core` never imports SwiftUI/AppKit.
Everything hardware-touching sits behind a protocol with a mock, so the entire codec,
database, and color layer is testable with no reader attached.

## 4. Task tree & dependency map

```
SPEC-01 tag codec ─┐
SPEC-02 material  ─┤
SPEC-03 ui        ─┼─→ ARCH-01 lock interfaces ─┬─→ CORE-01 PCSC+Reader ──┬─→ INT-01 ─→ UX-01 ─→ REL-01
SPEC-04 printer   ─┤                            ├─→ CORE-02 Tag codec ────┤
SPEC-05 color     ─┘                            ├─→ CORE-03 Material DB ──┤
                                                ├─→ CORE-04 Color ────────┤
                                                ├─→ CORE-05 Printer/SSH ──┤
                                                └─→ UI-01..05 SwiftUI ────┘
HW-01 hardware probe (parallel, gates CORE-01 sign-off)
```

Parallel-safe: SPEC-01..05 (read-only, disjoint outputs); CORE-02/03/04 (disjoint modules
behind locked interfaces); UI screens once view-model contracts are fixed.

Serialized: ARCH-01 must land before any CORE work. CORE-01 must land before HW sign-off.
Integration merges happen in dependency order.

## 5. Merge order

`feat/macos-app` is the **integration branch**; `main` is protected and untouched.

1. `chore/macos-scaffold` — package layout, build script, CI-able test entry
2. `feat/pcsc-reader` — CPCSC shim + reader abstraction + mock
3. `feat/tag-codec`
4. `feat/material-db`
5. `feat/color-match`
6. `feat/printer-ssh`
7. `feat/ui-*` (per screen)
8. integration + UX passes

## 6. Definition of done

- Reads a real Creality tag on the ACR1552 and decodes every field correctly.
- Writes a tag that a Creality printer accepts (or, if unverifiable, byte-identical to what
  the Windows app produces for the same inputs — proven by shared test vectors).
- Material DB browse/add/edit/remove/persist, and DB update push to printer.
- Unit tests green; integration tests green; hardware smoke test executed and recorded.
- Full UX cycle completed on every screen; `TEST_MATRIX.md` scenarios pass.
- Ships as a launchable `.app` bundle with documented build steps.
- Open risks documented and accepted in `RISKS.md`.
