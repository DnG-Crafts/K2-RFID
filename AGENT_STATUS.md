# AGENT_STATUS

Integration branch: `feat/macos-app` · `main` protected · Updated: cycle 1

## Legend
`queued` → `in-progress` → `review` → `tested` → `merged`

## Cycle 1 — spec extraction & environment validation

| Task ID | Agent | Objective | Branch | Status | Blockers | Next action |
|---|---|---|---|---|---|---|
| ENV-01 | Orchestrator | Validate toolchain, PC/SC, reader | `feat/macos-app` | **merged** | — | Done. Findings in MULTI_AGENT_PLAN §2 |
| HW-01 | Orchestrator | Hardware-in-the-loop APDU probe on ACR1552 | `feat/macos-app` | **in-progress** | Needs tag on reader; default key auth failed | Persistent watcher armed; identify card type via ATR |
| SPEC-01 | Reverse-eng | Tag codec / MIFARE layout / field encoding | (read-only) | in-progress | — | → `macOS/SPEC/01-tag-codec.md` |
| SPEC-02 | Reverse-eng | Material DB model, JSON schema, sync | (read-only) | in-progress | — | → `macOS/SPEC/02-material-db.md` |
| SPEC-03 | UI analyst | Screen-by-screen UI/UX spec + macOS adaptation | (read-only) | in-progress | — | → `macOS/SPEC/03-ui.md` |
| SPEC-04 | Protocol analyst | SSH/printer upload & update protocol | (read-only) | in-progress | — | → `macOS/SPEC/04-printer-net.md` |
| SPEC-05 | Reverse-eng | colors.db format + color-match algorithm | (read-only) | in-progress | — | → `macOS/SPEC/05-color.md` |

## Cycle 2 — planned (gated on SPEC-01..05)

| Task ID | Objective | Depends on | Parallel-safe |
|---|---|---|---|
| ARCH-01 | Lock module interfaces & view-model contracts | SPEC-01..05 | no (gate) |
| CORE-01 | CPCSC shim + reader abstraction + MockReader | ARCH-01, HW-01 | — |
| CORE-02 | Tag codec (encode/decode/verify) | ARCH-01, SPEC-01 | yes |
| CORE-03 | Material DB (model, persistence, versioning) | ARCH-01, SPEC-02 | yes |
| CORE-04 | Color matching + image extraction | ARCH-01, SPEC-05 | yes |
| CORE-05 | Printer SSH/upload/update | ARCH-01, SPEC-04 | yes |
| UI-01..05 | SwiftUI screens | ARCH-01, SPEC-03, CORE-* contracts | yes (per screen) |

## Worktrees
None yet. Will be created per CORE-*/UI-* task at `.worktrees/<task-id>` once ARCH-01 locks interfaces.

## Open blockers requiring user input
- **HW-01**: a Creality spool tag must be held on the ACR1552 long enough for the probe sweep
  (~2 s). Default-key auth failed on the tag presented, so card type and key scheme are unconfirmed.
