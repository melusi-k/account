# FIN-17 validation notes

This is one draft line of work for issue #92. It brings together the original implementation commits from PRs #216, #217, #232, #233 and #234. No branch or issue was deleted or marked complete.

| Requirement | Evidence needed before merge |
| --- | --- |
| AC-1: label all data rows | Show the native CSV entry, an explicitly mapped file and every preview row. The fixture has one existing possible duplicate, one invalid amount and one valid row. The tests exercise correction, keeping a duplicate as a separate row and explicitly excluding an invalid row. |
| AC-2: confirm the exact write set | Compare the reviewed target account, candidate rows, exclusions and affected completed periods. The file-backed fixture must refuse an absent or stale confirmation; the actual app must require the final confirm action before it uses a writer. |
| AC-3: reject partial, unreported imports | Use a dedicated file-backed SwiftData context with autosave disabled; inject a failure after a first insert; verify zero new movements and no lost unsaved edit in a separate context. On success, read each movement through a fresh context. The file-backed suite calls the same writer as the isolated in-memory sample UI. Neither calls the production store. |
| AC-4: export the resulting movements | Round-trip an explicitly versioned CSV through the parser. Preserve exact amounts, currency, dates, notes, text and quoting. Refuse any linked movement that v1 cannot represent instead of silently skipping it. The debug sample presents a Files export button after a verified receipt. The file-backed test compares receipt rows with a new store context and checks the resulting bytes by re-import. |
| AC-5: keep sensitive data local | Open the original file in place. Keep the raw source and overrides only for the active preview. Do not retain copies, fingerprints or URLs and do not log or send raw source values. Run with synthetic inputs only during verification. |
| AC-6: document limits and recoverable errors | Exercise the exact byte ceiling, a file above it and malformed quoted input. These are defensive limits, not support promises. Leave device limits unprofiled if they have not been measured. |

The capture branch runs a test-only synthetic file through the real app UI and file reader, with no production writer. [Screen capture #40](https://github.com/melusi-k/account/actions/runs/50111041753) stopped on a fixture category initializer before running the simulator test. The app sample is enabled only in Debug with `-csvFixtureCommit` and cannot write from the regular file picker. The sample button makes its own in-memory store. Positive sample and rollback checks do not approve connecting the production path. A workflow status alone does not verify a screen: inspect the PNG, the head in its provenance note and the visible fixture content. Partial images do not prove omitted stages.

The consolidated draft must stay unmerged until the actual picker, mapping, preview, resolve, confirm, atomic write and export journey works on fixtures and all required exact-head checks pass. There is no real statement or user store in this work.
