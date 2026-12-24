import Foundation

/// The file protection the app's own data is written with (#383).
///
/// Until-first-unlock is the level the app can live with. The store is opened at launch and the
/// snapshot is written from the app and read by the widget and the Watch, and both can run after a
/// person has unlocked the phone once since boot. Complete protection would make the store
/// unreadable to a launch that happens before that first unlock, which is a crash rather than a
/// privacy gain. Everything here is best effort: a file system that does not carry the attribute
/// (a simulator before its first unlock, a Mac) must not stop the app opening its own store.
enum DataProtection {
    static let level: FileProtectionType = .completeUntilFirstUserAuthentication

    /// How the app writes a file that holds names: the same class, carried by the write itself so
    /// the bytes are protected as they are written rather than in a pass afterwards.
    static let writeOptions: Data.WritingOptions = [.atomic, .completeFileProtectionUntilFirstUserAuthentication]

    /// Applies the level to an item that exists.
    static func protect(_ url: URL, fileManager: FileManager = .default) {
        try? fileManager.setAttributes([.protectionKey: level], ofItemAtPath: url.path)
    }

    /// The directory SwiftData creates the app's store in, protected before the store is opened.
    ///
    /// On a fresh install this directory does not exist yet, and a directory created first and
    /// protected a moment later leaves exactly the window this issue is about. So it is created
    /// with the attribute in the same call, which applies it to the directory as it is made; iOS
    /// then gives every file created inside it the directory's class, which is how the store itself
    /// is protected from its first byte rather than from the first pass afterwards. The second call
    /// covers the ordinary case where the directory already exists and only needs the attribute.
    static func protectApplicationSupport(fileManager: FileManager = .default) {
        let url = URL.applicationSupportDirectory
        try? fileManager.createDirectory(
            at: url,
            withIntermediateDirectories: true,
            attributes: [.protectionKey: level]
        )
        protect(url, fileManager: fileManager)
    }

    /// The files SwiftData wrote, once they exist: the store and its write-ahead sidecars.
    static func protectStoreFiles(at directory: URL = URL.applicationSupportDirectory, fileManager: FileManager = .default) {
        let names = (try? fileManager.contentsOfDirectory(atPath: directory.path)) ?? []
        for name in names where name.hasSuffix(".store") || name.hasSuffix(".store-wal") || name.hasSuffix(".store-shm") {
            protect(directory.appendingPathComponent(name), fileManager: fileManager)
        }
    }
}
