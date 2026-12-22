import SwiftUI
import AppKit

/// The settings window: one page per topic.
struct SettingsView: View {
    /// The pages, in order. `--settings 2` opens the one with that number.
    enum Page: Int { case looks, behaviour, files, care, generator, general }

    /// Owned by `AppDelegate`, which also forwards the habit engine's state into it.
    @Bindable var viewModel: SettingsViewModel
    @State private var page: Int

    init(viewModel: SettingsViewModel, initialPage: Int = 0) {
        self.viewModel = viewModel
        _page = State(initialValue: initialPage)
    }

    var body: some View {
        TabView(selection: $page) {
            tab(AppearanceTab(viewModel: viewModel), "外观", "paintpalette", .looks)
            tab(BehaviourTab(viewModel: viewModel), "行为", "figure.walk", .behaviour)
            tab(FilesTab(viewModel: viewModel), "吃文件", "doc", .files)
            tab(CareTab(viewModel: viewModel), "养成", "heart", .care)
            tab(GeneratorTab(viewModel: viewModel), "形象生成", "wand.and.stars", .generator)
            tab(GeneralTab(viewModel: viewModel), "通用", "gearshape", .general)
        }
        .frame(minWidth: 540, minHeight: 480)
    }

    private func tab(_ content: some View, _ title: String, _ symbol: String, _ page: Page) -> some View {
        content
            .formStyle(.grouped)
            .tabItem { Label(title, systemImage: symbol) }
            .tag(page.rawValue)
    }
}

// MARK: - Rows used on several pages

/// A few words on the setting above it.
private struct Hint: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).font(.caption).foregroundStyle(.secondary)
    }
}

/// A slider with what it is set to beside it.
private struct SliderRow: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let shown: String

    var body: some View {
        LabeledContent(title) {
            HStack {
                Slider(value: $value, in: range)
                Text(shown).monospacedDigit().frame(width: 60, alignment: .trailing)
            }
        }
    }

    static func percent(_ value: Double) -> String { "\(Int((value * 100).rounded())) %" }
}

/// A slider between two words, for what has no number worth showing.
private struct ScaleRow: View {
    let title: String
    let low: String
    let high: String
    @Binding var value: Double
    let range: ClosedRange<Double>

    var body: some View {
        LabeledContent(title) {
            HStack {
                Text(low).foregroundStyle(.secondary)
                Slider(value: $value, in: range)
                Text(high).foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - 外观

private struct AppearanceTab: View {
    @Bindable var viewModel: SettingsViewModel

    var body: some View {
        @Bindable var preferences = viewModel.preferences
        Form {
            Section("形象") {
                Picker("显示", selection: $viewModel.selectedCharacterID) {
                    ForEach(viewModel.characters) { character in
                        Text(character.manifest.displayName).tag(character.id)
                    }
                }
                .onChange(of: viewModel.selectedCharacterID) { _, id in
                    viewModel.selectCharacter(id)
                }
            }

            Section("大小") {
                Picker("快捷选择", selection: $preferences.scale) {
                    ForEach(PetWindowController.scales, id: \.self) { scale in
                        Text(Self.name(for: scale)).tag(Double(scale))
                    }
                }
                .pickerStyle(.segmented)
                SliderRow(title: "自由调节", value: $preferences.scale, range: PetPreferences.scaleRange,
                          shown: SliderRow.percent(preferences.scale))
                Hint("也可以直接在宠物上双指捏合，或按住 ⌥ 滚动滚轮。")
            }

            Section("身体") {
                if viewModel.canRecolorBody {
                    LabeledContent("颜色") {
                        HStack {
                            if preferences.bodyColorHex != nil {
                                Button("恢复默认") { preferences.bodyColorHex = nil }.controlSize(.small)
                            }
                            ColorPicker("颜色", selection: $viewModel.bodyColor, supportsOpacity: false).labelsHidden()
                        }
                    }
                } else {
                    Hint("这个形象的身体颜色还不能单独改。")
                }
                SliderRow(title: "不透明度", value: $preferences.opacity, range: PetPreferences.opacityRange,
                          shown: SliderRow.percent(preferences.opacity))
                if viewModel.canRefract { glass }
            }
        }
        .onAppear { viewModel.reloadCharacters() }
    }

    @ViewBuilder private var glass: some View {
        @Bindable var preferences = viewModel.preferences
        Toggle("像玻璃一样折射身后的画面", isOn: $viewModel.refraction)
        if viewModel.refraction, WindowServerGlass.isSupported {
            Toggle("改用屏幕录制来画玻璃", isOn: $preferences.glassUsesScreenCapture)
            Hint("平时不需要任何权限。只有玻璃显示不正常时才需要打开这一项。")
        }
        if viewModel.refraction, viewModel.glassReadsTheScreen, !viewModel.screenCaptureAllowed {
            HStack {
                Hint("需要“屏幕录制”权限。画面只用来画宠物本身，不会保存或上传。")
                Button("打开系统设置") { ScreenCaptureAccess.openSystemSettings() }
                    .controlSize(.small)
            }
        }
    }

    private static func name(for scale: CGFloat) -> String {
        switch scale {
        case 0.75: return "小"
        case 1: return "中"
        case 1.25: return "大"
        case 1.5: return "特大"
        default: return "\(Int((scale * 100).rounded()))%"
        }
    }
}

// MARK: - 行为

private struct BehaviourTab: View {
    @Bindable var viewModel: SettingsViewModel

    var body: some View {
        @Bindable var preferences = viewModel.preferences
        Form {
            Section("走动") {
                Toggle("在附近走动", isOn: $preferences.roamingEnabled)
                Group {
                    ScaleRow(title: "活跃程度", low: "安静", high: "爱动", value: $preferences.activity, range: PetPreferences.activityRange)
                    SliderRow(title: "活动范围", value: $preferences.roamRadius, range: PetPreferences.roamRadiusRange,
                              shown: "\(Int(preferences.roamRadius)) 点")
                }
                .disabled(!preferences.roamingEnabled)
            }

            Section("作息") {
                Toggle("跟着作息", isOn: $preferences.keepsHours)
                Hint("傍晚会打哈欠、少走动；深夜十分钟没人理它就会打盹，碰它一下就醒。")
            }
        }
    }
}

// MARK: - 吃文件

private struct FilesTab: View {
    @Bindable var viewModel: SettingsViewModel

    var body: some View {
        @Bindable var preferences = viewModel.preferences
        Form {
            Section("消化完以后") {
                Picker("文件去哪里", selection: $viewModel.digestedToFolder) {
                    Text("废纸篓").tag(false)
                    Text("指定文件夹").tag(true)
                }
                .pickerStyle(.segmented)
                if viewModel.digestedToFolder {
                    LabeledContent("送到") {
                        HStack {
                            if let folder = viewModel.digestedFolder {
                                Image(nsImage: NSWorkspace.shared.icon(forFile: folder.path)).resizable().frame(width: 18, height: 18)
                                Text(FileManager.default.displayName(atPath: folder.path)).lineLimit(1).truncationMode(.middle).help(folder.path)
                            } else {
                                Label("文件夹找不到了", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                            }
                            Button("更改…") { viewModel.chooseFolder() }.controlSize(.small)
                        }
                    }
                    Hint("文件会被移过去。那里有同名文件时自动加编号，不会覆盖。")
                }
            }

            Section("消化速度") {
                Picker("一个文件要", selection: $preferences.digestionTime) {
                    ForEach(PetPreferences.digestionTimes, id: \.self) { Text(Self.name(for: $0)).tag($0) }
                }
                Hint("只影响之后吃的文件。")
            }

            Section("肚子里") {
                if viewModel.meals.isEmpty {
                    Hint("空空的。把文件拖到宠物身上喂它，一次最多装 \(Stomach.capacity) 个。")
                } else {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        VStack(spacing: 10) {
                            ForEach(viewModel.meals) { meal in row(meal, at: context.date) }
                        }
                    }
                    Hint("文件由宠物保管，“吐出来”会放回原处，关掉应用也不会丢。外接磁盘上的文件例外：消化完才会离开原处。")
                }
            }
        }
    }

    private func row(_ meal: Stomach.Meal, at now: Date) -> some View {
        HStack {
            Image(nsImage: NSWorkspace.shared.icon(forFile: meal.current.path)).resizable().frame(width: 22, height: 22)
            Text(meal.name).lineLimit(1).truncationMode(.middle)
            Spacer()
            ProgressView(value: 1 - meal.remaining(at: now) / max(meal.duration, 1)).frame(width: 110)
            Button("吐出来") { viewModel.onSpitOut?(meal.id) }.controlSize(.small)
        }
    }

    private static func name(for seconds: Double) -> String {
        switch seconds {
        case ..<60: return "\(Int(seconds)) 秒"
        case ..<3600: return "\(Int(seconds / 60)) 分钟"
        default: return "\(Int(seconds / 3600)) 小时"
        }
    }
}

// MARK: - 养成

private struct CareTab: View {
    @Bindable var viewModel: SettingsViewModel

    var body: some View {
        @Bindable var preferences = viewModel.preferences
        Form {
            Section("现在的状态") {
                LabeledContent("情绪") { Text(viewModel.needs.mood.displayName) }
                NeedRow(title: "饱腹", value: 1 - viewModel.needs.hunger)
                NeedRow(title: "精力", value: viewModel.needs.energy)
                NeedRow(title: "心情", value: viewModel.needs.happiness)
                NeedRow(title: "健康", value: viewModel.needs.health)
                HStack {
                    ForEach(CareAction.allCases) { action in
                        Button { viewModel.care(action) } label: {
                            Label(action.title, systemImage: action.symbol)
                                .frame(maxWidth: .infinity)
                        }
                    }
                }
            }

            Section("性格") {
                Picker("性格", selection: $viewModel.personality) {
                    ForEach(Personality.allCases) { personality in
                        Text(personality.displayName).tag(personality)
                    }
                }
                .pickerStyle(.segmented)
                Hint(viewModel.personality.summary)
                ScaleRow(title: "饿和困来得", low: "慢", high: "快", value: $preferences.needsRate, range: PetPreferences.needsRateRange)
            }
        }
    }
}

private struct NeedRow: View {
    let title: String
    let value: Double

    var body: some View {
        LabeledContent(title) {
            ProgressView(value: min(max(value, 0), 1))
                .tint(value < 0.3 ? .orange : .green)
                .frame(width: 200)
        }
    }
}

private extension Personality {
    var summary: String {
        switch self {
        case .playful: return "活泼：饿得快、精力恢复快，要多陪它玩。"
        case .lazy: return "慵懒：饿得慢、精力掉得慢，容易犯困。"
        case .clingy: return "黏人：心情掉得快，最需要陪，一陪就开心。"
        case .independent: return "独立：心情掉得慢，自己待着也没事。"
        }
    }
}

// MARK: - 形象生成

private struct GeneratorTab: View {
    @Bindable var viewModel: SettingsViewModel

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
                        .foregroundStyle(viewModel.statusMessage.hasPrefix("生成失败") ? Color.red : Color.secondary)
                }
            }
        }
        .disabled(viewModel.isProcessing)
    }
}

// MARK: - 通用

private struct GeneralTab: View {
    @Bindable var viewModel: SettingsViewModel

    var body: some View {
        @Bindable var preferences = viewModel.preferences
        Form {
            Section("应用") {
                Toggle("登录 Mac 时自动启动", isOn: $preferences.launchAtLogin)
                Toggle("始终显示在最前面", isOn: $preferences.alwaysOnTop)
            }

            Section("说话") {
                Toggle("用气泡说话", isOn: $preferences.showMessages)
                Hint("饿了、困了、吃了东西的时候，它会在头顶上说话。")
            }

            Section("声音") {
                Toggle("音效", isOn: $preferences.soundEnabled)
                SliderRow(title: "音量", value: $preferences.soundVolume, range: 0...1,
                          shown: SliderRow.percent(preferences.soundVolume))
                    .disabled(!preferences.soundEnabled)
            }
        }
    }
}
