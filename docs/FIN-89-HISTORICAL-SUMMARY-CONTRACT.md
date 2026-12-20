# #89 historical summaries: metric contract

**Status:** Stage 0 contract for slice 1. No schema change. Written before any code, because the
issue's first acceptance criterion is that every metric has a documented definition and a calculation
example.

**Scope of this document:** the metrics slice 1 may state from frozen history, the rules that keep a
comparison honest, and the metrics this slice deliberately cannot state and why.

## 1. The source, and why it is the source

Every metric here reads **completed account snapshots**, and only the latest completed version of
each period lineage. A completed period is the app's immutable record: a later amendment creates a new
version, and the earlier one stays as it was. Counting the latest version once is what stops an
amended period being counted twice.

Nothing here reads the live register to describe a past period. The register can be corrected, and a
figure recomputed from it today would not be the figure that period was completed with. A comparison
between two periods that were measured different ways is worse than no comparison.

What a snapshot holds, per commitment entry: the commitment's name, its category **as recorded at
completion**, the amount and currency, the answer (kept, partly kept, not kept), the eligible
occurrence dates, a note, and, where a conversion was recorded at the time, a converted amount with
its evidence. It also holds a total summary blob.

What a snapshot does **not** hold: the period's income total, its expense total, or its allocations.
That absence is why slice 1 is about commitments, and why the money side waits for the owner's
decision on freezing those totals into the snapshot from the next completed period onward.

## 2. Metrics

Each metric states its definition, its denominator where it has one, and a worked example. The
examples use the same shape the tests use.

### M1. Completed periods recorded

**Definition.** The number of period lineages that have at least one completed version.

**Example.** Three lineages have completed versions (October, November, December), so M1 is 3. The
screen uses it as the honest denominator for "how much history there is": it says "3 periods recorded"
rather than implying a longer record.

### M2. Answers in a period

**Definition.** The entries of that period's latest completed version, counted by answer.

**Denominator.** The number of entries in that same version. It is stated beside the counts, so
"4 kept, 1 partly kept, 1 not kept" always reads against "6 answered".

**Example.** A December version holds six entries: four kept, one partly kept, one not kept. M2 is
{kept: 4, partlyKept: 1, notKept: 1} over a denominator of 6.

**What it is not.** It is not a rate, a score or a percentage. Four of six is stated as two counts and
nothing is divided.

### M3. Committed amount in a period, per currency

**Definition.** The sum of the amounts of that period's entries **in one currency**, taken from the
latest completed version of that period.

**Exclusions, stated not hidden.** An entry with no amount cannot be added. Such an entry is left out
of the sum and counted separately: "1 entry without an amount". The sum is never padded with a zero
for it.

**Example.** December holds three ZAR entries of 9500, 1200 and 450, and one entry with no amount. M3
for ZAR is 11 150, stated with "1 entry without an amount". A second currency, if present, is a
separate row and is never added to the first.

### M4. Committed amount by category in a period, per currency

**Definition.** M3 grouped by the category label recorded in the snapshot at completion.

**Why the frozen label.** Categories get renamed and re-grouped. The historical figure belongs to the
name the period was completed under, so the row says what it said then. A category that no longer
exists still gets its row.

**Example.** December ZAR: Housing 9500, Groceries 1200, Transport 450. The three rows sum to M3's
11 150, and a test asserts that they do.

### M5. Comparison of two periods

**Definition.** Two periods' figures, stated side by side, only when they are comparable.

**Comparability rules.**

- Same currency set. A period holding ZAR and one holding ZAR and USD are not like-for-like, and each
  is shown with its own figures and a sentence saying so.
- Same metric. M3 is compared with M3, never with M4's category row.
- Adjacent periods only. The comparison is between a period and the one immediately before it in the
  lineage order, never a hand-picked pair.

**Example.** November ZAR committed 10 000; December ZAR committed 11 150. The comparison states both
figures and the difference, 1 150, in ZAR. It does not state a percentage, and it does not say whether
the change was good.

### M6. Change between two comparable periods

**Definition.** The difference between two comparable periods' figures for the same metric, in the
metric's own currency.

**Example.** 11 150 − 10 000 = 1 150 ZAR, stated as "1 150 more than November". Nothing is divided,
nothing is graded.

## 3. Rules that apply to every metric

1. **Frozen source.** Only completed snapshots, latest version per lineage, counted once.
2. **No recomputation of the past.** The live register never describes a period that was completed.
3. **No cross-currency arithmetic.** Currencies are separate rows. A converted figure appears only
   where the snapshot recorded the conversion, and the rate basis is named from the recorded evidence.
4. **Unavailable is not zero.** A figure that cannot be read is stated as unavailable with its reason.
   Zero is only ever a real zero.
5. **A gap is a gap.** A period with no completed version is a missing row, stated as not recorded.
   No interpolation, no connecting line, no "average so far".
6. **Facts and changes only.** No recommended action, no judgement, no score, streak, badge, ring or
   ranking. Tests assert the absence of judgement wording the same way #88's do.
7. **Every metric reconciles.** A metric's test computes its expected value directly from the snapshot
   records it reads, so a metric that drifts from its source fails rather than looking plausible.

## 4. What slice 1 cannot state, and why

- **Income and expense totals for past periods.** Not in the snapshot. Stating them today would mean
  reading the live register, which is the recomputation rule 2 forbids.
- **Allocation summaries for past periods.** Same reason.
- **Anything across currencies.** Without a recorded conversion there is no honest single figure, and
  the app does not invent a rate for money a person recorded by hand.

The screen says these plainly rather than leaving an empty space where a number would go, so nobody
reads silence as zero.

Slice 2, freezing income, expense and allocation totals into the snapshot from the next completed
period, is gated on the owner's decision. It is a schema change and it is not started.
