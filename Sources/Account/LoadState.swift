import Foundation

/// What a screen knows about a read from the store.
///
/// A read that fails is not an empty month. `loaded` carries what the store returned, including an
/// empty list, and `failed` carries the reason, so a screen can tell "there is nothing here" from
/// "we could not read what is here" and say which one it is (#393).
///
/// Nothing here decides what to show. It keeps the two apart so a view cannot confuse them, and it
/// is shared with the watch target so both surfaces use the same vocabulary.
enum LoadState<Value> {
    case loaded(Value)
    case failed(String)

    /// What the store returned, or nil when the read failed. Never an invented empty value.
    var value: Value? {
        guard case .loaded(let value) = self else { return nil }
        return value
    }

    /// Why the read failed, or nil when it succeeded.
    var failure: String? {
        guard case .failed(let reason) = self else { return nil }
        return reason
    }
}

/// The one place a store read becomes a `LoadState`.
///
/// Screens read through here instead of writing `(try? something) ?? []`: that shape turns a failed
/// read into an empty list, which looks exactly like a period with nothing in it. A read that throws
/// comes back as `failed` with its reason, and the screen shows that instead.
enum StoreRead {
    static func load<Value>(_ read: () throws -> Value) -> LoadState<Value> {
        do {
            return .loaded(try read())
        } catch {
            return .failed(error.localizedDescription)
        }
    }
}
