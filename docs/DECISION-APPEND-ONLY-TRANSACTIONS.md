# Decision: transactions are append-only entries

**Decided:** 18 December 2026, by the owner.
**Applies to:** the transaction record, the production import writer, and any later CloudKit or
household work.
**Status:** decided. It does not change the CSV preview or the sample-only writer that has shipped.

## The decision

A transaction is an append-only entry. A balance is derived from the entries, never held as a field
that an edit rewrites. A mistake is corrected by recording a reversing entry, not by changing or
deleting the entry that was wrong.

## Why

Two reasons, both about the record staying honest once it is shared:

- An append-only record merges cleanly across devices. Two devices adding entries produce a union,
  and every entry keeps the identity it was created with. Editable rows conflict the moment two
  devices touch the same transaction, and the resolution is a judgement the record cannot make.
- It keeps an honest history. What was recorded stays visible next to what corrected it, so a balance
  can be explained by the entries that produced it rather than by whoever last edited a row.

## What it constrains

- The production import writer adds entries. It never mutates or deletes history: an import that
  would change an existing movement is refused, or recorded as its own new entry, and never applied
  as an edit. The pull request that turns the real write path on must say so.
- Balances stay derived. Nothing may cache a balance that a later change could desynchronise.
- A correction is an entry of its own, with its date, its reason and a link to the entry it reverses.

## Where this meets the current implementation

`docs/BL-05-HISTORY-AND-AMENDMENT-FLOW.md` describes field-level amendment of a movement with a
before-and-after audit row, and that is what the app does today. This decision governs the
transaction record and all new work from here. Reconciling the two, if the amendment model is to
change, is its own decision with its own migration; this note does not silently rewrite an accepted
contract.
