import Cocoa
import SpriteKit

final class PetWindowManager {
    private var window: NSWindow?
    private var scene: PetScene?
    private let size = CGSize(width: 200, height: 200)

    func showWindow() {
        guard window == nil else {
            window?.makeKeyAndOrderFront(nil)
            return
        }

        let screenFrame = NSScreen.main?.visibleFrame ?? NSRect(x: 100, y: 100, width: 800, height: 600)
        let origin = CGPoint(
            x: screenFrame.midX - size.width / 2,
            y: screenFrame.midY - size.height / 2
        )

        let window = DraggableWindow(
            contentRect: NSRect(origin: origin, size: size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )

        window.backgroundColor = .clear
        window.isOpaque = false
        window.hasShadow = false
        window.level = .floating
        window.collectionBehavior = [.canJoinAllSpaces, .stationary]
        window.ignoresMouseEvents = false

        let scene = PetScene(size: size)
        let skView = SKView(frame: NSRect(origin: .zero, size: size))
        skView.allowsTransparency = true
        skView.presentScene(scene)
        window.contentView = skView

        self.window = window
        self.scene = scene
        window.makeKeyAndOrderFront(nil)
    }

    func updateMood(_ mood: PetState.Mood) {
        scene?.updateMood(mood)
    }

    func loadCustomPet(from profile: PetProfile) {
        guard let atlasPath = profile.spriteAtlasDirectory,
              FileManager.default.fileExists(atPath: atlasPath) else { return }
        scene?.loadAtlas(from: URL(fileURLWithPath: atlasPath))
    }

    func hide() {
        window?.orderOut(nil)
    }

    func show() {
        window?.makeKeyAndOrderFront(nil)
    }
}

final class DraggableWindow: NSWindow {
    private var initialLocation: NSPoint?

    override func mouseDown(with event: NSEvent) {
        initialLocation = event.locationInWindow
    }

    override func mouseDragged(with event: NSEvent) {
        guard let initialLocation = initialLocation else { return }
        let currentLocation = event.locationInWindow
        let deltaX = currentLocation.x - initialLocation.x
        let deltaY = currentLocation.y - initialLocation.y

        var frame = self.frame
        frame.origin.x += deltaX
        frame.origin.y += deltaY
        self.setFrame(frame, display: true)
    }

    override func mouseUp(with event: NSEvent) {
        initialLocation = nil
    }

    override func rightMouseUp(with event: NSEvent) {
        guard let contentView = self.contentView else { return }
        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: "设置", action: #selector(AppDelegate.openSettings), keyEquivalent: ""))
        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem(title: "隐藏", action: #selector(AppDelegate.hidePet), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "退出", action: #selector(AppDelegate.terminate), keyEquivalent: ""))
        NSMenu.popUpContextMenu(menu, with: event, for: contentView)
    }
}
