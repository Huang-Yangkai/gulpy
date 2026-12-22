import Foundation
import Observation

/// Files the slimes were handed to hold on to, to be pulled out again somewhere else. What is let go
/// over a slime in one go is one bundle, and comes out in one go.
///
/// The files stay where they are: only where to find them is noted down, so nothing can get lost with
/// the app. What becomes of them is up to whatever they are dropped on, as if they came out of the Finder.
@MainActor
@Observable
final class Pocket {
    struct Bundle: Codable, Identifiable, Equatable {
        struct File: Codable, Equatable {
            let path: String
            /// Finds it even after it was moved or renamed.
            let bookmark: Data?
            let isFolder: Bool
        }
        let id: UUID
        /// The slime that holds it.
        let owner: String
        let files: [File]

        var name: String {
            let first = (files.first?.path as NSString?)?.lastPathComponent ?? ""
            return files.count > 1 ? "\(PetSpeech.short(first)) 等 \(files.count) 个" : first
        }
    }

    private(set) var bundles: [Bundle] = []
    @ObservationIgnored private let store: URL?

    init(store: URL? = nil) {
        self.store = store
        if let store, let data = try? Data(contentsOf: store) {
            bundles = (try? JSONDecoder().decode([Bundle].self, from: data)) ?? []
        }
    }

    func bundles(of owner: String) -> [Bundle] { bundles.filter { $0.owner == owner } }

    func holds(_ file: URL, for owner: String) -> Bool {
        bundles(of: owner).contains { $0.files.contains { $0.path == file.standardizedFileURL.path } }
    }

    @discardableResult
    func take(_ files: [URL], for owner: String) -> Bundle? {
        guard !files.isEmpty else { return nil }
        let bundle = Bundle(id: UUID(), owner: owner, files: files.map(\.standardizedFileURL).map {
            .init(path: $0.path, bookmark: try? $0.bookmarkData(), isFolder: Stomach.isFolder($0))
        })
        bundles.append(bundle)
        save()
        return bundle
    }

    /// Where the files of a bundle are by now, without those that are gone or in the Trash.
    func files(in id: UUID) -> [URL] {
        bundles.first { $0.id == id }?.files.compactMap(Self.find) ?? []
    }

    private static func find(_ file: Bundle.File) -> URL? {
        var isStale = false
        let moved = file.bookmark.flatMap {
            try? URL(resolvingBookmarkData: $0, options: [.withoutUI, .withoutMounting], bookmarkDataIsStale: &isStale)
        }
        return [moved, URL(fileURLWithPath: file.path)].compactMap { $0 }.first {
            FileManager.default.fileExists(atPath: $0.path) && !$0.pathComponents.contains(".Trash") && !$0.pathComponents.contains(".Trashes")
        }
    }

    /// Holds on to them no longer. The files themselves are not touched.
    func letGo(_ ids: [UUID]) {
        guard bundles.contains(where: { ids.contains($0.id) }) else { return }
        bundles.removeAll { ids.contains($0.id) }
        save()
    }

    private func save() {
        guard let store else { return }
        if bundles.isEmpty {
            try? FileManager.default.removeItem(at: store)
        } else if let data = try? JSONEncoder().encode(bundles) {
            try? data.write(to: store, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: store.path)
        }
    }
}
