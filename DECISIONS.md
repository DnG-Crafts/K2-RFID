# DECISIONS

Format: decision · context · alternatives · chosen · why · impact

---

## D-001 — Language & UI framework: Swift + SwiftUI
**Context:** Port a WinForms/.NET 4.8 app to macOS with native feel.
**Alternatives:** (a) .NET MAUI / Avalonia to reuse C# logic; (b) Catalyst; (c) Electron; (d) Swift+SwiftUI.
**Chosen:** Swift + SwiftUI (AppKit where needed).
**Why:** No runtime dependency to ship; direct access to PCSC.framework, CoreGraphics, Keychain;
native macOS look/feel; avoids dragging a .NET runtime into a self-contained `.app`. The C# logic
is small enough (~6.7k LOC, much of it Designer boilerplate) that reuse is not worth the runtime cost.
**Impact:** Full rewrite of UI; business logic translated, not reused. Test vectors become the
parity mechanism against the Windows original.

## D-002 — Build system: Swift Package Manager, not Xcode
**Context:** Probed the machine — only Command Line Tools installed; `xcodebuild` unavailable.
**Alternatives:** (a) require user to install Xcode; (b) SwiftPM + hand-assembled `.app`.
**Chosen:** SwiftPM, with a `make-app.sh` that assembles `K2RFID.app` (Info.plist, icon, ad-hoc codesign).
**Why:** Works on the machine as-is; no multi-GB install gate; reproducible from CLI; still produces
a real double-clickable app bundle.
**Impact:** No Interface Builder, no Xcode test runner. Tests run via `swift test`. Distribution
signing/notarization is out of scope unless requested.

## D-003 — PC/SC access via an isolated C shim
**Context:** `import PCSC` from Swift fails: the framework's modulemap declares `requires !swift`.
Including `<PCSC/winscard.h>` from a C target still fails, because the module is implicitly imported
into Swift through the header chain.
**Alternatives:** (a) CryptoTokenKit `TKSmartCard`; (b) redeclare winscard prototypes in Swift;
(c) C shim exposing a narrow `k2_*` API, with PCSC headers included only in the `.c` file.
**Chosen:** (c) — validated working end to end.
**Why:** Keeps the incompatible module entirely out of Swift's view; gives full winscard capability
(status-change monitoring, control codes) that `TKSmartCard` does not expose; the narrow surface is
easy to mock and audit.
**Impact:** One small C target (`Sources/CPCSC`). `SCARD_CTL_CODE` must be defined manually
(`0x42000000 + code`) as macOS's pcsclite headers omit it.

## D-004 — Reader support is generic PC/SC, not device-specific
**Context:** Windows app targets the ACR122U; the user's device is an ACR1552.
**Chosen:** Implement the ACS pseudo-APDU set (`FF CA` UID, `FF 82` load key, `FF 86` auth,
`FF B0` read, `FF D6` write) against any PC/SC reader; treat reader-specific escapes (buzzer,
firmware string) as **optional, best-effort, non-fatal**.
**Why:** The MIFARE command set is common across ACS readers; hard-coding a model would break the
user's primary device. Optional-escape handling means an unsupported buzzer command degrades
gracefully instead of failing a write.
**Impact:** Broader hardware support than the Windows original. Reader-specific niceties may be
unavailable on some models — surfaced in UI as disabled, not broken.

## D-005 — `SCARD_SHARE_DIRECT` is unavailable on macOS
**Context:** Probe returned `0x80100011` (SCARD_E_UNSUPPORTED_FEATURE) for direct connect on both
ACR1552 slots.
**Chosen:** Route all reader commands through a normal shared card session; require a card present
for firmware/buzzer queries; never make app startup depend on a direct connection.
**Why:** Platform limitation, not a bug we can fix.
**Impact:** "Reader firmware" and buzzer toggle behave differently from Windows — documented as an
accepted divergence rather than a defect.

## D-007 — Tests are a plain executable, not a `testTarget`
**Context:** `swift test` needs XCTest, which ships with Xcode and is absent here. The toolchain's
bundled `Testing.framework` links but fails at runtime — dyld cannot resolve `lib_TestingInterop.dylib`,
which does not exist anywhere on the system. Both were tried and both are dead ends on this machine.
**Alternatives:** (a) require Xcode; (b) vendor swift-testing as a package dependency; (c) a small
in-repo harness compiled as an executable target.
**Chosen:** (c) — `Sources/K2Tests` with `Harness.swift`, run via `swift run K2Tests`.
**Why:** Runs anywhere Swift runs, including CI, with zero toolchain assumptions and no network
dependency. Exit code 0/1 drops straight into a pipeline. The harness is ~120 lines.
**Impact:** No Xcode test UI and no parallel test execution. Assertions are functions
(`t.equal`, `t.throwsError`) rather than macros. Migrating to swift-testing later is mechanical.

## D-008 — Golden vectors come from compiling the reference implementation, never from hand calculation
**Context:** The extracted codec spec supplied a hand-computed "block 6 is always
`FAC8F07509292DF943D4CDF64CBA06A1`" invariant. Compiling this repo's own Arduino AES
(`Arduino/ESP32/Spool_ID/src/AES/AES.cpp`) natively and running it produced
`C3B98E0E7A3D248A5D7813C0E26B581A` for AES(zeros) — the spec's constant was simply wrong, and the
stated premise (that block 6 is all zeros for a 40-char record) was also wrong, since block 6 covers
payload bytes 32–47.
**Chosen:** All crypto golden vectors are generated by `macOS/Tools/aes-reference-check.sh`, which
compiles the in-repo Arduino AES and prints its output. Vectors are pinned as tests.
**Why:** The port must be byte-identical to the firmware that programs real tags. A wrong constant
in a test is worse than no test — it manufactures false confidence. The reference implementation is
sitting in the repository; there is no reason to guess.
**Impact:** The Swift AES layer is now proven byte-identical to the reference for key derivation,
payload encryption, and decryption. Any future spec claim about tag bytes must be validated the
same way before it is trusted.

## D-006 — Hardware safety: writes are explicit and reversible where possible
**Context:** Writing a wrong payload to a real spool tag can brick a customer's spool data, and
sector-trailer writes can permanently lock a tag.
**Chosen:** Read-before-write with a full pre-write diff shown to the user; explicit confirmation
for any destructive operation; automatic backup dump of all readable sectors before any write;
key/trailer modification gated behind an explicit advanced toggle.
**Why:** The Windows app is comparatively unguarded; on a rewrite we can be safer at no UX cost.
**Impact:** Slightly more confirmation UI than Windows. Considered a deliberate improvement.
