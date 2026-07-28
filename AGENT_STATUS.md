# AGENT_STATUS

Integration branch: `feat/macos-app` · `main` protected and untouched · Cycle 3
**247 automated tests passing.**

## Legend
`queued` → `in-progress` → `review` → `tested` → `merged`

## Cycle 1 — environment & spec extraction (complete)

| Task | Objective | Status | Outcome |
|---|---|---|---|
| ENV-01 | Validate toolchain, PC/SC, reader | **merged** | No Xcode → SwiftPM; PCSC needs a C shim; ACR1552 detected |
| SPEC-01 | Tag codec / MIFARE layout / encoding | **merged** | `macOS/SPEC/01-tag-codec.md` — found the AES KDF |
| SPEC-02 | Material DB model & sync | **merged** | `macOS/SPEC/02-material-db.md` — found 4 real defects |
| SPEC-03 | Screen-by-screen UI spec | **merged** | `macOS/SPEC/03-ui.md` — 8 screens, all strings |
| SPEC-04 | SSH/printer protocol | **merged** | `macOS/SPEC/04-printer-net.md` |
| SPEC-05 | colors.db + match algorithm | **merged** | `macOS/SPEC/05-color.md` |

## Cycle 2 — core implementation (complete, all merged)

| Task | Branch | Status | Notes |
|---|---|---|---|
| CORE-01 | `feat/macos-app` | **merged** | PC/SC shim, reader, MIFARE ops, crypto, `k2diag` |
| CORE-02 | `feat/tag-codec` | **merged** | `SpoolRecord` + `TagService`; corrected a bad spec invariant |
| CORE-03 | `feat/material-db` | **merged** | Fixed 4 Windows defects; proper Codable model |
| CORE-04 | `feat/color-match` | **merged** | 31,861 colours; row-order tie-breaks; 600/600 cross-check |
| CORE-05 | `feat/printer-ssh` | **merged** | system-ssh transport; secret never in argv/env/disk |
| HW-01 | — | **complete** | 4 tags probed; scope settled in DECISIONS D-009 |

Worktrees for all five removed; branches deleted after merge.

## Cycle 3 — UI (in progress)

| Task | Branch / worktree | Status | Scope |
|---|---|---|---|
| UI-01 | `feat/ui-shell` @ `.worktrees/ui-shell` | in-progress | App shell, design system, reader monitor, tag read/write, hex inspector, `make-app.sh` |
| UI-02 | `feat/ui-screens` @ `.worktrees/ui-screens` | in-progress | Materials browser/editor, printers, upload/update sheets, settings |

UI-01 owns the shared contract (`Theme`, `.toast`, `RootView`); UI-02 consumes it and stubs
anything missing behind marked `TODO(merge)` so collisions surface locally at merge.

## Blocked / needs user action

| Item | Detail |
|---|---|
| **End-to-end physical write** | No write to a real tag has been performed. Needs explicit user consent before touching hardware. Target: the blank card `80A67939`. |
| Printer-side verification | No Creality printer available; SSH flows are mock-verified only. |

## Follow-ups scheduled (non-blocking)

- Promote the askpass helper to a bundled, signed SwiftPM product now that `Package.swift` is
  editable (CORE-05 could not touch it under its file scope).
- Bundle `db/*.json` as K2Core resources and delete `BundledMaterialSeed`'s dev-only `#filePath`
  fallback, which cannot work inside a shipped `.app`.
- `ssh -vv` probe against real K1/K2/Hi to decide whether `allowLegacyAlgorithms` should default on.
