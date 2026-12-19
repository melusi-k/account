# Schema version policy

A version is frozen the moment it stops being current, and no version may list live classes once it
is not current.

## Why

A version's schema hash is computed from the entities it lists. A version that lists the live model
classes keeps the same hash only until one of those classes gains, loses or changes a property. The
moment it does, the version's hash changes, and a store written by the build that shipped that
version matches nothing in the migration plan. SwiftData then refuses to open the store: the user's
data is intact and unreachable.

That is not hypothetical. The v0.2.707 build refused to open a store written by v0.2.594 for exactly
this reason: version 4 as that build computed it no longer matched the store's recorded hash, because
the version listed the live `TransactionRecord`. It happened again on a real phone: v0.2.1139 could
not open a store written by v0.2.1123, because version 10 still listed the live `TransactionRecord`
when version 11 added three defaulted fields to it (issue #280).

## What a frozen version is

Every entity a non-current version lists is a copy, nested in the version's own `enum`, that keeps
the entity's simple name and the exact properties it had when the version shipped:

```swift
enum AccountSchemaV3: VersionedSchema {
    static var models: [any PersistentModel.Type] {
        [TransactionRecord.self, CategoryRecord.self, /* … */]
    }

    @Model final class TransactionRecord { /* the shipped shape, and nothing newer */ }
}
```

Every version other than the current one names frozen copies this way, not just the newest frozen
one. Versions 1 through 10 all do: where a version has no copy of its own for an entity, it
names the copy held by the version that froze it, and a version that needs a different shape of that
entity keeps its own copy (version 3 and version 5 each hold their own `TransactionRecord`, because
its shape changed after each of them shipped).

The copies are never edited. A property added to the live class belongs to the version being created
now, never to one that has already shipped. No model in this repository has a relationship or an
`@Transient` property, so a copy of its stored properties is the whole entity; if one is ever added,
the copy has to carry that too.

`AccountCurrentSchema` always names the newest version. Only that version lists the live classes, and
a new version is added when the record set changes, not for a field alone: two versions with the same
record set share a checksum, and SwiftData refuses a plan whose stages share one.

## How it is proven

- The guard: `Tests/AccountTests/SchemaExpectations.swift` holds
  `expectEveryShippedSchemaIsFrozen()`, which walks every version except the current one and fails if
  any of them lists a live model type. `expectTheCurrentSchema()` calls it, so every schema test
  asserts it and a version cannot ship unfrozen.
- `Tests/AccountTests/FrozenVersionThreeSchemaHashTests.swift` records the hashes a v0.2.594 store
  carries, so a change to the frozen version 3 entities fails a test instead of a user's launch.
- `Tests/AccountTests/FrozenVersionSixSchemaHashTests.swift` does the same for the sixteen entities a
  v0.2.708 store carries.
- `Tests/AccountTests/FrozenVersionFiveSchemaHashTests.swift` pins version 5, which no published build
  shipped: fourteen of its entities are version 6's copies and are checked against that store's
  values, and its own transaction record is pinned by shape.
- `FrozenVersionSevenSchemaHashTests.swift`, `FrozenVersionEightSchemaHashTests.swift` and
  `FrozenVersionNineSchemaHashTests.swift` pin versions 7, 8 and 9, none of which a published build
  shipped. Their values are this branch's own, recorded once and held, and each file says so: a
  self-recorded hash is never read as evidence that a store in the wild opens.
- `Tests/AccountTests/ShippedV10StoreOpensTests.swift` is the strongest form this proof takes. The
  v0.2.1123 build shipped version 10, so `Tests/Fixtures/v10-store/default.store` is written by that
  tag's own code through the `v10 store fixture` workflow. The test opens it through the current plan,
  checks the published rows survive with their values, checks that a version 10 store written today
  records exactly the hashes the shipped store records, and checks the frozen version 10 transaction
  record has its nineteen shipped properties and none of the three version 11 added.
- `Tests/AccountTests/ShippedStoreOpensTests.swift` opens a store written by the published v0.2.594
  build through the current plan, which is the failure this policy exists to prevent.
- The `v3 store fixture` and `v10 store fixture` workflows write those stores with the tag's own code,
  never with this branch's, so a fixture cannot agree with a wrong schema by construction.

## Adding a version

1. Freeze the version that is about to stop being current: replace every live class it lists with a
   nested copy of that class as it stands at the commit that freezes it, and point every older
   version at the copies it needs rather than at live classes.
2. Add the new version, listing the live classes, and move `AccountCurrentSchema` to it.
3. Add the migration stage, lightweight when the change is additive.
4. Record the frozen hashes in a test. Where the version has a published build, the values come from
   that build's own store, written by the tag's code through the fixture workflow, never from this
   branch. Where the version has no published build, the values are what this branch's frozen
   definitions compute, recorded once and then held: they prove nothing about a store in the wild and
   they still lock the copies against a later edit, which is the failure the test exists to catch. A
   version with no shipped build is named as such in its test, so nobody reads a self-recorded hash as
   evidence that a real store opens.
