import Foundation

/// Folders this app keeps its own data in.
/// Derived from OceanPet (MIT); see THIRD_PARTY_NOTICES.md.
public enum AppPaths {
    public static let root: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let url = base.appendingPathComponent("DesktopPet", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    /// Where the files the pet has eaten are kept until they are digested. A build run by itself, as
    /// while working on the app, has a folder of its own: it must not digest what the pet has eaten.
    static let stomach = root.appendingPathComponent(Bundle.main.bundleIdentifier == "dev.desktoppet.app" ? "Stomach" : "Stomach-dev", isDirectory: true)

    /// What the slimes have been told to remember (see `Keepsakes`), kept apart in the same way.
    static let keepsakes = root.appendingPathComponent(Bundle.main.bundleIdentifier == "dev.desktoppet.app" ? "Keepsakes.json" : "Keepsakes-dev.json")

    /// What the slimes are holding (see `Pocket`): only where the files are, not the files.
    static let pocket = root.appendingPathComponent(Bundle.main.bundleIdentifier == "dev.desktoppet.app" ? "Pocket.json" : "Pocket-dev.json")

    /// Character packs the user imported (as opposed to the ones bundled with the app).
    public static let characters: URL = {
        let url = root.appendingPathComponent("Characters", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()
}
