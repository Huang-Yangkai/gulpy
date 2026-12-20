import Foundation

/// A `UserDefaults` that only lives in memory, so tests never touch the user's real settings.
final class MemoryDefaults: UserDefaults, @unchecked Sendable {
    private var values: [String: Any] = [:]

    override func object(forKey defaultName: String) -> Any? { values[defaultName] }

    override func set(_ value: Any?, forKey defaultName: String) { values[defaultName] = value }

    override func removeObject(forKey defaultName: String) { values[defaultName] = nil }
}
