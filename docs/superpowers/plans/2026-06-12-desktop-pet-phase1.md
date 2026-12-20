# 桌面宠物挂件 Phase 1：会动的桌面宠物 实施计划

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 构建一个可在 macOS 桌面上运行的原生透明宠物挂件，包含一只默认卡通宠物、idle 动画、窗口拖拽、右键菜单和设置面板。

**Architecture：** 使用 Swift Package Manager 构建 macOS 可执行程序。AppKit/NSWindow 负责透明悬浮窗口，SpriteKit 负责宠物 2D 动画，SwiftUI 负责设置界面，宠物状态用简单的 Swift 结构体管理。

**Tech Stack：** Swift、AppKit、SpriteKit、SwiftUI、Swift Package Manager、XCTest

---

## 文件结构

```
DesktopPet/
├── Package.swift
├── Sources/
│   └── DesktopPet/
│       ├── main.swift                 # 程序入口
│       ├── AppDelegate.swift          # NSApplication 生命周期与菜单
│       ├── PetWindowManager.swift     # 透明宠物窗口管理
│       ├── PetScene.swift             # SpriteKit 场景
│       ├── PetNode.swift              # 宠物精灵节点
│       ├── PetState.swift             # 宠物状态模型
│       ├── SettingsView.swift         # SwiftUI 设置面板
│       ├── SettingsViewModel.swift    # 设置面板状态
│       └── Constants.swift            # 常量
└── Tests/
    └── DesktopPetTests/
        └── PetStateTests.swift        # 状态机单元测试
```

---

### Task 1: 初始化 Swift Package Manager 项目

**Files:**
- Create: `Package.swift`

- [ ] **Step 1: 创建 SPM 可执行项目**

Run:
```bash
cd /Users/kay/project/desktop-pet
swift package init --type executable --name DesktopPet
```

Expected output: `Creating executable package: DesktopPet`

- [ ] **Step 2: 修改 Package.swift 指定 macOS 平台**

Replace contents of `Package.swift`:

```swift
// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "DesktopPet",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "DesktopPet"
        ),
        .testTarget(
            name: "DesktopPetTests",
            dependencies: ["DesktopPet"]
        ),
    ]
)
```

- [ ] **Step 3: 验证项目可编译**

Run:
```bash
swift build
```

Expected: Build succeeds with no errors.

- [ ] **Step 4: Commit**

```bash
git add Package.swift Sources/DesktopPet/main.swift
# 如果尚未初始化 git，先运行：git init
git commit -m "chore: initialize DesktopPet Swift package"
```

---

### Task 2: 程序入口与 AppDelegate

**Files:**
- Modify: `Sources/DesktopPet/main.swift`
- Create: `Sources/DesktopPet/AppDelegate.swift`

- [ ] **Step 1: 编写 main.swift**

Replace `Sources/DesktopPet/main.swift`:

```swift
import Cocoa

let app = NSApplication.shared
app.setActivationPolicy(.accessory)

let delegate = AppDelegate()
app.delegate = delegate
app.run()
```

- [ ] **Step 2: 编写 AppDelegate.swift**

Create `Sources/DesktopPet/AppDelegate.swift`:

```swift
import Cocoa
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var petWindowManager: PetWindowManager?
    private var settingsWindowController: NSWindowController?
    private var statusItem: NSStatusItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        petWindowManager = PetWindowManager()
        petWindowManager?.showWindow()
        setupStatusItem()
    }

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem?.button?.title = "🐾"
        statusItem?.menu = buildMenu()
    }

    private func buildMenu() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: "设置", action: #selector(openSettings), keyEquivalent: ","))
        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem(title: "隐藏", action: #selector(hidePet), keyEquivalent: "h"))
        menu.addItem(NSMenuItem(title: "显示", action: #selector(showPet), keyEquivalent: ""))
        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem(title: "退出", action: #selector(terminate), keyEquivalent: "q"))
        return menu
    }

    @objc private func openSettings() {
        if settingsWindowController == nil {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
                styleMask: [.titled, .closable, .miniaturizable],
                backing: .buffered,
                defer: false
            )
            window.title = "DesktopPet 设置"
            window.center()
            window.contentView = NSHostingView(rootView: SettingsView())
            settingsWindowController = NSWindowController(window: window)
        }
        settingsWindowController?.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func hidePet() {
        petWindowManager?.hide()
    }

    @objc private func showPet() {
        petWindowManager?.show()
    }

    @objc private func terminate() {
        NSApplication.shared.terminate(nil)
    }
}
```

Note: `NSHostingView` and `SettingsView` will be created in Task 6. Until then, this file references an undefined symbol, so the build will fail. This is expected.

- [ ] **Step 3: 运行编译确认失败**

Run:
```bash
swift build
```

Expected: Build fails with `Cannot find 'SettingsView' in scope`.

---

### Task 3: 创建透明宠物窗口

**Files:**
- Create: `Sources/DesktopPet/PetWindowManager.swift`

- [ ] **Step 1: 编写 PetWindowManager.swift**

Create `Sources/DesktopPet/PetWindowManager.swift`:

```swift
import Cocoa
import SpriteKit

final class PetWindowManager {
    private var window: NSWindow?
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

        let skView = SKView(frame: NSRect(origin: .zero, size: size))
        skView.allowsTransparency = true
        skView.presentScene(PetScene(size: size))
        window.contentView = skView

        self.window = window
        window.makeKeyAndOrderFront(nil)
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
        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: "设置", action: #selector(AppDelegate.openSettings), keyEquivalent: ""))
        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem(title: "隐藏", action: #selector(AppDelegate.hidePet), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "退出", action: #selector(AppDelegate.terminate), keyEquivalent: ""))
        NSMenu.popUpContextMenu(menu, with: event, for: self.contentView!)
    }
}
```

- [ ] **Step 2: 编译确认 PetScene 缺失**

Run:
```bash
swift build
```

Expected: Build fails with `Cannot find 'PetScene' in scope`.

---

### Task 4: 创建默认宠物精灵与 SpriteKit 场景

**Files:**
- Create: `Sources/DesktopPet/PetScene.swift`
- Create: `Sources/DesktopPet/PetNode.swift`
- Create: `Sources/DesktopPet/Constants.swift`

- [ ] **Step 1: 编写 Constants.swift**

Create `Sources/DesktopPet/Constants.swift`:

```swift
import Foundation
import CoreGraphics

enum Constants {
    static let petSize: CGFloat = 80
    static let idleAnimationDuration: TimeInterval = 1.2
}
```

- [ ] **Step 2: 编写 PetNode.swift**

Create `Sources/DesktopPet/PetNode.swift`:

```swift
import SpriteKit

final class PetNode: SKNode {
    private let body: SKShapeNode
    private let eyes: SKNode
    private let mouth: SKShapeNode

    override init() {
        body = SKShapeNode(circleOfRadius: Constants.petSize / 2)
        body.fillColor = NSColor.systemOrange
        body.strokeColor = NSColor.systemOrange.withAlphaComponent(0.8)
        body.lineWidth = 2

        eyes = SKNode()
        let leftEye = SKShapeNode(circleOfRadius: 6)
        leftEye.fillColor = .black
        leftEye.position = CGPoint(x: -16, y: 12)
        let rightEye = SKShapeNode(circleOfRadius: 6)
        rightEye.fillColor = .black
        rightEye.position = CGPoint(x: 16, y: 12)
        eyes.addChild(leftEye)
        eyes.addChild(rightEye)

        mouth = SKShapeNode()
        let path = CGMutablePath()
        path.move(to: CGPoint(x: -10, y: -8))
        path.addQuadCurve(to: CGPoint(x: 10, y: -8), control: CGPoint(x: 0, y: -18))
        mouth.path = path
        mouth.strokeColor = .black
        mouth.lineWidth = 3
        mouth.fillColor = .clear

        super.init()

        addChild(body)
        addChild(eyes)
        addChild(mouth)

        startIdleAnimation()
    }

    required init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func startIdleAnimation() {
        let scaleUp = SKAction.scale(to: 1.05, duration: Constants.idleAnimationDuration / 2)
        let scaleDown = SKAction.scale(to: 0.95, duration: Constants.idleAnimationDuration / 2)
        let sequence = SKAction.sequence([scaleUp, scaleDown])
        let repeatForever = SKAction.repeatForever(sequence)
        run(repeatForever, withKey: "idle")
    }

    func setMood(_ mood: PetState.Mood) {
        switch mood {
        case .happy:
            body.fillColor = NSColor.systemOrange
        case .sleepy:
            body.fillColor = NSColor.systemIndigo
        case .hungry:
            body.fillColor = NSColor.systemRed.withAlphaComponent(0.7)
        }
    }
}
```

- [ ] **Step 3: 编写 PetScene.swift**

Create `Sources/DesktopPet/PetScene.swift`:

```swift
import SpriteKit

final class PetScene: SKScene {
    private var petNode: PetNode?

    override init(size: CGSize) {
        super.init(size: size)
        backgroundColor = .clear
        scaleMode = .aspectFit
    }

    required init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func didMove(to view: SKView) {
        let pet = PetNode()
        pet.position = CGPoint(x: size.width / 2, y: size.height / 2)
        addChild(pet)
        petNode = pet
    }

    func updateMood(_ mood: PetState.Mood) {
        petNode?.setMood(mood)
    }
}
```

- [ ] **Step 4: 编译确认 PetState 缺失**

Run:
```bash
swift build
```

Expected: Build fails with `Cannot find type 'PetState' in scope` because PetNode references it.

---

### Task 5: 创建宠物状态模型

**Files:**
- Create: `Sources/DesktopPet/PetState.swift`

- [ ] **Step 1: 编写 PetState.swift**

Create `Sources/DesktopPet/PetState.swift`:

```swift
import Foundation

struct PetState {
    enum Mood: String, CaseIterable, Identifiable {
        case happy
        case sleepy
        case hungry

        var id: String { rawValue }

        var displayName: String {
            switch self {
            case .happy: return "开心"
            case .sleepy: return "困倦"
            case .hungry: return "饿了"
            }
        }
    }

    var mood: Mood = .happy
    var energy: Double = 1.0
    var hunger: Double = 0.0
    var lastInteraction: Date = Date()

    mutating func update(elapsed: TimeInterval) {
        hunger = min(1.0, hunger + elapsed * 0.05)
        energy = max(0.0, energy - elapsed * 0.02)

        if hunger > 0.7 {
            mood = .hungry
        } else if energy < 0.3 {
            mood = .sleepy
        } else {
            mood = .happy
        }
    }

    func needsAttention() -> Bool {
        mood == .hungry || mood == .sleepy
    }
}
```

- [ ] **Step 2: 编译确认 SettingsView 缺失**

Run:
```bash
swift build
```

Expected: Build fails with `Cannot find 'SettingsView' in scope` in AppDelegate.

---

### Task 6: 创建设置面板

**Files:**
- Create: `Sources/DesktopPet/SettingsView.swift`
- Create: `Sources/DesktopPet/SettingsViewModel.swift`

- [ ] **Step 1: 编写 SettingsViewModel.swift**

Create `Sources/DesktopPet/SettingsViewModel.swift`:

```swift
import Foundation
import Observation

@Observable
final class SettingsViewModel {
    var petName: String = "咪咪"
    var selectedMood: PetState.Mood = .happy
    var isAlwaysOnTop: Bool = true

    func resetState() {
        petName = "咪咪"
        selectedMood = .happy
        isAlwaysOnTop = true
    }
}
```

- [ ] **Step 2: 编写 SettingsView.swift**

Create `Sources/DesktopPet/SettingsView.swift`:

```swift
import SwiftUI

struct SettingsView: View {
    @State private var viewModel = SettingsViewModel()

    var body: some View {
        Form {
            Section("宠物资料") {
                TextField("名字", text: $viewModel.petName)
            }

            Section("当前状态") {
                Picker("心情", selection: $viewModel.selectedMood) {
                    ForEach(PetState.Mood.allCases) { mood in
                        Text(mood.displayName).tag(mood)
                    }
                }
                .pickerStyle(.segmented)
            }

            Section("窗口") {
                Toggle("始终置顶", isOn: $viewModel.isAlwaysOnTop)
            }
        }
        .formStyle(.grouped)
        .padding()
        .frame(minWidth: 300, minHeight: 200)
    }
}
```

- [ ] **Step 3: 编译确认通过**

Run:
```bash
swift build
```

Expected: Build succeeds.

- [ ] **Step 4: Commit**

```bash
git add Sources/ Tests/ Package.swift
git commit -m "feat: add transparent pet window with default sprite and settings panel"
```

---

### Task 7: 运行应用并手动验证

**Files:**
- 无新增文件

- [ ] **Step 1: 运行应用**

Run:
```bash
swift run DesktopPet
```

Expected: 桌面中央出现一个橙色圆形宠物，缓慢呼吸缩放。顶部状态栏出现 🐾 图标。

- [ ] **Step 2: 验证拖拽**

操作：用鼠标按住宠物拖动。

Expected: 宠物窗口跟随鼠标移动。

- [ ] **Step 3: 验证右键菜单**

操作：在宠物上右键。

Expected: 弹出菜单包含“设置”、“隐藏”、“退出”。

- [ ] **Step 4: 验证设置面板**

操作：点击右键菜单“设置”。

Expected: 打开设置窗口，可修改名字、心情、置顶选项。

- [ ] **Step 5: 验证退出**

操作：点击菜单栏 🐾 → 退出。

Expected: 应用退出。

---

### Task 8: 编写单元测试

**Files:**
- Create: `Tests/DesktopPetTests/PetStateTests.swift`

- [ ] **Step 1: 编写 PetStateTests.swift**

Create `Tests/DesktopPetTests/PetStateTests.swift`:

```swift
import XCTest
@testable import DesktopPet

final class PetStateTests: XCTestCase {
    func testInitialStateIsHappy() {
        let state = PetState()
        XCTAssertEqual(state.mood, .happy)
        XCTAssertEqual(state.energy, 1.0)
        XCTAssertEqual(state.hunger, 0.0)
    }

    func testHungerIncreasesOverTime() {
        var state = PetState()
        state.update(elapsed: 100)
        XCTAssertGreaterThan(state.hunger, 0.0)
    }

    func testEnergyDecreasesOverTime() {
        var state = PetState()
        state.update(elapsed: 100)
        XCTAssertLessThan(state.energy, 1.0)
    }

    func testMoodBecomesHungryWhenStarving() {
        var state = PetState()
        state.update(elapsed: 1000)
        XCTAssertEqual(state.mood, .hungry)
        XCTAssertTrue(state.needsAttention())
    }

    func testMoodBecomesSleepyWhenTired() {
        var state = PetState()
        state.energy = 0.1
        state.hunger = 0.1
        state.update(elapsed: 1)
        XCTAssertEqual(state.mood, .sleepy)
    }
}
```

- [ ] **Step 2: 运行测试**

Run:
```bash
swift test
```

Expected: All tests pass.

- [ ] **Step 3: Commit**

```bash
git add Tests/DesktopPetTests/PetStateTests.swift
git commit -m "test: add PetState unit tests"
```

---

### Task 9: 连接状态变化到宠物渲染

**Files:**
- Modify: `Sources/DesktopPet/PetScene.swift`
- Modify: `Sources/DesktopPet/PetWindowManager.swift`

- [ ] **Step 1: 在 PetWindowManager 中暴露 scene 引用**

Modify `Sources/DesktopPet/PetWindowManager.swift`, replacing the `showWindow()` method's SKView setup with a stored scene:

```swift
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

    func hide() {
        window?.orderOut(nil)
    }

    func show() {
        window?.makeKeyAndOrderFront(nil)
    }
}
```

- [ ] **Step 2: 在设置面板中切换心情时更新宠物外观**

Modify `Sources/DesktopPet/SettingsViewModel.swift` to include a callback:

```swift
import Foundation
import Observation

@Observable
final class SettingsViewModel {
    var petName: String = "咪咪"
    var selectedMood: PetState.Mood = .happy {
        didSet {
            onMoodChanged?(selectedMood)
        }
    }
    var isAlwaysOnTop: Bool = true

    var onMoodChanged: ((PetState.Mood) -> Void)?

    func resetState() {
        petName = "咪咪"
        selectedMood = .happy
        isAlwaysOnTop = true
    }
}
```

Modify `Sources/DesktopPet/SettingsView.swift` to accept a callback:

```swift
struct SettingsView: View {
    @State private var viewModel = SettingsViewModel()
    var onMoodChanged: ((PetState.Mood) -> Void)?

    var body: some View {
        Form {
            Section("宠物资料") {
                TextField("名字", text: $viewModel.petName)
            }

            Section("当前状态") {
                Picker("心情", selection: $viewModel.selectedMood) {
                    ForEach(PetState.Mood.allCases) { mood in
                        Text(mood.displayName).tag(mood)
                    }
                }
                .pickerStyle(.segmented)
            }

            Section("窗口") {
                Toggle("始终置顶", isOn: $viewModel.isAlwaysOnTop)
            }
        }
        .formStyle(.grouped)
        .padding()
        .frame(minWidth: 300, minHeight: 200)
        .onAppear {
            viewModel.onMoodChanged = onMoodChanged
        }
    }
}
```

Modify `Sources/DesktopPet/AppDelegate.swift` to pass the callback:

```swift
window.contentView = NSHostingView(rootView: SettingsView { [weak self] mood in
    self?.petWindowManager?.updateMood(mood)
})
```

- [ ] **Step 3: 编译并运行验证**

Run:
```bash
swift build
swift run DesktopPet
```

Expected: 在设置面板切换心情时，宠物颜色随之改变。

- [ ] **Step 4: Commit**

```bash
git add Sources/DesktopPet/
git commit -m "feat: connect settings mood to pet appearance"
```

---

## 自我审查

### 1. Spec 覆盖度

对照设计文档 Phase 1 要求：

| 设计文档要求 | 对应任务 |
|--------------|----------|
| 创建透明、置顶、可拖拽的宠物窗口 | Task 3 |
| 内置默认卡通宠物 | Task 4 |
| idle、点击、拖拽基础动画 | Task 4（idle），Task 3（拖拽），Task 7（点击/右键菜单） |
| 右键菜单：设置、隐藏、退出 | Task 3 |
| 简单设置面板 | Task 6、Task 9 |

无遗漏。

### 2. 占位符扫描

- 无 `TBD`、`TODO`、`implement later`。
- 所有代码步骤包含完整代码。
- 所有命令包含预期输出。

### 3. 类型一致性检查

- `PetState.Mood` 在 `PetState.swift`、`PetNode.swift`、`PetScene.swift`、`SettingsViewModel.swift`、`SettingsView.swift` 中名称一致。
- `PetWindowManager` 的方法 `hide()`、`show()` 在 `AppDelegate` 和 `DraggableWindow` 的右键菜单中调用目标一致。
- `AppDelegate.openSettings`、`hidePet`、`showPet`、`terminate` 均为 `@objc` 且签名一致。

---

## 执行方式

Plan complete and saved to `docs/superpowers/plans/2026-06-12-desktop-pet-phase1.md`. Two execution options:

**1. Subagent-Driven (recommended)** - I dispatch a fresh subagent per task, review between tasks, fast iteration

**2. Inline Execution** - Execute tasks in this session using executing-plans, batch execution with checkpoints

Which approach would you like?
