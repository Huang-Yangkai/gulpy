import Foundation

/// Tells when something new has arrived in a folder, complete: not while it is still being written.
/// What was there when it started, it takes no notice of.
///
/// All of it runs on a queue of its own: the first look at the user's downloads has the system ask
/// whether the app may, and waits for the answer.
final class DownloadWatcher: @unchecked Sendable {
    let folder: URL
    /// Called on the main thread: what has arrived, and whether the folder could be looked into.
    private let onArrival: @MainActor ([URL]) -> Void
    private let onAccess: @MainActor (Bool) -> Void

    private let queue = DispatchQueue(label: "desktoppet.downloads", qos: .utility)
    private var source: DispatchSourceFileSystemObject?
    private var nextLook: DispatchWorkItem?
    /// Files that are no news, told apart by their number on the disk, which stays the same when they
    /// are renamed or moved away and back.
    private var known: Set<UInt64> = []
    /// The names there were at the last look. An app that saves a file often puts a new one in its place.
    private var names: Set<String> = []
    /// New ones, as they were at the last look: one that has not changed since is complete.
    private var waiting: [UInt64: State] = [:]
    private var overlooksUntil = Date.distantPast

    private struct State: Equatable {
        let size: Int64
        let seconds: Int
        let nanoseconds: Int
    }

    /// After something has happened in the folder, and between two looks at a file that is being written.
    static let settling: TimeInterval = 0.6
    static let patience: TimeInterval = 1.5

    init(folder: URL, onArrival: @escaping @MainActor ([URL]) -> Void, onAccess: @escaping @MainActor (Bool) -> Void = { _ in }) {
        self.folder = folder
        self.onArrival = onArrival
        self.onAccess = onAccess
    }

    func start() {
        queue.async { [self] in
            guard source == nil else { return }
            guard let entries = list() else { return tellAccess(false) }
            for (name, info) in entries where !Self.isUnfinished(name) {
                known.insert(info.st_ino)
                names.insert(name)
            }
            let file = open(folder.path, O_EVTONLY)
            guard file >= 0 else { return tellAccess(false) }
            let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: file, eventMask: .write, queue: queue)
            source.setEventHandler { [weak self] in self?.look(after: Self.settling) }
            source.setCancelHandler { close(file) }
            source.resume()
            self.source = source
            tellAccess(true)
        }
    }

    func stop() {
        queue.async { [self] in
            source?.cancel()
            source = nil
            nextLook?.cancel()
            waiting = [:]
        }
    }

    /// These are the pet's own doing, and no news.
    func overlook(_ files: [URL]) {
        queue.async { [self] in
            for file in files { Self.info(of: file.path).map { _ = known.insert($0.st_ino) } }
        }
    }

    /// Whatever turns up in the next few seconds is the pet's own doing.
    func overlook(for seconds: TimeInterval) {
        queue.async { [self] in overlooksUntil = Date().addingTimeInterval(seconds) }
    }

    private func tellAccess(_ worked: Bool) {
        let tell = onAccess
        DispatchQueue.main.async { MainActor.assumeIsolated { tell(worked) } }
    }

    private func look(after delay: TimeInterval) {
        nextLook?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.look() }
        nextLook = work
        queue.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func look() {
        guard source != nil, let entries = list() else { return }
        var arrived: [URL] = [], still: [UInt64: State] = [:], present: Set<String> = [], isBeingWritten = false
        let overlooks = Date() < overlooksUntil
        for (name, info) in entries where !Self.isUnfinished(name) {
            let number = info.st_ino, url = folder.appendingPathComponent(name)
            if known.contains(number) || names.contains(name) || overlooks || !Self.isDownload(url, info) {
                known.insert(number)
                present.insert(name)
                continue
            }
            let state = State(size: info.st_size, seconds: info.st_mtimespec.tv_sec, nanoseconds: info.st_mtimespec.tv_nsec)
            // Some browsers keep the place with an empty file until the real one is there.
            if state.size > 0, waiting[number] == state {
                known.insert(number)
                present.insert(name)
                arrived.append(url)
            } else {
                still[number] = state
                // That an empty one is replaced shows in the folder by itself.
                if state.size > 0 { isBeingWritten = true }
            }
        }
        waiting = still
        names = present
        if isBeingWritten { look(after: Self.patience) }
        guard !arrived.isEmpty else { return }
        let tell = onArrival, news = arrived.sorted { $0.lastPathComponent < $1.lastPathComponent }
        DispatchQueue.main.async { MainActor.assumeIsolated { tell(news) } }
    }

    private func list() -> [(String, stat)]? {
        guard let found = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { return nil }
        return found.compactMap { name in Self.info(of: folder.path + "/" + name).map { (name, $0) } }
    }

    private static func info(of path: String) -> stat? {
        var info = stat()
        return lstat(path, &info) == 0 ? info : nil
    }

    /// What browsers call a file they are still working on; and hidden ones.
    static func isUnfinished(_ name: String) -> Bool {
        let endings = [".crdownload", ".download", ".part", ".partial", ".opdownload", ".tmp", ".temp", ".aria2", ".xltd", ".td", ".downloading", ".!ut", ".bc!"]
        let lower = name.lowercased()
        return name.hasPrefix(".") || endings.contains { lower.hasSuffix($0) }
    }

    /// A folder is only a download if it is marked as coming from elsewhere: otherwise the user has
    /// just made it. Links are never.
    private static func isDownload(_ url: URL, _ info: stat) -> Bool {
        switch info.st_mode & S_IFMT {
        case S_IFREG: return true
        case S_IFDIR: return getxattr(url.path, "com.apple.quarantine", nil, 0, 0, XATTR_NOFOLLOW) >= 0
        default: return false
        }
    }
}

/// Files that have arrived and that nobody has decided about yet.
struct NewArrivals {
    private var items: [(url: URL, since: Date, asked: Int)] = []
    /// After this long it is old news.
    static let lasts: TimeInterval = 600
    /// Interrupted this often, it does not ask again.
    static let asks = 3

    var isEmpty: Bool { items.isEmpty }

    mutating func add(_ urls: [URL], at now: Date = Date()) {
        for url in urls where !items.contains(where: { $0.url == url }) { items.append((url, now, 0)) }
    }

    /// Those to be asked about now, all at once. They stay until they are settled.
    mutating func next(at now: Date = Date()) -> [URL] {
        items.removeAll {
            now.timeIntervalSince($0.since) > Self.lasts || $0.asked >= Self.asks || !FileManager.default.fileExists(atPath: $0.url.path)
        }
        for index in items.indices { items[index].asked += 1 }
        return items.map(\.url)
    }

    mutating func settle(_ urls: [URL]) { items.removeAll { urls.contains($0.url) } }
    mutating func forgetAll() { items = [] }
}
