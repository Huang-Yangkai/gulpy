# 桌面宠物挂件 Phase 2：我的宠物生成器 实施计划

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 让用户上传自家宠物照片/视频，经本地分割与可选云端卡通化后生成专属 sprite atlas，替换桌面上的默认宠物并持久化。

**Architecture：** 在 Phase 1 的可执行 SPM 项目基础上增加 `AIPipeline` 子系统：MediaPicker 负责文件选择；LocalSegmenter 用 Vision 框架进行前景/宠物分割；Cartoonizer 在本地做基础风格化并支持云端 API 开关；AssetBuilder 把分割结果加工成 idle/blink/walk 三态 atlas 并写入应用沙盒外缓存目录；PetRenderer 从 atlas 加载帧动画；SwiftData 持久化 PetProfile 与资源索引。

**Tech Stack：** Swift、AppKit、SwiftUI、SpriteKit、Vision、SwiftData、Swift Package Manager、XCTest

---

## 文件结构

```
DesktopPet/
├── Package.swift
├── Sources/
│   └── DesktopPet/
│       ├── main.swift                     # 程序入口
│       ├── AppDelegate.swift              # 生命周期与菜单
│       ├── PetWindowManager.swift         # 透明宠物窗口管理
│       ├── PetScene.swift                 # SpriteKit 场景
│       ├── PetNode.swift                  # 宠物精灵节点
│       ├── PetState.swift                 # 宠物状态模型
│       ├── Constants.swift                # 常量
│       ├── SettingsView.swift             # SwiftUI 设置面板
│       ├── SettingsViewModel.swift        # 设置面板状态
│       ├── MediaPicker.swift              # 新增：照片/视频选择
│       ├── PetProfile.swift               # 新增：SwiftData 宠物资料
│       ├── ProfileStore.swift             # 新增：资料持久化与资源路径
│       ├── LocalSegmenter.swift           # 新增：本地宠物分割（Vision）
│       ├── Cartoonizer.swift              # 新增：本地/云端卡通化
│       ├── AssetBuilder.swift             # 新增：生成 sprite atlas
│       └── PetAtlasLoader.swift           # 新增：加载 atlas 到 SKTexture
└── Tests/
    └── DesktopPetTests/
        ├── PetStateTests.swift
        ├── LocalSegmenterTests.swift      # 新增
        ├── AssetBuilderTests.swift        # 新增
        └── CartoonizerTests.swift         # 新增
```

---

### Task 1: 更新 Package.swift 以启用 SwiftData 与资源

**Files:**
- Modify: `Package.swift`

- [ ] **Step 1: 修改 Package.swift**

替换 `Package.swift` 内容：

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

Note: SwiftData 是 macOS 14 系统框架，在源文件中 `import SwiftData` 即可，无需在 Package.swift 中声明额外依赖或实验性特性。

- [ ] **Step 2: 验证编译通过**

Run:
```bash
cd /Users/kay/project/desktop-pet
swift build
```

Expected: Build succeeds with no errors.

- [ ] **Step 3: Commit**

```bash
git add Package.swift
git commit -m "chore: enable SwiftData in package manifest"
```

---

### Task 2: 定义数据模型与持久化

**Files:**
- Create: `Sources/DesktopPet/PetProfile.swift`
- Create: `Sources/DesktopPet/ProfileStore.swift`

- [ ] **Step 1: 编写 PetProfile.swift**

创建 `Sources/DesktopPet/PetProfile.swift`：

```swift
import Foundation
import SwiftData

@Model
final class PetProfile {
    @Attribute(.unique) var id: UUID
    var name: String
    var species: Species
    var createdAt: Date
    var avatarAssetPath: String?
    var spriteAtlasDirectory: String?
    var sourceImagePath: String?
    var isCustom: Bool
    var cartoonizerMode: CartoonizerMode

    init(
        id: UUID = UUID(),
        name: String,
        species: Species = .cat,
        createdAt: Date = Date(),
        avatarAssetPath: String? = nil,
        spriteAtlasDirectory: String? = nil,
        sourceImagePath: String? = nil,
        isCustom: Bool = false,
        cartoonizerMode: CartoonizerMode = .local
    ) {
        self.id = id
        self.name = name
        self.species = species
        self.createdAt = createdAt
        self.avatarAssetPath = avatarAssetPath
        self.spriteAtlasDirectory = spriteAtlasDirectory
        self.sourceImagePath = sourceImagePath
        self.isCustom = isCustom
        self.cartoonizerMode = cartoonizerMode
    }
}

enum Species: String, Codable, CaseIterable, Identifiable {
    case cat
    case dog
    case other

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .cat: return "猫"
        case .dog: return "狗"
        case .other: return "其他"
        }
    }
}

enum CartoonizerMode: String, Codable, CaseIterable, Identifiable {
    case local
    case cloud
    case hybrid

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .local: return "本地基础"
        case .cloud: return "云端卡通化"
        case .hybrid: return "本地+云端"
        }
    }
}
```

- [ ] **Step 2: 编写 ProfileStore.swift**

创建 `Sources/DesktopPet/ProfileStore.swift`：

```swift
import Foundation
import SwiftData

@MainActor
final class ProfileStore {
    static let shared = ProfileStore()

    private let container: ModelContainer
    private let context: ModelContext

    init(inMemory: Bool = false) {
        let schema = Schema([PetProfile.self])
        let config = ModelConfiguration(
            schema: schema,
            isStoredInMemoryOnly: inMemory,
            cloudKitDatabase: .none
        )
        do {
            container = try ModelContainer(for: schema, configurations: [config])
            context = ModelContext(container)
        } catch {
            fatalError("Failed to initialize SwiftData container: \(error)")
        }
    }

    func save(_ profile: PetProfile) throws {
        context.insert(profile)
        try context.save()
    }

    func fetchActive() -> PetProfile? {
        let descriptor = FetchDescriptor<PetProfile>(
            sortBy: [SortDescriptor(\.createdAt, order: .reverse)]
        )
        return try? context.fetch(descriptor).first
    }

    func deleteAll() throws {
        let descriptor = FetchDescriptor<PetProfile>()
        let profiles = try context.fetch(descriptor)
        for profile in profiles {
            context.delete(profile)
        }
        try context.save()
    }

    func applicationSupportDirectory() -> URL {
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("DesktopPet", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    func cacheDirectory() -> URL {
        let url = applicationSupportDirectory().appendingPathComponent("Cache", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    func atlasDirectory(for profileId: UUID) -> URL {
        let url = applicationSupportDirectory()
            .appendingPathComponent("Atlases", isDirectory: true)
            .appendingPathComponent(profileId.uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}
```

- [ ] **Step 3: 编译确认**

Run:
```bash
swift build
```

Expected: Build succeeds.

- [ ] **Step 4: Commit**

```bash
git add Sources/DesktopPet/PetProfile.swift Sources/DesktopPet/ProfileStore.swift
git commit -m "feat: add PetProfile SwiftData model and ProfileStore"
```

---

### Task 3: 创建媒体选择器

**Files:**
- Create: `Sources/DesktopPet/MediaPicker.swift`

- [ ] **Step 1: 编写 MediaPicker.swift**

创建 `Sources/DesktopPet/MediaPicker.swift`：

```swift
import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct MediaPicker: NSViewRepresentable {
    var onPick: (URL) -> Void
    var allowedTypes: [UTType] = [.image]

    func makeNSView(context: Context) -> NSButton {
        let button = NSButton(title: "选择照片", target: context.coordinator, action: #selector(Coordinator.openPicker))
        button.bezelStyle = .rounded
        return button
    }

    func updateNSView(_ nsView: NSButton, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(onPick: onPick, allowedTypes: allowedTypes)
    }

    final class Coordinator: NSObject {
        let onPick: (URL) -> Void
        let allowedTypes: [UTType]

        init(onPick: @escaping (URL) -> Void, allowedTypes: [UTType]) {
            self.onPick = onPick
            self.allowedTypes = allowedTypes
        }

        @objc func openPicker() {
            let panel = NSOpenPanel()
            panel.allowsMultipleSelection = false
            panel.canChooseDirectories = false
            panel.canChooseFiles = true
            panel.allowedContentTypes = allowedTypes
            panel.begin { result in
                if result == .OK, let url = panel.urls.first {
                    DispatchQueue.main.async {
                        self.onPick(url)
                    }
                }
            }
        }
    }
}
```

- [ ] **Step 2: 编译确认**

Run:
```bash
swift build
```

Expected: Build succeeds.

- [ ] **Step 3: Commit**

```bash
git add Sources/DesktopPet/MediaPicker.swift
git commit -m "feat: add NSOpenPanel based media picker"
```

---

### Task 4: 本地宠物分割器

**Files:**
- Create: `Sources/DesktopPet/LocalSegmenter.swift`

- [ ] **Step 1: 编写 LocalSegmenter.swift**

创建 `Sources/DesktopPet/LocalSegmenter.swift`：

```swift
import Foundation
import Vision
import CoreImage
import CoreGraphics

enum SegmentationError: Error {
    case noSubject
    case cgImageCreationFailed
    case maskGenerationFailed
    case imageSaveFailed
}

protocol LocalSegmenting {
    func segmentPet(from imageURL: URL, outputDirectory: URL) async throws -> SegmentedPet
}

struct SegmentedPet {
    let originalURL: URL
    let maskURL: URL
    let cutoutURL: URL
}

final class LocalSegmenter: LocalSegmenting {
    func segmentPet(from imageURL: URL, outputDirectory: URL) async throws -> SegmentedPet {
        guard let source = CGImageSourceCreateWithURL(imageURL as CFURL, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw SegmentationError.cgImageCreationFailed
        }

        let request = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        try handler.perform([request])

        guard let result = request.results?.first as? VNInstanceMaskObservation,
              !result.allInstances.isEmpty else {
            throw SegmentationError.maskGenerationFailed
        }

        let maskPixelBuffer = try result.generateScaledMaskForImage(
            forInstances: result.allInstances,
            from: handler,
            croppedToInstancesExtent: false
        )

        let ciMask = CIImage(cvPixelBuffer: maskPixelBuffer)
        let ciImage = CIImage(cgImage: cgImage)

        let masked = ciImage.applyingFilter("CIBlendWithMask", parameters: [
            kCIInputMaskImageKey: ciMask
        ])

        let context = CIContext()
        let outputURL = outputDirectory.appendingPathComponent("cutout.png")
        guard let colorSpace = cgImage.colorSpace else {
            throw SegmentationError.cgImageCreationFailed
        }
        try context.writePNGRepresentation(of: masked, to: outputURL, format: .RGBA8, colorSpace: colorSpace)

        let maskPNGURL = outputDirectory.appendingPathComponent("mask.png")
        try context.writePNGRepresentation(of: ciMask, to: maskPNGURL, format: .RGBA8, colorSpace: colorSpace)

        return SegmentedPet(originalURL: imageURL, maskURL: maskPNGURL, cutoutURL: outputURL)
    }
}
```

- [ ] **Step 2: 编译确认**

Run:
```bash
swift build
```

Expected: Build succeeds.

- [ ] **Step 3: Commit**

```bash
git add Sources/DesktopPet/LocalSegmenter.swift
git commit -m "feat: add Vision-based local pet segmentation"
```

---

### Task 5: 卡通化器（本地降级 + 云端开关）

**Files:**
- Create: `Sources/DesktopPet/Cartoonizer.swift`

- [ ] **Step 1: 编写 Cartoonizer.swift**

创建 `Sources/DesktopPet/Cartoonizer.swift`：

```swift
import Foundation
import CoreImage
import CoreGraphics

enum CartoonizerError: Error {
    case noImage
    case filterFailed
    case cloudFailed
    case invalidResponse
}

protocol Cartoonizing {
    func cartoonize(_ input: URL, mode: CartoonizerMode) async throws -> URL
    func setCloudEndpoint(_ url: URL?)
}

extension Cartoonizing {
    func setCloudEndpoint(_ url: URL?) {}
}

final class Cartoonizer: Cartoonizing {
    private let session: URLSession
    private var cloudEndpoint: URL?

    init(session: URLSession = .shared, cloudEndpoint: URL? = nil) {
        self.session = session
        self.cloudEndpoint = cloudEndpoint
    }

    func setCloudEndpoint(_ url: URL?) {
        self.cloudEndpoint = url
    }

    func cartoonize(_ input: URL, mode: CartoonizerMode) async throws -> URL {
        switch mode {
        case .local:
            return try await applyLocalFilters(to: input)
        case .cloud:
            return try await callCloudAPI(input: input)
        case .hybrid:
            if let cloudEndpoint = cloudEndpoint {
                do {
                    return try await callCloudAPI(input: input)
                } catch {
                    return try await applyLocalFilters(to: input)
                }
            } else {
                return try await applyLocalFilters(to: input)
            }
        }
    }

    private func applyLocalFilters(to input: URL) async throws -> URL {
        guard let source = CGImageSourceCreateWithURL(input as CFURL, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw CartoonizerError.noImage
        }

        let ciImage = CIImage(cgImage: cgImage)
        let filtered = ciImage
            .applyingFilter("CIPhotoEffectTransfer", parameters: [:])
            .applyingFilter("CIEdges", parameters: ["inputIntensity": 0.5])

        let context = CIContext()
        let output = input.deletingLastPathComponent().appendingPathComponent("cartoonized.png")
        guard let colorSpace = cgImage.colorSpace else {
            throw CartoonizerError.noImage
        }
        try context.writePNGRepresentation(of: filtered, to: output, format: .RGBA8, colorSpace: colorSpace)
        return output
    }

    private func callCloudAPI(input: URL) async throws -> URL {
        guard let endpoint = cloudEndpoint else {
            throw CartoonizerError.cloudFailed
        }

        let data = try Data(contentsOf: input)
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("image/png", forHTTPHeaderField: "Content-Type")
        request.httpBody = data

        let (responseData, response) = try await session.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse, httpResponse.statusCode == 200 else {
            throw CartoonizerError.cloudFailed
        }

        let output = input.deletingLastPathComponent().appendingPathComponent("cartoonized_cloud.png")
        try responseData.write(to: output)
        return output
    }
}
```

- [ ] **Step 2: 编译确认**

Run:
```bash
swift build
```

Expected: Build succeeds.

- [ ] **Step 3: Commit**

```bash
git add Sources/DesktopPet/Cartoonizer.swift
git commit -m "feat: add local/cloud cartoonizer with fallback"
```

---

### Task 6: 生成 Sprite Atlas

**Files:**
- Create: `Sources/DesktopPet/AssetBuilder.swift`

- [ ] **Step 1: 编写 AssetBuilder.swift**

创建 `Sources/DesktopPet/AssetBuilder.swift`：

```swift
import Foundation
import CoreImage
import CoreGraphics

enum AssetBuilderError: Error {
    case sourceImageNotFound
    case atlasCreationFailed
}

struct BuiltAtlas {
    let directory: URL
    let frameNames: [String]
    let states: [String]
}

final class AssetBuilder {
    func buildAtlas(from sourceImage: URL, outputDirectory: URL) throws -> BuiltAtlas {
        guard let source = CGImageSourceCreateWithURL(sourceImage as CFURL, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw AssetBuilderError.sourceImageNotFound
        }

        let base = CIImage(cgImage: cgImage)
        let context = CIContext()
        let size = CGSize(width: 120, height: 120)

        var frameNames: [String] = []
        var states: [String] = []

        func writeFrame(named name: String, transform: (CIImage) -> CIImage) throws {
            let transformed = transform(base)
            let scaleX = size.width / transformed.extent.width
            let scaleY = size.height / transformed.extent.height
            let resized = transformed.applyingFilter("CILanczosScaleTransform", parameters: [
                "inputScale": scaleX,
                "inputAspectRatio": scaleX / scaleY
            ])
            let outputURL = outputDirectory.appendingPathComponent("\(name).png")
            guard let colorSpace = cgImage.colorSpace else {
                throw AssetBuilderError.atlasCreationFailed
            }
            try context.writePNGRepresentation(of: resized, to: outputURL, format: .RGBA8, colorSpace: colorSpace)
            frameNames.append(name)
        }

        try writeFrame(named: "idle_1") { $0 }
        try writeFrame(named: "idle_2") { image in
            image.applyingFilter("CIBumpDistortion", parameters: [
                "inputCenter": CIVector(x: image.extent.midX, y: image.extent.midY),
                "inputRadius": 40,
                "inputScale": 0.05
            ])
        }
        try writeFrame(named: "blink_1") { $0.applyingFilter("CIGaussianBlur", parameters: ["inputRadius": 1]) }
        try writeFrame(named: "walk_1") { $0 }
        try writeFrame(named: "walk_2") { image in
            image.applyingFilter("CIPerspectiveTransform", parameters: [
                "inputTopLeft": CIVector(x: 0, y: image.extent.height),
                "inputTopRight": CIVector(x: image.extent.width * 0.9, y: image.extent.height),
                "inputBottomLeft": CIVector(x: image.extent.width * 0.1, y: 0),
                "inputBottomRight": CIVector(x: image.extent.width, y: 0)
            ])
        }

        states = ["idle", "blink", "walk"]
        return BuiltAtlas(directory: outputDirectory, frameNames: frameNames, states: states)
    }
}
```

- [ ] **Step 2: 编译确认**

Run:
```bash
swift build
```

Expected: Build succeeds.

- [ ] **Step 3: Commit**

```bash
git add Sources/DesktopPet/AssetBuilder.swift
git commit -m "feat: add procedural sprite atlas builder"
```

---

### Task 7: 加载 Atlas 到宠物节点

**Files:**
- Create: `Sources/DesktopPet/PetAtlasLoader.swift`
- Modify: `Sources/DesktopPet/PetNode.swift`

- [ ] **Step 1: 编写 PetAtlasLoader.swift**

创建 `Sources/DesktopPet/PetAtlasLoader.swift`：

```swift
import Foundation
import AppKit
import SpriteKit

enum AtlasLoadError: Error {
    case directoryNotFound
    case noFrames
}

final class PetAtlasLoader {
    func loadAnimations(from directory: URL) throws -> [String: SKAction] {
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension.lowercased() == "png" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }

        guard !files.isEmpty else {
            throw AtlasLoadError.noFrames
        }

        var framesByState: [String: [SKTexture]] = [:]
        for file in files {
            let name = file.deletingPathExtension().lastPathComponent
            let state = name.split(separator: "_").first.map(String.init) ?? "idle"
            guard let image = NSImage(contentsOf: file) else { continue }
            let texture = SKTexture(image: image)
            framesByState[state, default: []].append(texture)
        }

        guard !framesByState.isEmpty else {
            throw AtlasLoadError.noFrames
        }

        var animations: [String: SKAction] = [:]
        for (state, textures) in framesByState {
            guard !textures.isEmpty else { continue }
            let action = SKAction.animate(with: textures, timePerFrame: 0.25)
            animations[state] = SKAction.repeatForever(action)
        }
        return animations
    }
}
```

- [ ] **Step 2: 重构 PetNode 支持 Atlas**

替换 `Sources/DesktopPet/PetNode.swift` 内容：

```swift
import SpriteKit

final class PetNode: SKNode {
    private let spriteBody: SKSpriteNode
    private var defaultShape: SKShapeNode?
    private var animations: [String: SKAction] = [:]
    private var currentState: String = "idle"

    override init() {
        spriteBody = SKSpriteNode(color: .clear, size: CGSize(width: Constants.petSize, height: Constants.petSize))
        super.init()
        spriteBody.position = .zero
        addChild(spriteBody)
        useDefaultAppearance()
        startIdleAnimation()
    }

    required init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func loadAnimations(from directory: URL) throws {
        let loaded = try PetAtlasLoader().loadAnimations(from: directory)
        animations = loaded
        defaultShape?.removeFromParent()
        defaultShape = nil
        spriteBody.isHidden = false
        play(state: "idle")
    }

    func useDefaultAppearance() {
        spriteBody.isHidden = true
        defaultShape?.removeFromParent()

        let shape = SKShapeNode(circleOfRadius: Constants.petSize / 2)
        shape.fillColor = .systemOrange
        shape.strokeColor = .systemOrange.withAlphaComponent(0.8)
        shape.lineWidth = 2
        addChild(shape)
        defaultShape = shape
    }

    func play(state: String) {
        guard currentState != state else { return }
        currentState = state
        spriteBody.removeAllActions()
        if let action = animations[state] {
            spriteBody.run(action, withKey: "animation")
        }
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
            spriteBody.colorBlendFactor = 0
            defaultShape?.fillColor = .systemOrange
        case .sleepy:
            spriteBody.color = .systemIndigo
            spriteBody.colorBlendFactor = 0.3
            defaultShape?.fillColor = .systemIndigo
        case .hungry:
            spriteBody.color = .systemRed
            spriteBody.colorBlendFactor = 0.3
            defaultShape?.fillColor = .systemRed.withAlphaComponent(0.7)
        }
    }
}
```

- [ ] **Step 3: 编译确认**

Run:
```bash
swift build
```

Expected: Build succeeds.

- [ ] **Step 4: Commit**

```bash
git add Sources/DesktopPet/PetAtlasLoader.swift Sources/DesktopPet/PetNode.swift
git commit -m "feat: load generated atlas into pet node"
```

---

### Task 8: 更新设置面板以支持宠物生成

**Files:**
- Modify: `Sources/DesktopPet/SettingsView.swift`
- Modify: `Sources/DesktopPet/SettingsViewModel.swift`

- [ ] **Step 1: 重构 SettingsViewModel.swift**

替换 `Sources/DesktopPet/SettingsViewModel.swift` 内容：

```swift
import Foundation
import AppKit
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
    var cartoonizerMode: CartoonizerMode = .local
    var cloudEndpointURL: String = ""
    var selectedSpecies: Species = .cat
    var statusMessage: String = ""
    var isProcessing: Bool = false
    var hasCustomPet: Bool = false
    var previewImage: NSImage?

    var onMoodChanged: ((PetState.Mood) -> Void)?
    var onPetGenerated: ((PetProfile) -> Void)?

    private let segmenter: LocalSegmenting
    private let cartoonizer: Cartoonizing
    private let assetBuilder: AssetBuilder
    private let profileStore: ProfileStore

    init(
        segmenter: LocalSegmenting = LocalSegmenter(),
        cartoonizer: Cartoonizing = Cartoonizer(),
        assetBuilder: AssetBuilder = AssetBuilder(),
        profileStore: ProfileStore = .shared
    ) {
        self.segmenter = segmenter
        self.cartoonizer = cartoonizer
        self.assetBuilder = assetBuilder
        self.profileStore = profileStore
    }

    func resetState() {
        petName = "咪咪"
        selectedMood = .happy
        isAlwaysOnTop = true
        cartoonizerMode = .local
        selectedSpecies = .cat
        statusMessage = ""
        isProcessing = false
    }

    @MainActor
    func generatePet(from sourceURL: URL) async {
        isProcessing = true
        statusMessage = "正在处理…"
        previewImage = NSImage(contentsOf: sourceURL)
        defer { isProcessing = false }

        do {
            let profile = PetProfile(
                name: petName.isEmpty ? "咪咪" : petName,
                species: selectedSpecies,
                sourceImagePath: sourceURL.path,
                isCustom: true,
                cartoonizerMode: cartoonizerMode
            )

            let workDir = profileStore.atlasDirectory(for: profile.id)
            let segmented = try await segmenter.segmentPet(from: sourceURL, outputDirectory: workDir)
            cartoonizer.setCloudEndpoint(URL(string: cloudEndpointURL))
            let cartoonURL = try await cartoonizer.cartoonize(segmented.cutoutURL, mode: cartoonizerMode)
            _ = try assetBuilder.buildAtlas(from: cartoonURL, outputDirectory: workDir)

            profile.spriteAtlasDirectory = workDir.path
            profile.avatarAssetPath = cartoonURL.path
            try profileStore.save(profile)

            hasCustomPet = true
            statusMessage = "生成成功！"
            onPetGenerated?(profile)
        } catch {
            statusMessage = "生成失败：\(error.localizedDescription)"
        }
    }
}
```

- [ ] **Step 2: 重构 SettingsView.swift**

替换 `Sources/DesktopPet/SettingsView.swift` 内容：

```swift
import SwiftUI
import AppKit

struct SettingsView: View {
    @State private var viewModel = SettingsViewModel()
    var onMoodChanged: ((PetState.Mood) -> Void)?
    var onPetGenerated: ((PetProfile) -> Void)?

    var body: some View {
        Form {
            Section("宠物资料") {
                TextField("名字", text: $viewModel.petName)
                Picker("物种", selection: $viewModel.selectedSpecies) {
                    ForEach(Species.allCases) { species in
                        Text(species.displayName).tag(species)
                    }
                }
                .pickerStyle(.segmented)
            }

            Section("生成设置") {
                Picker("卡通化模式", selection: $viewModel.cartoonizerMode) {
                    ForEach(CartoonizerMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }

                if viewModel.cartoonizerMode != .local {
                    TextField("云端 API Endpoint", text: $viewModel.cloudEndpointURL)
                        .textFieldStyle(.roundedBorder)
                }

                MediaPicker { url in
                    Task {
                        await viewModel.generatePet(from: url)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if let image = viewModel.previewImage {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(height: 120)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                }

                if !viewModel.statusMessage.isEmpty {
                    Text(viewModel.statusMessage)
                        .font(.caption)
                        .foregroundColor(viewModel.statusMessage.hasPrefix("生成失败") ? .red : .secondary)
                }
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
        .frame(minWidth: 360, minHeight: 320)
        .onAppear {
            viewModel.onMoodChanged = onMoodChanged
            viewModel.onPetGenerated = onPetGenerated
        }
        .disabled(viewModel.isProcessing)
    }
}
```

- [ ] **Step 3: 编译确认**

Run:
```bash
swift build
```

Expected: Build succeeds.

- [ ] **Step 4: Commit**

```bash
git add Sources/DesktopPet/SettingsView.swift Sources/DesktopPet/SettingsViewModel.swift
git commit -m "feat: settings panel for custom pet generation"
```

---

### Task 9: 连接生成结果到宠物窗口

**Files:**
- Modify: `Sources/DesktopPet/AppDelegate.swift`
- Modify: `Sources/DesktopPet/PetWindowManager.swift`
- Modify: `Sources/DesktopPet/PetScene.swift`

- [ ] **Step 1: 在 PetScene 中暴露加载方法**

修改 `Sources/DesktopPet/PetScene.swift`，在 `updateMood` 后添加：

```swift
func loadAtlas(from directory: URL) {
    try? petNode?.loadAnimations(from: directory)
}
```

- [ ] **Step 2: 在 PetWindowManager 中暴露加载方法**

修改 `Sources/DesktopPet/PetWindowManager.swift`，在 `updateMood` 后添加：

```swift
func loadCustomPet(from profile: PetProfile) {
    guard let atlasPath = profile.spriteAtlasDirectory else { return }
    scene?.loadAtlas(from: URL(fileURLWithPath: atlasPath))
}
```

- [ ] **Step 3: 在 AppDelegate 中传递生成回调**

修改 `Sources/DesktopPet/AppDelegate.swift` 中 `openSettings` 的设置视图初始化：

```swift
window.contentView = NSHostingView(rootView: SettingsView(
    onMoodChanged: { [weak self] mood in
        self?.petWindowManager?.updateMood(mood)
    },
    onPetGenerated: { [weak self] profile in
        self?.petWindowManager?.loadCustomPet(from: profile)
    }
))
```

- [ ] **Step 4: 编译确认**

Run:
```bash
swift build
```

Expected: Build succeeds.

- [ ] **Step 5: Commit**

```bash
git add Sources/DesktopPet/AppDelegate.swift Sources/DesktopPet/PetWindowManager.swift Sources/DesktopPet/PetScene.swift
git commit -m "feat: wire generated pet atlas into pet window"
```

---

### Task 10: 启动时恢复上次生成的宠物

**Files:**
- Modify: `Sources/DesktopPet/AppDelegate.swift`

- [ ] **Step 1: 修改 applicationDidFinishLaunching**

修改 `Sources/DesktopPet/AppDelegate.swift` 中的 `applicationDidFinishLaunching`：

```swift
func applicationDidFinishLaunching(_ notification: Notification) {
    petWindowManager = PetWindowManager()
    petWindowManager?.showWindow()
    setupStatusItem()

    if let profile = ProfileStore.shared.fetchActive() {
        petWindowManager?.loadCustomPet(from: profile)
    }
}
```

- [ ] **Step 2: 编译并运行验证**

Run:
```bash
swift build
swift run DesktopPet
```

Expected: 应用启动，显示默认宠物；打开设置，选择照片后状态变为"正在处理…"，处理成功后宠物替换为生成的 atlas 动画。

- [ ] **Step 3: Commit**

```bash
git add Sources/DesktopPet/AppDelegate.swift
git commit -m "feat: restore last generated pet on launch"
```

---

### Task 11: 编写单元测试

**Files:**
- Create: `Tests/DesktopPetTests/LocalSegmenterTests.swift`
- Create: `Tests/DesktopPetTests/AssetBuilderTests.swift`
- Create: `Tests/DesktopPetTests/CartoonizerTests.swift`

- [ ] **Step 1: 准备测试资源目录**

Run:
```bash
mkdir -p Tests/DesktopPetTests/Fixtures
```

- [ ] **Step 2: 编写 LocalSegmenterTests.swift**

创建 `Tests/DesktopPetTests/LocalSegmenterTests.swift`：

```swift
import XCTest
@testable import DesktopPet

final class LocalSegmenterTests: XCTestCase {
    func testSegmenterThrowsForMissingFile() async {
        let segmenter = LocalSegmenter()
        let url = URL(fileURLWithPath: "/nonexistent/image.png")
        let output = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try? FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

        do {
            _ = try await segmenter.segmentPet(from: url, outputDirectory: output)
            XCTFail("Expected error for missing file")
        } catch {
            XCTAssertTrue(error is SegmentationError || (error as NSError).domain == "NSCocoaErrorDomain")
        }
    }
}
```

- [ ] **Step 3: 编写 AssetBuilderTests.swift**

创建 `Tests/DesktopPetTests/AssetBuilderTests.swift`：

```swift
import XCTest
import UniformTypeIdentifiers
@testable import DesktopPet

final class AssetBuilderTests: XCTestCase {
    func testBuildAtlasProducesFrames() throws {
        let size = CGSize(width: 100, height: 100)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0, space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(origin: .zero, size: size))
        let image = context.makeImage()!

        let sourceURL = FileManager.default.temporaryDirectory.appendingPathComponent("test.png")
        let destination = CGImageDestinationCreateWithURL(sourceURL as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, image, nil)
        CGImageDestinationFinalize(destination)

        let outputDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)

        let builder = AssetBuilder()
        let atlas = try builder.buildAtlas(from: sourceURL, outputDirectory: outputDir)

        XCTAssertTrue(atlas.frameNames.contains("idle_1"))
        XCTAssertTrue(atlas.frameNames.contains("walk_2"))
    }
}
```

- [ ] **Step 4: 编写 CartoonizerTests.swift**

创建 `Tests/DesktopPetTests/CartoonizerTests.swift`：

```swift
import XCTest
import UniformTypeIdentifiers
@testable import DesktopPet

final class CartoonizerTests: XCTestCase {
    func testLocalFilterProducesOutput() async throws {
        let size = CGSize(width: 100, height: 100)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0, space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(red: 0, green: 1, blue: 0, alpha: 1))
        context.fill(CGRect(origin: .zero, size: size))
        let image = context.makeImage()!

        let sourceURL = FileManager.default.temporaryDirectory.appendingPathComponent("cartoon_input.png")
        let destination = CGImageDestinationCreateWithURL(sourceURL as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, image, nil)
        CGImageDestinationFinalize(destination)

        let cartoonizer = Cartoonizer()
        let output = try await cartoonizer.cartoonize(sourceURL, mode: .local)

        XCTAssertTrue(FileManager.default.fileExists(atPath: output.path))
    }
}
```

- [ ] **Step 5: 运行测试**

Run:
```bash
swift test
```

Expected: All tests pass.

- [ ] **Step 6: Commit**

```bash
git add Tests/DesktopPetTests/
git commit -m "test: add segmenter, asset builder, and cartoonizer tests"
```

---

### Task 12: 隐私与降级策略验证

**Files:**
- 无新增文件

- [ ] **Step 1: 确认本地优先数据流**

人工审查 `LocalSegmenter.segmentPet`、`Cartoonizer.cartoonize` 和 `AssetBuilder.buildAtlas`：
- 所有照片/视频默认只在本地写入 `~/Library/Application Support/DesktopPet/Cache/` 和 `Atlases/`。
- 仅在 `CartoonizerMode.cloud` 或 `.hybrid` 时才会调用 `callCloudAPI`。

- [ ] **Step 2: 确认云端降级路径**

审查 `Cartoonizer.cartoonize` 中 `.hybrid` 分支：当云端 API 抛出错误时，自动降级到本地滤镜。

- [ ] **Step 3: 检查权限**

`MediaPicker` 使用 `NSOpenPanel`，无需相册权限；用户显式选择文件后获得访问权。

- [ ] **Step 4: Commit**

```bash
git commit --allow-empty -m "docs: verify privacy and fallback paths for phase 2"
```

---

## 自我审查

### 1. Spec 覆盖度

对照设计文档 Phase 2 要求：

| 设计文档要求 | 对应任务 | 状态 |
|--------------|----------|------|
| 照片上传与本地预览 | Task 3（MediaPicker）、Task 8（预览缩略图 + 状态反馈） | ✅ 已实现 |
| 本地宠物分割（Vision / SAM Core ML） | Task 4 | ✅ 已实现（Vision 前景分割） |
| 云端卡通化 API 接入（可选开关） | Task 5、Task 8（Endpoint URL 输入框） | ✅ 已实现 |
| 生成 sprite atlas（idle、眨眼、走路） | Task 6、Task 7 | ✅ 已实现 |
| 替换默认宠物并持久化 | Task 2、Task 8、Task 9、Task 10 | ✅ 已实现 |
| 视频上传与处理 | Task 3（仅允许 `.image`） | ❌ 不在 Phase 2 范围，视频帧提取放到后续 phase |

### 2. 已知缺口与后续建议

| 缺口 | 原因 | 建议 |
|------|------|------|
| 视频帧提取 | Phase 2 仅支持照片；`MediaPicker` 已限制为 `.image` | 后续 phase 新增 `VideoFrameExtractor`（AVAssetImageGenerator），在选择后将视频第一帧写入临时 PNG，再送入现有 pipeline |
| 真正的卡通化效果 | 本地降级仅使用 `CIPhotoEffectTransfer` + `CIEdges`，效果有限 | 后续接入商业/开源云端 API 或 Core ML 风格迁移模型 |
| Sprite 动画质量 | 程序化生成的 atlas 只是对原图做简单形变/缩放 | 真正项目可接入设计师手绘素材或 Spine/Rive |
| 多张照片融合 | 当前只使用用户选择的单张图片 | 若用户上传 3–5 张，需新增多视角融合/选择最佳姿态逻辑 |

### 3. 占位符扫描

- 无 `TBD`、`TODO`、`implement later`。
- 所有代码步骤包含完整代码。
- 所有命令包含预期输出。

### 4. 类型一致性检查

- `CartoonizerMode` 在 `PetProfile.swift` 和 `Cartoonizer.swift`、`SettingsViewModel.swift` 中名称一致。
- `PetProfile.spriteAtlasDirectory` 使用字符串路径，与 `PetAtlasLoader.loadAnimations(from directory: URL)` 通过 `URL(fileURLWithPath:)` 转换保持一致。
- `PetNode.play(state:)` 的状态字符串 `"idle"`、`"blink"`、`"walk"` 与 `AssetBuilder.buildAtlas` 生成的 frame name 前缀一致。
- `PetAtlasLoader` 使用 `NSImage(contentsOf:)` + `SKTexture(image:)` 加载文件系统图片，与 SPM 命令行应用匹配。

### 5. 编译风险复查

- ✅ Package.swift 不再声明错误的实验性 SwiftData 特性。
- ✅ `PetScene.loadAtlas` 使用 `try?` 处理 `loadAnimations` 的 throwing 调用。
- ✅ `LocalSegmenter` 移除 force unwrap，使用 `result.allInstances`。
- ✅ `AssetBuilder` 使用 `CILanczosScaleTransform` 进行高质量缩放。
- ✅ 测试文件显式 `import UniformTypeIdentifiers`。
- ✅ `MediaPicker` 回调切回主线程，避免 UI 更新线程错误。

---

## 执行方式

Plan complete and saved to `docs/superpowers/plans/2026-06-12-desktop-pet-phase2.md`. Two execution options:

**1. Subagent-Driven (recommended)** - I dispatch a fresh subagent per task, review between tasks, fast iteration

**2. Inline Execution** - Execute tasks in this session using executing-plans, batch execution with checkpoints

Which approach would you like?
