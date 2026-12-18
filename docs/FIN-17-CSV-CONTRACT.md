# FIN-17 shared CSV import/export contract

Status: implementation contract proposal for #92, coordinated with statement import #210/#211.
Base audited: `main` at `40004b1ac87c21f392b0c517313039d30b7ad47c`.
This document defines the shared pipeline boundary; it does not claim that import/export is implemented.

## Ownership and boundary

- **FIN-17 (#92)** owns CSV byte decoding, CSV record parsing, reusable column mapping, field normalisation, row validation/status, preview, duplicate review, explicit confirmation, the safe batch-commit boundary, export and generic size/error handling.
- **Statement import (#210/#211)** owns statement-format detection and adapters: metadata preambles, headerless layouts, bank-specific date/amount conventions, signed debit/credit interpretation, account/currency/statement-period confirmation, statement provenance and source-file lifecycle.
- A statement adapter emits the same normalised import-row representation consumed by FIN-17. It must not write transactions or implement a second preview, duplicate, or commit path.
- PDF/OCR is explicitly outside this CSV delivery increment.

## Shared import representation

The parser/adapter output is an in-memory draft. Raw source cells are retained only for the active preview/review session and are not persisted as transaction data.

Each row carries:
- stable source locator (CSV logical record number, 1-based; header and skipped preamble handling belongs to the parser/adapter);
- original field values for the current preview only;
- normalised candidate values, where successfully parsed;
- zero or more validation/review messages;
- the current row status.

### Row statuses

Use one closed vocabulary across generic CSV and statement adapters:

| Status | Meaning | Can be committed? |
| --- | --- | --- |
| `valid` | Required fields parse and domain validation succeeds; no unresolved duplicate candidate | Yes, after explicit review and batch confirmation |
| `possibleDuplicate` | A candidate matches an existing movement and needs user review | Only after the user chooses to include it |
| `needsReview` | A required value is ambiguous, unmapped or needs user classification/correction | No, until resolved |
| `invalid` | The row cannot become a supported transaction under the current mapping/domain rules | No |
| `excluded` | The user explicitly excluded the row after review | No; keep it in the final summary |

A row is never silently discarded. Parsing failures that prevent a row from being represented must be surfaced as file-level/record-level errors with a source locator wherever one can be established.

## Normalised transaction fields

The shared candidate maps into the existing `TransactionDraft` and current domain types; it does not create a second transaction model.

Required for a committable ordinary movement:
- date: validated `CivilDate`;
- kind: an explicitly mapped/specified supported `TransactionKind`;
- amount: positive `DecimalAmount` with explicit ISO currency;
- description: non-empty after the existing trimming rule;
- category: required for expense/refund and forbidden for income/transfer, per `TransactionRules`;
- account: for imports, the user must select one active `FinancialAccountRecord`; account currency must match the row currency.

Optional fields:
- note;
- category mapping source label / mapping decision metadata, retained in the preview/audit context as appropriate.

Do not infer kind, category, currency or account from description text. A user-selected default currency may be proposed by the selected account, but the user must confirm it before rows are considered valid. A category mapping must resolve to a real current category and pass existing transaction validation.

### Transfer constraint

A transfer is a linked debit/credit pair in this domain. A single CSV row must never be written as a transfer. Until a paired-transfer CSV representation and tests exist, a mapped transfer row is `needsReview` or `invalid` with a clear unsupported-shape reason; it must not be coerced into income or expense.

## Mapping and templates

- Headered CSV: offer deterministic header-to-field suggestions; user can change every mapping.
- Headerless CSV: require explicit column mapping before row validation.
- Unknown/extra columns remain visible in preview but are not interpreted without mapping.
- Mapping is by source column identity/index, not by a guessed description.
- A saved personal template contains only structural mapping/configuration (column indices/header names, date/decimal conventions and any explicitly selected parser options). It must not contain imported row values, account transaction data or statement contents.
- Template reuse is a proposal; show the resolved mapping and allow correction before parsing/commit.
- Bank-specific adapters can prepopulate the same mapping/candidate contract but cannot bypass user confirmation of account and currency.

## Preview, duplicate review and commit

1. Read the selected file locally and enforce documented byte/row limits before unbounded allocation.
2. Parse records and build the draft without mutating SwiftData.
3. Show counts and row-level details for valid, possible duplicate, needs review, invalid and excluded rows.
4. Resolve mappings and correct/classify rows; users may explicitly exclude unresolved rows.
5. Compare candidates against existing records. A duplicate is a review candidate, never an automatic merge, overwrite or deletion. Keep legitimate repeated same-date/same-description/same-amount movements distinct when source identity or user review says they are distinct.
6. Show the exact write set, exclusions and affected completed accounting periods. Require explicit confirmation before any write.
7. Use the existing transaction validation rules for every candidate. Imports require an active selected account and confirmed currency even though manual entry permits an optional account.
8. Commit the complete confirmed write set atomically, including any required historical amendment records. If any write fails, roll back the entire batch and report failure; do not leave a partially imported batch.
9. Refresh the register/reconciliation only after durable success.

The commit API must accept a fully reviewed immutable batch plus the user's explicit confirmation. It must not accept raw file bytes or perform parsing while mutating the store. Batch atomicity and isolation are separately gated by #212; do not claim the import write path is safe until that evidence passes.

### How a source row is labelled

A row is named by what it is, not by where it sat in the file. The description the row carries is the label, the date and amount sit beneath it, and the source record number is secondary information. A row still in review has no parsed candidate, so the label and the second line come from the cells the mapping points at, exactly as the file wrote them. The record number is the label only when the file supplied no description at all.

### Repairing a row in place

A flagged row is repaired where it is read, not only in the full editor. The row offers the control for the fault it actually reports: a category for an expense or refund with none, the amount cell when the file's amount did not read under the declared convention, the date cell when its date did not read under the declared format. Any other fault opens the full editor.

- One fault at a time. The control offered is the one the row reports, and the row shows its new status as soon as the repair is applied.
- Nothing is guessed and nothing is overwritten silently. The category control appears only where the file gave no category, and the amount and date controls start empty: the cell the file wrote is shown beside them and is replaced only by a value the person types.
- A repair is a per-row override for this import only. It never edits the file, never touches another row, and `Restore original mapped values` puts the row back.
- A bulk category covers exactly the rows whose category cell was empty, states the count, and leaves each of those rows individually correctable afterwards.
- Repairing rows changes the write set only. Nothing is written until the write set is confirmed, which is still gated on #212.

### The production writer

The writer that adds entries to a real account is compiled in every configuration, not only Debug. It writes into the account selected in the mapping, whether that account already existed or was created in the flow.

It refuses on its own terms, so a future screen change cannot bypass the review:

- a plan that still carries an unresolved row is refused whole;
- a row that would add a movement the account already has is refused unless it was explicitly kept, and the writer re-checks the live duplicates so a stale review is refused too;
- an account that is not in the store, is archived, or no longer carries the name the review recorded is refused.

Entries are append-only, per `DECISION-APPEND-ONLY-TRANSACTIONS.md`: an import adds entries with their own identity and never mutates or deletes history. The import's identity lives with its receipt, which names exactly the entries it added; the identity is not written onto a movement. A correction is a reversing entry of its own.

The whole reviewed write set lands in one transaction or not at all. A failure part way through rolls back, and the writer then reads the store back in a fresh context: if it cannot prove the prepared entries are absent it reports the outcome as unverified and never invites a retry.

The receipt states the account, the number of entries added, the rows excluded, and offers the export of exactly those entries.

### Existing-domain constraints to preserve

- `TransactionManagement.validate` is the per-row domain preflight and must remain the source of transaction rules.
- `TransactionManagement.create` is a one-record API, not a batch-atomic import API; looping over it is not an acceptable batch implementation.
- Completed periods use the existing amendment semantics. A batch affecting completed history requires the approved single batch confirmation/reason, and each affected transaction gets its own amendment audit record.
- The current `TransactionRecord` shape is in frozen schema snapshots. Do not add import metadata fields to it or edit frozen schema copies. New durable provenance requires a reviewed additive schema/migration decision; generic CSV need not persist raw row contents.

## Export contract

The app's own export is versioned and deterministic. It includes, at minimum, the supported transaction facts required to reconstruct a movement without locale-dependent interpretation:
- date in ISO `YYYY-MM-DD`;
- kind as the domain raw value;
- amount as canonical decimal text (no grouping separator; dot decimal separator);
- explicit ISO currency code;
- description;
- category label when applicable;
- note when present;
- account name/reference when available.

Use UTF-8, RFC-4180-compatible quoting, a stable header order, and a documented line-ending policy. Empty optional values are empty fields, not invented zeroes. Export must not silently convert currencies, round amounts, omit unsupported rows, or leak internal identifiers/provenance. Transfer export must preserve the paired nature (for example, a stable export-local pair key and direction) or explicitly disclose unsupported transfer round-trip; it must never export a pair as two unrelated expenses.

Re-importing an export is still subject to preview and duplicate review. The exporter does not bypass import safety.

## Privacy and file lifecycle

- Parsing, mapping, validation, preview, duplicate matching and export run on-device.
- No statement or transaction row data, descriptions, account names, file contents, hashes or source locators are sent to analytics, diagnostics or external services.
- Raw file bytes and raw row values are temporary working data only. Release them when the flow is cancelled or completed.
- Statement-specific original-file deletion and minimum provenance retention are owned by #210/#211/#214, not by the generic CSV pipeline.
- Hashes/source locators are sensitive correlation data and must not appear in logs.

## File limits and recoverable errors

Set explicit maximum file bytes, record count, field length and column count after profiling on supported iOS devices. Reject over-limit input before expensive parsing where possible. Errors must identify the recoverable action (choose another file, correct mapping, review a row, or retry) and preserve no partial store writes. Do not claim performance limits until measured.

## What a mapping declares

A mapping is the person's statement about their own file. The importer proposes one before it asks
anything: header names first, then the values in each column, then the only active account when there
is exactly one. A field is only proposed when the file supports it; anything else is a question on the
screen, with every control still available to change the answer. The mapping carries the column
indices, whether the first record is a header, the amount convention, the decimal convention, and one
date convention chosen from an explicit list: `2026-12-17`, `20261217`, `17/12/2026`, `12/17/2026`,
`17-12-2026`, `12-17-2026`, and a fixed-width month-name form such as `01Mar2026` (a one- or two-digit
day, a three-letter month name matched against a fixed table rather than the device locale, and a
four-digit year). No format is inferred from a value the column does not agree with.

Two further declarations make a real bank export importable:

- a count of leading records that are not part of the table, applied before the header record is
  read. The count is explicit and nothing detects where the table starts, because a guessed start is
  a row silently dropped.
- a default category for rows whose category cell is empty, used only where a category is required
  (expense and refund). It is chosen once, shown on every row it settles, and never guessed.

Automatic statement-format detection stays with #210/#211. These are the declarations a person can
make when that detection is absent or wrong.

## Acceptance-criterion to evidence map

| #92 acceptance criterion | Required automated evidence |
| --- | --- |
| Preview shows valid, invalid and possible duplicate rows | Parser/mapping/validation tests cover each state and stable row locators; preview model test asserts all states are represented |
| User confirms before records are created | Commit API rejects unconfirmed batches; tests prove preview/cancel creates no records and confirmation is required |
| Failed imports leave no partial unreported data | Import-shaped batch rollback/isolation tests from #212, plus injected failure after transaction and any amendment/provenance insert; fresh context proves zero batch writes |
| Export round-trips supported fields without loss | Golden export tests for quoting, Unicode, empty optional fields, dates, decimal/currency fidelity, category/account/note, and transfer pairing; export→parse→normalise comparison |
| Sensitive data is not sent externally | Architecture test/review evidence that import/export has no network/analytics path; privacy tests for diagnostics redaction |
| Large files have documented limits and recoverable errors | Boundary tests at/over each configured limit, malformed UTF-8/CSV tests, cancellation/retry tests, and measured device profile supporting the documented caps |

## Explicit non-goals for this increment

- PDF parsing, Vision OCR, image processing.
- Bank-feed connectivity.
- Automatic commitment detection or automatic categorisation.
- Silent duplicate suppression or merge.
- Persisting original CSV contents.
- A second statement-specific write pipeline.
