# Import profile fixtures (#214, §7)

Generated, synthetic, deterministic. There is no real statement, no personal data and no derived
value from any real file here. `generate-import-fixtures.py` rebuilds every fixture byte for byte
from a seed, and `manifest.json` records each file's size, row count, column count and SHA-256 so a
profile run can prove it used the same input.

## What to commit, and what not to

Commit the generator, this note and `manifest.json`. Do not commit the fixture bytes: the set is
43.8 MB, it regenerates in about three seconds, and the manifest's hashes prove the regenerated
bytes are identical. Regenerate into a directory the profile run uses:

```
python3 scripts/generate-import-fixtures.py --out /tmp/import-profile
python3 scripts/generate-import-fixtures.py --out /tmp/import-profile-2   # determinism check
```

Add `--skip-large` to leave out the 5 MB and 20 MB files, which is enough for a parser-only check.

## The set

| Group | Files | What it exercises |
| --- | --- | --- |
| Rows | `rows_1000` to `rows_50000` | Row-count scaling at four columns, the main draft-memory case |
| Columns | `cols_4`, `cols_12`, `cols_40` | Wider mapping tables at a fixed 5000 rows |
| Field length | `field_64`, `field_256`, `field_1024` | Long descriptions at a fixed 5000 rows |
| File size | `size_100KB`, `size_1MB`, `size_5MB`, `size_20MB` | Byte-size scaling with realistic row density |
| Duplicates | `repeated_rows` | 5000 rows where every tenth repeats the previous row exactly, each with its own locator, so review and identity rules have something to separate |
| Malformed | `malformed_bad_utf8`, `malformed_ragged_row`, `malformed_unterminated_quote`, `malformed_crlf`, `malformed_empty`, `malformed_preamble_only` | Encoding, ragged records, an unterminated quote, CRLF, a zero-byte file and a file with a preamble and no rows |
| PDF | `text_1p` to `text_50p` | Text PDFs of 1, 5, 20 and 50 pages, 40 rows per page |

Row shape follows the structural layout recorded in #211, without its contents: a short metadata
preamble, then headerless rows of date (`01Mar2026`), description, signed amount and running
balance. Extra columns are synthetic reference fields. Amounts and balances are generated, so a
balance column is internally consistent but is evidence for nothing.

## The profile run

Run on device first. A simulator can regress-check a limit afterwards; it cannot set one, because
its memory behaviour is not the device's.

For each fixture record:

- peak memory during parse, as the app can measure it;
- time from file selection to the first preview;
- commit duration for the confirmed write set;
- time to cancel, measured from the cancel action to a released draft.

Two devices: the owner's iPhone 17 Pro and the oldest device the iOS 26 deployment target supports.

## Turning a profile into a limit

A limit is set where peak memory stays under a stated fraction of the device budget and time to
first preview stays under a stated budget, with both numbers recorded beside the profile that
produced them. Until that record exists, every limit stays unset and nothing in the app may present
a maximum file size, page count, row count or batch size as supported.

The safety mechanism comes first and carries no number: one limits type with named constants, the
byte limit checked before allocation, the row limit checked before a row is materialised, and a
refusal that names the recoverable action. When the profile lands, the number goes in that one place.
