import SwiftUI
import AppKit

/// The settings window: one page per topic.
struct SettingsView: View {
    /// Owned by `AppDelegate`, which also forwards the habit engine's state into it.
    @Bindable var viewModel: SettingsViewModel
    @State private var page: Int

    init(viewModel: SettingsViewModel, initialPage: Int = 0) {
        self.viewModel = viewModel
        _page = State(initialValue: initialPage)
    }

    var body: some View {
        TabView(selection: $page) {
            AppearanceTab(viewModel: viewModel)
                .tabItem { Label("外观", systemImage: "paintpalette") }
                .tag(0)
            BehaviourTab(viewModel: viewModel)
                .tabItem { Label("行为", systemImage: "figure.walk") }
                .tag(1)
            CareTab(viewModel: viewModel)
                .tabItem { Label("养成", systemImage: "heart") }
                .tag(2)
            GeneratorTab(viewModel: viewModel)
                .tabItem { Label("形象生成", systemImage: "wand.and.stars") }
                .tag(3)
            GeneralTab(viewModel: viewModel)
                .tabItem { Label("通用", systemImage: "gearshape") }
                .tag(4)
        }
        .frame(minWidth: 520, minHeight: 640)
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

                HStack {
                    Image(systemName: "minus.magnifyingglass").foregroundStyle(.secondary)
                    Slider(value: $preferences.scale, in: PetPreferences.scaleRange)
                    Image(systemName: "plus.magnifyingglass").foregroundStyle(.secondary)
                    Text("\(Int((preferences.scale * 100).rounded())) %")
                        .monospacedDigit()
                        .frame(width: 52, alignment: .trailing)
                }
                Text("也可以直接在宠物上双指捏合，或按住 ⌥ 滚动滚轮。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if abs(preferences.scale - 1) > 0.001 {
                    Button("恢复默认大小") { preferences.scale = 1 }
                }
            }

            Section("颜色") {
                if viewModel.canRecolorBody {
                    ColorPicker("身体颜色", selection: $viewModel.bodyColor, supportsOpacity: false)
                    Text("只改身体，脸、腮红和高光保持原样。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if preferences.bodyColorHex != nil {
                        Button("恢复默认颜色") { preferences.bodyColorHex = nil }
                    }
                } else {
                    Text("这个形象的身体颜色还不能单独改。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section("透明") {
                LabeledContent("不透明度") {
                    HStack {
                        Slider(value: $preferences.opacity, in: PetPreferences.opacityRange)
                        Text("\(Int((preferences.opacity * 100).rounded())) %")
                            .monospacedDigit()
                            .frame(width: 52, alignment: .trailing)
                    }
                }
            }

            if viewModel.canRefract {
                Section("玻璃") {
                    Toggle("折射身后的画面", isOn: $viewModel.refraction)
                    Text("像真玻璃一样，把身后的画面放大、折射。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if viewModel.refraction, WindowServerGlass.isSupported {
                        Toggle("改用屏幕录制来画", isOn: $preferences.glassUsesScreenCapture)
                        Text("平时由系统直接折射身后的画面，不需要任何权限。只有玻璃显示不正常时才需要打开这一项。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if viewModel.refraction, viewModel.glassReadsTheScreen, !viewModel.screenCaptureAllowed {
                        HStack {
                            Text("需要“屏幕录制”权限。画面只用来画宠物本身，不会保存或上传。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Button("打开系统设置") { ScreenCaptureAccess.openSystemSettings() }
                                .controlSize(.small)
                        }
                    }
                }
            }

            Section("窗口") {
                Toggle("始终置顶", isOn: $preferences.alwaysOnTop)
            }
        }
        .formStyle(.grouped)
        .onAppear { viewModel.reloadCharacters() }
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
                Toggle("跟着作息", isOn: $preferences.keepsHours)
                Text("傍晚会打哈欠、少走动；深夜十分钟没人理它就会打盹，碰它一下就醒。")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                LabeledContent("活跃程度") {
                    HStack {
                        Text("安静").foregroundStyle(.secondary)
                        Slider(value: $preferences.activity, in: PetPreferences.activityRange)
                        Text("爱动").foregroundStyle(.secondary)
                    }
                }

                LabeledContent("活动范围") {
                    HStack {
                        Slider(value: $preferences.roamRadius, in: PetPreferences.roamRadiusRange)
                        Text("\(Int(preferences.roamRadius)) 点")
                            .monospacedDigit()
                            .frame(width: 64, alignment: .trailing)
                    }
                }
            }

            Section("说话") {
                Toggle("用气泡说话", isOn: $preferences.showMessages)
                Text("饿了、困了、该喂食的时候，它会在头顶上说话。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("声音") {
                Toggle("音效", isOn: $preferences.soundEnabled)
                LabeledContent("音量") {
                    HStack {
                        Slider(value: $preferences.soundVolume, in: 0...1)
                        Text("\(Int((preferences.soundVolume * 100).rounded())) %")
                            .monospacedDigit()
                            .frame(width: 52, alignment: .trailing)
                    }
                }
                .disabled(!preferences.soundEnabled)
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - 养成

private struct CareTab: View {
    @Bindable var viewModel: SettingsViewModel

    var body: some View {
        @Bindable var preferences = viewModel.preferences
        Form {
            Section("性格") {
                Picker("性格", selection: $viewModel.personality) {
                    ForEach(Personality.allCases) { personality in
                        Text(personality.displayName).tag(personality)
                    }
                }
                .pickerStyle(.segmented)
                Text(viewModel.personality.summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("需求") {
                LabeledContent("变化速度") {
                    HStack {
                        Text("慢").foregroundStyle(.secondary)
                        Slider(value: $preferences.needsRate, in: PetPreferences.needsRateRange)
                        Text("快").foregroundStyle(.secondary)
                    }
                }
            }

            Section("现在的状态") {
                NeedRow(title: "饱腹", value: 1 - viewModel.needs.hunger)
                NeedRow(title: "精力", value: viewModel.needs.energy)
                NeedRow(title: "心情", value: viewModel.needs.happiness)
                NeedRow(title: "健康", value: viewModel.needs.health)
                LabeledContent("情绪") {
                    Text(viewModel.needs.mood.displayName)
                }

                HStack {
                    ForEach(CareAction.allCases) { action in
                        Button { viewModel.care(action) } label: {
                            Label(action.title, systemImage: action.symbol)
                                .frame(maxWidth: .infinity)
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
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
        .formStyle(.grouped)
        .disabled(viewModel.isProcessing)
    }
}

// MARK: - 通用

private struct GeneralTab: View {
    @Bindable var viewModel: SettingsViewModel

    var body: some View {
        @Bindable var preferences = viewModel.preferences
        Form {
            Section("启动") {
                Toggle("登录 Mac 时自动启动", isOn: $preferences.launchAtLogin)
            }
        }
        .formStyle(.grouped)
    }
}
