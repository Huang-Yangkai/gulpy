import Foundation
import Observation

/// The bits of text and the links the slimes have been fed, the latest first, to be copied again. All
/// slimes remember the same ones. They are only ever kept in this one file on this Mac.
@MainActor
@Observable
final class Keepsakes {
    struct Item: Codable, Identifiable, Equatable {
        let id: UUID
        let text: String
        /// What the page of a link is called, if that was said.
        let title: String?
    }

    static let limit = 20
    /// More than this is a document rather than a note.
    static let longest = 100_000

    private(set) var items: [Item] = []
    @ObservationIgnored private let file: URL?

    init(file: URL? = nil) {
        self.file = file
        if let file, let data = try? Data(contentsOf: file) {
            items = (try? JSONDecoder().decode([Item].self, from: data)) ?? []
        }
    }

    /// Remembers it; one that is known already moves to the front. `false` if it is empty or too long.
    @discardableResult
    func add(_ text: String, title: String? = nil) -> Bool {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, text.count <= Self.longest else { return false }
        items.removeAll { $0.text == text }
        items.insert(Item(id: UUID(), text: text, title: title), at: 0)
        items = Array(items.prefix(Self.limit))
        save()
        return true
    }

    static func isLink(_ text: String) -> Bool {
        URL(string: text)?.scheme.map { ["http", "https"].contains($0.lowercased()) } ?? false
    }

    func forgetAll() {
        items = []
        save()
    }

    private func save() {
        guard let file else { return }
        if items.isEmpty {
            try? FileManager.default.removeItem(at: file)
        } else if let data = try? JSONEncoder().encode(items) {
            try? data.write(to: file, options: .atomic)
            // For the user's eyes only.
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        }
    }
}
