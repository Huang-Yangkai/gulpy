import AppKit
import ImageIO
import UniformTypeIdentifiers
import Vision

/// What a slime does with the files it is fed.
enum Job: String, CaseIterable, Identifiable, Sendable {
    /// Digests them, and puts them in the Trash.
    case trash
    /// Sends them to a folder.
    case folder
    /// Reads out the writing in pictures.
    case read
    /// Packs them into an archive, or unpacks one.
    case pack
    /// Holds them until they are pulled out again somewhere else.
    case hold

    var id: String { rawValue }
}

/// Reads the writing in pictures, on this Mac.
enum TextReader {
    static func isPicture(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.contentTypeKey]))?.contentType?.conforms(to: .image) ?? false
    }

    /// The lines in the pictures, one after the other; empty if there are none.
    static func read(_ pictures: [Data]) async -> String {
        await withCheckedContinuation { done in
            queue.async { done.resume(returning: pictures.map(read).filter { !$0.isEmpty }.joined(separator: "\n\n")) }
        }
    }

    /// The first time a new build reads, the system prepares its models for it, which takes minutes on
    /// a busy Mac; it keeps them, so after that reading is quick. This gets it over with before the
    /// first picture comes, once for every build.
    @MainActor
    static func prepare() {
        guard Bundle.main.bundleIdentifier == "dev.desktoppet.app",
              let built = (try? Bundle.main.executableURL?.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        else { return }
        let key = "desktoppet.readerPreparedFor"
        guard UserDefaults.standard.object(forKey: key) as? Date != built else { return }
        // With writing on it: a blank one would only prepare the part that looks for writing.
        let sample = NSImage(size: NSSize(width: 320, height: 80), flipped: false) { box in
            NSColor.white.setFill()
            box.fill()
            ("你好 Gulpy 2026" as NSString).draw(at: NSPoint(x: 16, y: 20), withAttributes: [.font: NSFont.systemFont(ofSize: 30), .foregroundColor: NSColor.black])
            return true
        }
        guard let picture = sample.tiffRepresentation else { return }
        queue.async(qos: .utility) {
            _ = read(picture)
            UserDefaults.standard.set(built, forKey: key)
        }
    }

    /// Reading must not hold up one of the few threads that all tasks share.
    private static let queue = DispatchQueue(label: "desktoppet.reading", qos: .userInitiated)

    private static func read(_ picture: Data) -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US"]
        request.automaticallyDetectsLanguage = true
        request.usesLanguageCorrection = true
        // Given the file itself, it turns a photo the right way up.
        guard (try? VNImageRequestHandler(data: picture).perform([request])) != nil else { return "" }
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }
}

/// Packs files into a zip beside them. What is packed is left as it is.
enum Packer {
    enum Failure: Error { case failed }

    static func isArchive(_ url: URL) -> Bool {
        let name = url.lastPathComponent.lowercased()
        return [".zip", ".tar", ".tgz", ".tar.gz", ".gz", ".bz2", ".tbz", ".xz"].contains { name.hasSuffix($0) }
    }

    /// The system's own unpacker, which puts what is in it beside it, asks for a password if there is
    /// one, and passes on the mark of having been downloaded.
    @MainActor
    static func unpack(_ archives: [URL]) async throws {
        let tool = URL(fileURLWithPath: "/System/Library/CoreServices/Applications/Archive Utility.app")
        _ = try await NSWorkspace.shared.open(archives, withApplicationAt: tool, configuration: .init())
    }

    static func pack(_ files: [URL]) async throws -> URL {
        try await Task.detached(priority: .userInitiated) { try packNow(files) }.value
    }

    private static func packNow(_ files: [URL]) throws -> URL {
        guard let first = files.first else { throw Failure.failed }
        let manager = FileManager.default, folder = first.deletingLastPathComponent()
        // Put together out of sight, on the same disk if possible, so that nobody sees half an archive.
        let work = try manager.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: folder, create: true)
        defer { try? manager.removeItem(at: work) }
        let archive = work.appendingPathComponent((files.count == 1 ? first.lastPathComponent : "归档") + ".zip")
        var source = first
        if files.count > 1 {
            source = work.appendingPathComponent("files", isDirectory: true)
            try manager.createDirectory(at: source, withIntermediateDirectories: true)
            for file in files { try copy(file, into: source) }
        }
        let ditto = Process()
        ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        ditto.arguments = ["-c", "-k", "--sequesterRsrc"] + (files.count == 1 ? ["--keepParent"] : []) + [source.path, archive.path]
        ditto.standardError = FileHandle.nullDevice
        try ditto.run()
        ditto.waitUntilExit()
        guard ditto.terminationStatus == 0 else { throw Failure.failed }
        // Worth having, but the archive is fine without it.
        try? markNames(in: archive)
        return try Stomach.move(archive, into: folder)
    }

    /// Says in the archive that the names in it are UTF-8. The system's packer leaves that out, and
    /// Windows then shows Chinese names as gibberish. An archive too big for the plain format
    /// (4 GB, 65535 files) is left as it is.
    static func markNames(in archive: URL) throws {
        let file = try FileHandle(forUpdating: archive)
        defer { try? file.close() }
        func number(_ data: Data, _ offset: Int, _ bytes: Int) -> Int {
            (0..<bytes).reduce(0) { $0 | Int(data[data.startIndex + offset + $1]) << (8 * $1) }
        }
        func read(_ count: Int, at offset: Int) throws -> Data {
            try file.seek(toOffset: UInt64(offset))
            guard let data = try file.read(upToCount: count), data.count == count else { throw Failure.failed }
            return data
        }
        func mark(at offset: Int, _ flags: Int) throws {
            try file.seek(toOffset: UInt64(offset))
            try file.write(contentsOf: Data([UInt8(flags & 0xFF), UInt8(flags >> 8 | 0x08)]))
        }
        let length = Int(try file.seekToEnd())
        guard length >= 22 else { throw Failure.failed }
        // The list of what is in it, which the last 22 bytes tell the place of.
        let end = try read(22, at: length - 22)
        guard number(end, 0, 4) == 0x0605_4B50 else { throw Failure.failed }
        let count = number(end, 10, 2), size = number(end, 12, 4), start = number(end, 16, 4)
        guard count < 0xFFFF, size < 0xFFFF_FFFF, start < 0xFFFF_FFFF, start + size <= length else { return }
        let list = try read(size, at: start)
        var offset = 0
        for _ in 0..<count {
            guard offset + 46 <= size, number(list, offset, 4) == 0x0201_4B50 else { throw Failure.failed }
            let nameLength = number(list, offset + 28, 2), entry = number(list, offset + 42, 4)
            guard offset + 46 + nameLength <= size else { throw Failure.failed }
            let name = list.dropFirst(offset + 46).prefix(nameLength)
            if name.contains(where: { $0 > 127 }), entry + 30 <= start {
                let header = try read(30, at: entry)
                guard number(header, 0, 4) == 0x0403_4B50 else { throw Failure.failed }
                try mark(at: entry + 6, number(header, 6, 2))
                try mark(at: start + offset + 8, number(list, offset + 8, 2))
            }
            offset += 46 + nameLength + number(list, offset + 30, 2) + number(list, offset + 32, 2)
        }
    }

    /// Files from different folders may have the same name: the later ones are numbered.
    private static func copy(_ file: URL, into folder: URL) throws {
        let ending = file.pathExtension, stem = file.deletingPathExtension().lastPathComponent
        for number in 1...999 {
            let name = number == 1 ? file.lastPathComponent : "\(stem) \(number)" + (ending.isEmpty ? "" : "." + ending)
            let target = folder.appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: target.path) { continue }
            return try FileManager.default.copyItem(at: file, to: target)
        }
        throw Failure.failed
    }
}
