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

    /// Character packs the user imported (as opposed to the ones bundled with the app).
    public static let characters: URL = {
        let url = root.appendingPathComponent("Characters", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()
}
