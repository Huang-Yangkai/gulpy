import Foundation

/// The files the pet has eaten and is still digesting.
///
/// A file it eats is gone from where it was at once: it is kept in a folder of the pet's own until it
/// is digested, and then goes to the Trash. Until then the pet can be made to spit it out, which puts
/// it back where it was. Nothing is ever deleted or replaced.
///
/// Digesting is for getting rid of things, to leave time to think better of it. Files that are to go
/// to a folder are not kept: they are sent there at once (`send`).
///
/// No file is lost if the app stops, whenever that is. Each has a folder with a note saying where it
/// came from, written before the file is moved, and moving it is a single step: it is either in the
/// one place or in the other. The next launch goes on from there (`resume`).
///
/// A file on another disk, or one that iCloud has yet to download, would have to be copied to be
/// kept. It stays where it is until it is digested, and is then only moved if it was left alone.
@MainActor
final class Stomach {
    /// Where the files it is given go.
    enum Destination: Equatable, Sendable {
        case trash
        /// Moved there, or only a copy of them.
        case folder(URL, copying: Bool = false)
    }

    struct Meal: Identifiable, Equatable, Sendable {
        let id: UUID
        /// Where it was when it was eaten.
        let url: URL
        /// Where it is kept meanwhile; `nil` if it was left where it was.
        fileprivate(set) var held: URL?
        let eatenAt: Date
        let duration: TimeInterval
        fileprivate let fingerprint: Fingerprint

        var name: String { url.lastPathComponent }
        /// Where it is now.
        var current: URL { held ?? url }
        func remaining(at now: Date) -> TimeInterval { max(eatenAt.addingTimeInterval(duration).timeIntervalSince(now), 0) }
    }

    enum Refusal: Error, Equatable {
        /// There is no room left.
        case full
        case alreadyEaten
        /// Something that should not go to the Trash: the home folder, a disk, part of the system, this app.
        case precious
        /// It is not there, or is no file on this Mac.
        case missing
        /// The user may not move it away.
        case locked
        /// Files are to go to a folder, and there is none, or none any more.
        case noFolder
        /// It is in the folder it would go to already, or it is that folder, or holds it.
        case alreadyThere
        /// It is to read what is in it, and it is no picture.
        case noPicture
        /// It is to hold it, and does already.
        case alreadyHeld
        /// It holds as much as it can.
        case handsFull
    }

    enum Outcome: Equatable, Sendable {
        case digested(Meal)
        /// It was moved, replaced or worked on in the meantime, so it was left alone.
        case leftAlone(Meal)
        /// The system would not move it. It is back where it was, or else at this place.
        case failed(Meal, URL)
        /// Nor could it be put back: it is still kept, and tried again at the next launch.
        case stuck(Meal)

        var meal: Meal {
            switch self {
            case .digested(let meal), .leftAlone(let meal), .failed(let meal, _), .stuck(let meal): return meal
            }
        }
    }

    /// How many files fit in at once.
    static let capacity = 3
    /// How long a file takes to digest.
    static let digestionTime: TimeInterval = 600

    /// Where eaten files are kept. Without it, they are left where they are.
    private let root: URL?
    /// Whose stomach it is, where several keep their files in the same place; `nil` for the first slime's.
    private let owner: String?
    init(root: URL? = nil, owner: String? = nil) {
        self.root = root
        self.owner = owner
    }

    private(set) var meals: [Meal] = []
    var isEmpty: Bool { meals.isEmpty }
    /// Changed for trying it out (`--digest`) and by tests.
    var digestionTime = Stomach.digestionTime
    var destination = Destination.trash
    /// Moves a file to the Trash. Tests bring their own.
    var trash: @Sendable (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }

    /// Whether this very file is in here.
    func holds(_ url: URL) -> Bool {
        Fingerprint(of: url).map { print in meals.contains { $0.fingerprint.isSameItem(as: print) } } ?? false
    }

    /// Why the pet will not eat this, or `nil` if it will.
    func refusal(for url: URL) -> Refusal? {
        guard url.isFileURL, let print = Fingerprint(of: url) else { return .missing }
        if meals.contains(where: { $0.fingerprint.isSameItem(as: print) }) { return .alreadyEaten }
        if Self.isPrecious(url) { return .precious }
        var copying = false
        if case .folder(_, let only) = destination { copying = only }
        // What may not be taken away may still be copied.
        if !copying, Self.isLocked(url) { return .locked }
        if case .folder(let folder, _) = destination {
            guard Self.isFolder(folder) else { return .noFolder }
            let path = Self.canonicalPath(url), target = folder.resolvingSymlinksInPath().path
            if (path as NSString).deletingLastPathComponent == target || (target + "/").hasPrefix(path + "/") { return .alreadyThere }
            // Only on their way through, they take up no room.
            return nil
        }
        return meals.count >= Self.capacity ? .full : nil
    }

    func eat(_ url: URL, at now: Date = Date()) -> Result<Meal, Refusal> {
        if let refusal = refusal(for: url) { return .failure(refusal) }
        guard let print = Fingerprint(of: url) else { return .failure(.missing) }
        var meal = Meal(id: UUID(), url: url, held: nil, eatenAt: now, duration: digestionTime, fingerprint: print)
        if let root, Self.canBeHeld(url, print) {
            do {
                meal.held = try Self.take(meal, into: root, owner: owner)
            } catch POSIXError.EXDEV {
                // On another disk: it stays there.
            } catch {
                return .failure(.locked)
            }
        }
        meals.append(meal)
        return .success(meal)
    }

    /// Takes a file out again, back to where it was. Returns where that is, or `nil` if it could not
    /// be put anywhere, and is still in the stomach.
    func spitOut(_ id: UUID) -> (meal: Meal, place: URL)? {
        guard let index = meals.firstIndex(where: { $0.id == id }), let place = try? Self.putBack(meals[index]) else { return nil }
        return (meals.remove(at: index), place)
    }

    /// Moves files to a folder, one after the other, at once: on the same disk that is a single step.
    /// One that cannot be moved stays where it is. With `copying` all of them do, and copies go there.
    /// Returns where each, or its copy, has got to, `nil` for those that could not be sent.
    /// Done on another thread, as to another disk even moving means copying.
    func send(_ files: [URL], to folder: URL, copying: Bool = false) async -> [URL?] {
        await Task.detached(priority: .userInitiated) {
            files.map { try? copying ? Self.copy($0, into: folder) : Self.move($0, into: folder) }
        }.value
    }

    /// Finishes with whatever is digested by now: each such file goes to the Trash. That is done on
    /// another thread, as it can take a moment.
    func digest(at now: Date = Date()) async -> [Outcome] {
        let done = meals.filter { $0.remaining(at: now) <= 0 }
        guard !done.isEmpty else { return [] }
        meals.removeAll { meal in done.contains { $0.id == meal.id } }
        let trash = self.trash
        return await Task.detached(priority: .utility) {
            done.map { Self.finish($0, trash: trash) }
        }.value
    }

    private nonisolated static func finish(_ meal: Meal, trash: (URL) throws -> Void) -> Outcome {
        guard let print = Fingerprint(of: meal.current) else { return .leftAlone(meal) }
        // One that was left where it is may have been worked on since.
        if meal.held == nil, !print.isUnchanged(since: meal.fingerprint) { return .leftAlone(meal) }
        do {
            // From where it was, if possible, so that the Finder knows where to put it back to.
            if let held = meal.held, (try? rename(held, to: meal.url)) != nil {
                tidy(meal)
                do { try trash(meal.url) } catch { return .failed(meal, meal.url) }
            } else {
                try trash(meal.current)
            }
            tidy(meal)
            return .digested(meal)
        } catch {
            guard let place = try? putBack(meal) else { return .stuck(meal) }
            return .failed(meal, place)
        }
    }

    // MARK: - Keeping them

    /// What is noted down about a file that is kept.
    private struct Note: Codable {
        let path: String
        let eatenAt: Date
        let duration: TimeInterval
        let owner: String?
    }

    private nonisolated static func canBeHeld(_ url: URL, _ print: Fingerprint) -> Bool {
        // Not all here yet: moving it would have to wait for it to be downloaded.
        if print.isAbsent { return false }
        let values = try? url.resourceValues(forKeys: [.isUbiquitousItemKey])
        return !(print.isFolder && values?.isUbiquitousItem == true)
    }

    /// Notes where the file is from, then moves it into a folder of its own in `root`.
    private nonisolated static func take(_ meal: Meal, into root: URL, owner: String?) throws -> URL {
        let own = root.appendingPathComponent(meal.id.uuidString, isDirectory: true)
        let inner = own.appendingPathComponent("file", isDirectory: true)
        let held = inner.appendingPathComponent(meal.name)
        do {
            try FileManager.default.createDirectory(at: inner, withIntermediateDirectories: true)
            let note = Note(path: meal.url.path, eatenAt: meal.eatenAt, duration: meal.duration, owner: owner)
            try JSONEncoder().encode(note).write(to: own.appendingPathComponent("note.json"), options: .atomic)
            try rename(meal.url, to: held)
            return held
        } catch {
            tidy(own)
            throw error
        }
    }

    /// Back to where it was; to the desktop if that folder has gone. Never over something else.
    private nonisolated static func putBack(_ meal: Meal) throws -> URL {
        guard let held = meal.held else { return meal.url }
        var folder = meal.url.deletingLastPathComponent()
        if !isFolder(folder) { folder = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask)[0] }
        let place = try move(held, into: folder)
        tidy(meal)
        return place
    }

    /// Moves in a single step, and never over something else.
    private nonisolated static func rename(_ from: URL, to: URL) throws {
        guard renamex_np(from.path, to.path, UInt32(RENAME_EXCL)) == 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
    }

    private nonisolated static func tidy(_ meal: Meal) {
        if let held = meal.held { tidy(held.deletingLastPathComponent().deletingLastPathComponent()) }
    }

    /// Clears away what is left of a file's own folder. Nothing goes while there is anything in it:
    /// `rmdir` only ever removes an empty folder.
    private nonisolated static func tidy(_ own: URL) {
        let inner = own.appendingPathComponent("file")
        guard rmdir(inner.path) == 0 || errno == ENOENT else { return }
        unlink(own.appendingPathComponent("note.json").path)
        rmdir(own.path)
    }

    /// Goes on with what was in there when the app last stopped. Returns it. The first slime also
    /// takes on what belongs to none of the `others`, such as one that is no longer there.
    @discardableResult
    func resume(leaving others: Set<String> = []) -> [Meal] {
        guard let root, let folders = try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else { return [] }
        let known = Set(meals.map(\.id))
        for own in folders {
            guard let id = UUID(uuidString: own.lastPathComponent), !known.contains(id),
                  let data = try? Data(contentsOf: own.appendingPathComponent("note.json")),
                  let note = try? JSONDecoder().decode(Note.self, from: data),
                  note.owner == owner || (owner == nil && !others.contains(note.owner ?? "")) else { continue }
            let url = URL(fileURLWithPath: note.path)
            let held = own.appendingPathComponent("file").appendingPathComponent(url.lastPathComponent)
            guard let print = Fingerprint(of: held) else {
                // It had not been moved yet, or was finished with but for this.
                Self.tidy(own)
                continue
            }
            meals.append(Meal(id: id, url: url, held: held, eatenAt: note.eatenAt, duration: note.duration, fingerprint: print))
        }
        meals.sort { $0.eatenAt < $1.eatenAt }
        return meals
    }

    // MARK: - Moving

    /// Moves a file into a folder. One of the same name in there is never replaced: the newcomer is
    /// numbered instead, as the Finder does it.
    @discardableResult
    nonisolated static func move(_ url: URL, into folder: URL) throws -> URL {
        guard isFolder(folder) else { throw CocoaError(.fileNoSuchFile) }
        let isPlainFolder = isFolder(url) && url.pathExtension.isEmpty
        let ending = isPlainFolder ? "" : url.pathExtension
        let stem = ending.isEmpty ? url.lastPathComponent : url.deletingPathExtension().lastPathComponent
        for number in 1...999 {
            let name = (number == 1 ? stem : "\(stem) \(number)") + (ending.isEmpty ? "" : "." + ending)
            let target = folder.appendingPathComponent(name)
            // Looked at without following links: a broken one takes up its name as well.
            var info = stat()
            if lstat(target.path, &info) == 0 { continue }
            // Should something of that name turn up just now, this fails rather than replace it.
            try FileManager.default.moveItem(at: url, to: target)
            return target
        }
        throw CocoaError(.fileWriteFileExists)
    }

    /// Puts a copy of a file into a folder, named as `move` does it. It is made out of sight, on the
    /// same disk if possible, and only moved there once it is complete: nobody gets to see half a
    /// file, and none is left there should it not work out.
    @discardableResult
    nonisolated static func copy(_ url: URL, into folder: URL) throws -> URL {
        guard isFolder(folder) else { throw CocoaError(.fileNoSuchFile) }
        let manager = FileManager.default
        let work = try manager.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: folder, create: true)
        defer { try? manager.removeItem(at: work) }
        let copy = work.appendingPathComponent(url.lastPathComponent)
        try manager.copyItem(at: url, to: copy)
        // One that is locked, and a folder that may not be written to, cannot be moved, though it is
        // only a copy: it is opened up for as long as that takes.
        var info = stat()
        guard lstat(copy.path, &info) == 0 else { throw CocoaError(.fileNoSuchFile) }
        let flags = info.st_flags, mode = info.st_mode & 0o7777
        let isLocked = flags & UInt32(UF_IMMUTABLE | UF_APPEND) != 0
        let isShut = info.st_mode & S_IFMT == S_IFDIR && mode & S_IWUSR == 0
        if isLocked { lchflags(copy.path, flags & ~UInt32(UF_IMMUTABLE | UF_APPEND)) }
        if isShut { chmod(copy.path, mode | S_IWUSR) }
        let place = try move(copy, into: folder)
        if isShut { chmod(place.path, mode) }
        if isLocked { lchflags(place.path, flags) }
        return place
    }

    nonisolated static func isFolder(_ url: URL) -> Bool {
        var isFolder: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder) && isFolder.boolValue
    }

    // MARK: - What it leaves alone

    static func isPrecious(_ url: URL) -> Bool {
        let path = canonicalPath(url)
        func contains(_ outer: String, _ inner: String) -> Bool {
            outer == inner || inner.hasPrefix(outer == "/" ? "/" : outer + "/")
        }
        let manager = FileManager.default
        let home = canonicalPath(manager.homeDirectoryForCurrentUser)
        // Whatever holds the home folder or this app, those two included.
        if contains(path, home) || contains(path, canonicalPath(Bundle.main.bundleURL)) { return true }
        // The folders every home has, but not what is in them.
        let folders = ["Desktop", "Documents", "Downloads", "Library", "Movies", "Music", "Pictures", "Public", "Applications"]
        if folders.contains(where: { home + "/" + $0 == path }) { return true }
        // The insides of the system and of the user's library, and what is in the Trash already.
        for root in ["/System", "/Library", "/usr", "/bin", "/sbin", "/etc", "/private/etc", home + "/Library"] where contains(root, path) {
            // iCloud Drive's files are the user's own, though they are kept in the library.
            let cloud = home + "/Library/Mobile Documents/"
            return !(path.hasPrefix(cloud) && path.dropFirst(cloud.count).split(separator: "/").count > 1)
        }
        if url.pathComponents.contains(".Trash") || url.pathComponents.contains(".Trashes") { return true }
        return (try? url.resourceValues(forKeys: [.isVolumeKey]))?.isVolume ?? false
    }

    /// The path with every link on the way followed, but not the last: a link is eaten, not what it
    /// points to.
    private static func canonicalPath(_ url: URL) -> String {
        let standard = url.standardizedFileURL
        guard standard.path != "/" else { return "/" }
        return standard.deletingLastPathComponent().resolvingSymlinksInPath().appendingPathComponent(standard.lastPathComponent).path
    }

    /// Whether the file's folder plainly does not let the user take it away. Anything less plain,
    /// such as the system's own privacy rules, is left to show when it comes to it.
    private static func isLocked(_ url: URL) -> Bool {
        guard access(url.deletingLastPathComponent().path, W_OK) != 0 else { return false }
        return errno == EACCES || errno == EROFS
    }

    /// Tells whether what is at a path is still the same file, unchanged.
    fileprivate struct Fingerprint: Equatable, Sendable {
        let device: Int32
        let inode: UInt64
        let isFolder: Bool
        let size: Int64
        let modified: timespec
        /// In name only: its contents are still in the cloud.
        let isAbsent: Bool

        init?(of url: URL) {
            var info = stat()
            guard lstat(url.path, &info) == 0 else { return nil }
            device = info.st_dev
            inode = info.st_ino
            isFolder = info.st_mode & S_IFMT == S_IFDIR
            size = info.st_size
            modified = info.st_mtimespec
            isAbsent = info.st_flags & UInt32(SF_DATALESS) != 0
        }

        func isSameItem(as other: Fingerprint) -> Bool { device == other.device && inode == other.inode }

        /// A folder only has to be the same one: just looking into it in the Finder changes its date.
        func isUnchanged(since other: Fingerprint) -> Bool {
            isSameItem(as: other) && (isFolder || self == other)
        }

        static func == (a: Fingerprint, b: Fingerprint) -> Bool {
            a.device == b.device && a.inode == b.inode && a.isFolder == b.isFolder && a.size == b.size
                && a.modified.tv_sec == b.modified.tv_sec && a.modified.tv_nsec == b.modified.tv_nsec
        }
    }
}
