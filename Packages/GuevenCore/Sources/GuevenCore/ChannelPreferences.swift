import Foundation

/// Einfache Ablage eines Textwerts (iOS: UserDefaults).
public protocol StringValueStore: Sendable {
    func string(_ key: String) -> String?
    func setString(_ value: String, for key: String)
}

public final class InMemoryStringStore: StringValueStore, @unchecked Sendable {
    private let lock = NSLock(); private var values: [String: String] = [:]
    public init() {}
    public func string(_ key: String) -> String? { lock.withLock { values[key] } }
    public func setString(_ value: String, for key: String) { lock.withLock { values[key] = value } }
}
