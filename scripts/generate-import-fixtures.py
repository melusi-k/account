#!/usr/bin/env python3
"""Generate synthetic statement-import fixtures for performance profiling (#214, §7).

Every fixture is generated, deterministic and synthetic. There is no real statement, no personal
data and no derived value from any real file in here. The same seed always produces the same bytes,
so a profile run can be repeated against an identical input.

The row layout mirrors the structural shape recorded in #211 for the supplied sample, without any
of its contents: a short metadata preamble, then headerless rows of date, description, signed
amount and running balance. Extra columns are synthetic reference fields.

Usage:
    python3 generate-import-fixtures.py --out fixtures/import-profile [--seed 214] [--skip-large]

It writes the fixtures plus manifest.json and prints a summary table. Nothing here sets a limit:
the point is to give the profile run a recorded, reproducible input.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import random
import sys

WORDS = [
    "synthetic", "fixture", "sample", "ledger", "movement", "debit", "credit", "transfer",
    "grocery", "fuel", "utility", "rental", "school", "clinic", "hardware", "bakery",
]
MONTHS = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]


def preamble(rows: int, columns: int, note: str) -> list[str]:
    return [
        "SYNTHETIC STATEMENT FIXTURE",
        "This file contains generated data only. It is not a real statement.",
        f"Purpose: {note}",
        f"Rows: {rows}; columns: {columns}",
        "Period: 01Mar2026 to 31Mar2026",
        "Currency: ZAR",
        "",
    ]


def civil_date(day: int) -> str:
    month = MONTHS[min((day - 1) // 28, 11)]
    return f"{(day - 1) % 28 + 1:02d}{month}2026"


def row(rng: random.Random, index: int, columns: int, description_length: int,
        balance: float) -> tuple[list[str], float]:
    amount = round(rng.uniform(-2500.0, 2500.0), 2)
    balance = round(balance + amount, 2)
    words: list[str] = []
    while len(" ".join(words)) < description_length:
        words.append(rng.choice(WORDS))
    description = " ".join(words)[:description_length]
    cells = [civil_date(index + 1), description, f"{amount:.2f}", f"{balance:.2f}"]
    for extra in range(columns - 4):
        cells.append(f"ref{rng.randrange(10 ** 6):06d}")
    return cells, balance


def write_csv(path: str, rows: int, columns: int, description_length: int, seed: int,
              note: str, newline: str = "\n") -> dict:
    rng = random.Random(seed)
    balance = 1000.0
    lines = preamble(rows, columns, note)
    for index in range(rows):
        cells, balance = row(rng, index, columns, description_length, balance)
        lines.append(",".join(cells))
    body = newline.join(lines) + newline
    with open(path, "w", encoding="utf-8", newline="") as handle:
        handle.write(body)
    return describe(path, rows, columns, description_length, note)


def write_csv_by_size(path: str, target_bytes: int, columns: int, seed: int, note: str) -> dict:
    """Rows until the file reaches the target size, so a byte-size case is exact."""
    rng = random.Random(seed)
    balance = 1000.0
    lines = preamble(0, columns, note)
    index = 0
    size = len("\n".join(lines)) + 1
    while size < target_bytes:
        cells, balance = row(rng, index, columns, 64, balance)
        line = ",".join(cells) + "\n"
        lines.append(line.rstrip("\n"))
        size += len(line.encode("utf-8"))
        index += 1
    lines[3] = f"Rows: {index}; columns: {columns}"
    with open(path, "w", encoding="utf-8", newline="") as handle:
        handle.write("\n".join(lines) + "\n")
    return describe(path, index, columns, 64, note)


def write_repeated_rows(path: str, rows: int, seed: int, note: str) -> dict:
    """Every tenth row repeats the previous row exactly, with its own source locator."""
    rng = random.Random(seed)
    balance = 1000.0
    lines = preamble(rows, 4, note)
    previous = None
    for index in range(rows):
        if previous is not None and index % 10 == 9:
            cells = previous
        else:
            cells, balance = row(rng, index, 4, 64, balance)
            previous = cells
        lines.append(",".join(cells))
    with open(path, "w", encoding="utf-8", newline="") as handle:
        handle.write("\n".join(lines) + "\n")
    return describe(path, rows, 4, 64, note)


def write_malformed(directory: str) -> list[dict]:
    results = []
    base = preamble(3, 4, "malformed input case")

    path = os.path.join(directory, "malformed_bad_utf8.csv")
    with open(path, "wb") as handle:
        body = "\n".join(base + ["01Mar2026,caf\xe9 synthetic,-10.00,990.00"]) + "\n"
        handle.write(body.encode("latin-1"))
    results.append(describe(path, 1, 4, 64, "one row in Latin-1 among UTF-8 rows"))

    path = os.path.join(directory, "malformed_ragged_row.csv")
    with open(path, "w", encoding="utf-8") as handle:
        handle.write("\n".join(base + ["01Mar2026,synthetic,-10.00,990.00",
                                       "02Mar2026,synthetic,-5.00"]) + "\n")
    results.append(describe(path, 2, 4, 64, "second row has three fields"))

    path = os.path.join(directory, "malformed_unterminated_quote.csv")
    with open(path, "w", encoding="utf-8") as handle:
        handle.write("\n".join(base + ['01Mar2026,"synthetic,-10.00,990.00']) + "\n")
    results.append(describe(path, 1, 4, 64, "unterminated quoted field"))

    path = os.path.join(directory, "malformed_crlf.csv")
    write_csv(path, 100, 4, 64, 214, "CRLF line endings", newline="\r\n")
    results.append(describe(path, 100, 4, 64, "CRLF line endings"))

    path = os.path.join(directory, "malformed_empty.csv")
    open(path, "wb").close()
    results.append(describe(path, 0, 0, 0, "zero-byte file"))

    path = os.path.join(directory, "malformed_preamble_only.csv")
    with open(path, "w", encoding="utf-8") as handle:
        handle.write("\n".join(base) + "\n")
    results.append(describe(path, 0, 4, 0, "preamble and no rows"))
    return results


def write_pdf(path: str, pages: int, seed: int, note: str) -> dict:
    """A minimal text PDF, one page per page object, with synthetic rows drawn as text."""
    rng = random.Random(seed)
    rows_per_page = 40
    contents = []
    for page in range(pages):
        lines = [f"SYNTHETIC STATEMENT FIXTURE  page {page + 1} of {pages}",
                 "Generated data only. Not a real statement.",
                 ""]
        balance = 1000.0
        for offset in range(rows_per_page):
            index = page * rows_per_page + offset
            cells, balance = row(rng, index, 4, 48, balance)
            lines.append("  ".join(cells))
        escaped = []
        for line in lines:
            safe = line.replace("\\", r"\\").replace("(", r"\(").replace(")", r"\)")
            escaped.append(f"({safe}) Tj T*")
        stream = "BT /F1 8 Tf 36 806 Td 11 TL\n" + "\n".join(escaped) + "\nET\n"
        contents.append(stream.encode("latin-1"))

    objects: dict[int, bytes] = {}
    objects[1] = b"<< /Type /Catalog /Pages 2 0 R >>"
    objects[3] = b"<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>"
    kids = []
    for page in range(pages):
        page_number = 4 + 2 * page
        content_number = 5 + 2 * page
        kids.append(f"{page_number} 0 R")
        objects[page_number] = (
            f"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] "
            f"/Resources << /Font << /F1 3 0 R >> >> /Contents {content_number} 0 R >>"
        ).encode("latin-1")
        body = contents[page]
        objects[content_number] = b"<< /Length " + str(len(body)).encode() + b" >>\nstream\n" + body + b"endstream"
    objects[2] = f"<< /Type /Pages /Kids [{' '.join(kids)}] /Count {pages} >>".encode("latin-1")

    out = bytearray(b"%PDF-1.4\n")
    offsets: dict[int, int] = {}
    for number in sorted(objects):
        offsets[number] = len(out)
        out += f"{number} 0 obj\n".encode() + objects[number] + b"\nendobj\n"
    xref_at = len(out)
    highest = max(objects)
    out += f"xref\n0 {highest + 1}\n".encode()
    out += b"0000000000 65535 f \n"
    for number in range(1, highest + 1):
        out += f"{offsets.get(number, 0):010d} 00000 n \n".encode()
    out += (f"trailer\n<< /Size {highest + 1} /Root 1 0 R >>\nstartxref\n{xref_at}\n%%EOF\n").encode()
    with open(path, "wb") as handle:
        handle.write(out)
    result = describe(path, pages * rows_per_page, 4, 48, note)
    result["pages"] = pages
    return result


def describe(path: str, rows: int, columns: int, description_length: int, note: str) -> dict:
    with open(path, "rb") as handle:
        payload = handle.read()
    return {
        "name": os.path.basename(path),
        "bytes": len(payload),
        "rows": rows,
        "columns": columns,
        "description_field_length": description_length,
        "sha256": hashlib.sha256(payload).hexdigest(),
        "purpose": note,
    }


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--out", default="fixtures/import-profile")
    parser.add_argument("--seed", type=int, default=214)
    parser.add_argument("--skip-large", action="store_true",
                        help="skip the 5 MB and 20 MB files, for a quick run")
    arguments = parser.parse_args()
    directory = arguments.out
    os.makedirs(directory, exist_ok=True)
    seed = arguments.seed
    entries: list[dict] = []

    for rows in (1000, 5000, 20000, 50000):
        entries.append(write_csv(os.path.join(directory, f"rows_{rows}.csv"), rows, 4, 64, seed,
                                 f"{rows} rows, four columns"))
    for columns in (4, 12, 40):
        entries.append(write_csv(os.path.join(directory, f"cols_{columns}.csv"), 5000, columns, 64,
                                 seed + columns, f"5000 rows, {columns} columns"))
    for length in (64, 256, 1024):
        entries.append(write_csv(os.path.join(directory, f"field_{length}.csv"), 5000, 4, length,
                                 seed + length, f"5000 rows, description field of {length} characters"))
    sizes = [(100 * 1024, "100 KB"), (1024 * 1024, "1 MB")]
    if not arguments.skip_large:
        sizes += [(5 * 1024 * 1024, "5 MB"), (20 * 1024 * 1024, "20 MB")]
    for target, label in sizes:
        entries.append(write_csv_by_size(os.path.join(directory, f"size_{label.replace(' ', '')}.csv"),
                                         target, 4, seed + target, f"file of {label}"))
    entries.append(write_repeated_rows(os.path.join(directory, "repeated_rows.csv"), 5000, seed + 9,
                                       "5000 rows where every tenth repeats the previous row"))
    entries.extend(write_malformed(directory))
    for pages in (1, 5, 20, 50):
        entries.append(write_pdf(os.path.join(directory, f"text_{pages}p.pdf"), pages, seed + pages,
                                 f"text PDF of {pages} pages, {pages * 40} rows"))

    manifest = {
        "generator": "generate-import-fixtures.py",
        "seed": seed,
        "synthetic": True,
        "note": "Generated data only. No real statement, personal data or derived value is present.",
        "fixtures": entries,
    }
    manifest_path = os.path.join(directory, "manifest.json")
    with open(manifest_path, "w", encoding="utf-8") as handle:
        json.dump(manifest, handle, indent=2, sort_keys=True)
        handle.write("\n")

    total = sum(entry["bytes"] for entry in entries)
    print(f"{len(entries)} fixtures, {total / (1024 * 1024):.1f} MB total, manifest at {manifest_path}")
    print(f"{'name':28} {'bytes':>10} {'rows':>7} {'cols':>5}  purpose")
    for entry in entries:
        print(f"{entry['name']:28} {entry['bytes']:>10} {entry['rows']:>7} {entry['columns']:>5}  "
              f"{entry['purpose']}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
