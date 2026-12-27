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

    /// The same read, named, so a UI test can arm it and drive the failed state (#393).
    ///
    /// The name is only ever read by `StoreReadFault`, which does nothing unless the launch
    /// arguments ask for that name. A normal launch behaves exactly as the plain overload.
    static func load<Value>(_ label: String, _ read: () throws -> Value) -> LoadState<Value> {
        if StoreReadFault.isArmed(label) { return .failed(StoreReadFault.reason) }
        return load(read)
    }
}

/// A read a UI test has asked to fail, so the "could not load" state can be seen on a screen and
/// not only asserted in a unit test (#393).
///
/// Inert unless the launch arguments carry `-uiTestFailRead <label>`, the same `-key value` shape as
/// the app's other `-uiTest…` switches. The reason says a test armed it, so a screenshot of this
/// state can never be mistaken for a real store failure.
enum StoreReadFault {
    static let defaultsKey = "uiTestFailRead"

    /// The one read a test has armed, or nil for a normal launch.
    static var armedLabel: String? {
        UserDefaults.standard.string(forKey: defaultsKey)
    }

    static func isArmed(_ label: String) -> Bool {
        armedLabel == label
    }

    static let reason = "The store could not be read. This failure was armed by a UI test."
}
