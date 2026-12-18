import Foundation

// FIN-17: the schema climb, and the restore of a version 10 backup into a version 11 store, are proved
// in SchemaClimbAndRestoreTests on the change that adds version 11. A climb to a version cannot be
// asserted on a branch where that version does not exist yet, so this file carries only that note.
