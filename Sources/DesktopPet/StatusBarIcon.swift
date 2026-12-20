import AppKit

/// The pet's silhouette for the menu bar.
/// Drawn by scripts/art/make_jelly.py and loaded as a template image, so macOS picks the colour
/// for light and dark menu bars (and for Increase Contrast).
enum StatusBarIcon {
    static let size = NSSize(width: 18, height: 18)

    static func load() -> NSImage? {
        let image = NSImage(size: size)
        for scale in 1...3 {
            let name = scale == 1 ? "StatusBarIcon" : "StatusBarIcon@\(scale)x"
            guard let url = Bundle.module.url(forResource: name, withExtension: "png", subdirectory: "Resources/StatusBar"),
                  let data = try? Data(contentsOf: url),
                  let bitmap = NSBitmapImageRep(data: data) else { continue }
            // The pixel size differs per scale; the size in points is always the same.
            bitmap.size = size
            image.addRepresentation(bitmap)
        }
        guard !image.representations.isEmpty else { return nil }
        image.isTemplate = true
        return image
    }
}
