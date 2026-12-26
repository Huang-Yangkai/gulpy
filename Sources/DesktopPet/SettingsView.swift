import SwiftUI
import AppKit

/// The settings window: the pet and the pages down the side, the page beside them.
struct SettingsView: View {
    /// The pages, in order. `--settings 2` opens the one with that number.
    enum Page: Int, CaseIterable, Identifiable {
        case looks, behaviour, files, care, general

        var id: Int { rawValue }

        var title: String {
            switch self {
            case .looks: return "外观"
            case .behaviour: return "行为"
            case .files: return "吃文件"
            case .care: return "养成"
            case .general: return "通用"
            }
        }

        /// Whether it is about one slime; the others are about all of them.
        var isAboutOne: Bool { self == .looks || self == .files }

        var symbol: String {
            switch self {
            case .looks: return "paintpalette.fill"
            case .behaviour: return "figure.walk"
            case .files: return "doc.fill"
            case .care: return "heart.fill"
            case .general: return "gearshape.fill"
            }
        }

        var colour: Color {
            switch self {
            case .looks: return .purple
            case .behaviour: return .orange
            case .files: return .blue
            case .care: return .pink
            case .general: return .gray
            }
        }
    }

    /// Owned by `AppDelegate`, which also forwards the habit engine's state into it.
    @Bindable var viewModel: SettingsViewModel
    @State private var page: Page

    init(viewModel: SettingsViewModel, initialPage: Int = 0) {
        self.viewModel = viewModel
        _page = State(initialValue: Page(rawValue: initialPage) ?? .looks)
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider().ignoresSafeArea()
            VStack(alignment: .leading, spacing: 0) {
                // In line with the window's buttons, where the title would be.
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(page.title).font(.title2.bold())
                    if viewModel.slimes.count > 1, page != .general {
                        Text(page.isAboutOne ? "只管「\(viewModel.name(of: viewModel.preferences))」" : "所有史莱姆共用")
                            .font(.callout).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                .padding(.horizontal, 24).padding(.top, 14)
                content.formStyle(.grouped).scrollContentBackground(.hidden)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color(nsColor: .windowBackgroundColor).ignoresSafeArea())
            .ignoresSafeArea(edges: .top)
        }
        .frame(minWidth: 660, minHeight: 510)
        .onAppear { viewModel.reloadCharacters() }
    }

    @ViewBuilder private var content: some View {
        switch page {
        case .looks: AppearancePage(viewModel: viewModel)
        case .behaviour: BehaviourPage(viewModel: viewModel)
        case .files: FilesPage(viewModel: viewModel)
        case .care: CarePage(viewModel: viewModel)
        case .general: GeneralPage(viewModel: viewModel)
        }
    }

    private var sidebar: some View {
        VStack(spacing: 0) {
            VStack(spacing: 2) {
                PetPortrait(character: viewModel.activeCharacter, mood: viewModel.needs.mood, colour: viewModel.preferences.bodyColor)
                    .frame(width: 112, height: 92)
                Text(viewModel.name(of: viewModel.preferences)).font(.headline).lineLimit(1).padding(.horizontal, 10)
                if viewModel.preferences.careEnabled {
                    Text(viewModel.needs.mood.displayName).font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(.top, 34)
            .padding(.bottom, 8)
            SlimePicker(viewModel: viewModel).padding(.bottom, 12)

            VStack(spacing: 2) {
                ForEach(Page.allCases) { item in
                    SidebarRow(page: item, isChosen: item == page) { page = item }
                }
            }
            .padding(.horizontal, 10)
            Spacer(minLength: 10)
            MemoryLine(count: viewModel.slimes.filter(viewModel.isOut).count).padding(.bottom, 12)
        }
        .frame(width: 180)
        .background(SidebarMaterial().ignoresSafeArea())
        .ignoresSafeArea(edges: .top)
    }
}

/// The slimes side by side, to choose which one the settings are about, and a way to have another.
private struct SlimePicker: View {
    @Bindable var viewModel: SettingsViewModel

    /// As many as fit side by side in the sidebar, and rows to be seen without scrolling.
    private static let columns = 4, rows: CGFloat = 2.5, rowHeight: CGFloat = 38

    var body: some View {
        VStack(spacing: 6) {
            if viewModel.slimes.count > 1 { grid }
            Button { viewModel.addSlime() } label: { Label("再来一只", systemImage: "plus") }.controlSize(.small)
        }
    }

    @ViewBuilder private var grid: some View {
        let count = viewModel.slimes.count
        // Centred while they fit in one row.
        let columns = Array(repeating: GridItem(.fixed(Self.rowHeight), spacing: 2), count: min(count, Self.columns))
        let rows = CGFloat((count + Self.columns - 1) / Self.columns)
        ScrollViewReader { scroller in
            ScrollView {
                LazyVGrid(columns: columns, spacing: 0) {
                    ForEach(viewModel.slimes) { tile($0).id($0.id) }
                }
            }
            .scrollDisabled(rows <= Self.rows)
            .frame(height: min(rows, Self.rows) * Self.rowHeight)
            .onChange(of: viewModel.chosenID, initial: true) { _, id in scroller.scrollTo(id) }
        }
    }

    private func tile(_ slime: Slime) -> some View {
        let isChosen = slime.id == viewModel.chosen?.id, isOut = viewModel.isOut(slime)
        let name = viewModel.name(of: slime.preferences) + (isOut ? "" : "（已隐藏）")
        return Button { viewModel.chosenID = slime.id } label: {
            PetPortrait(character: viewModel.activeCharacter, mood: .happy, colour: slime.preferences.bodyColor)
                .frame(width: 32, height: 28)
                .opacity(isOut ? 1 : 0.35)
                .padding(3)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isChosen ? Color.accentColor.opacity(0.28) : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu { Button(isOut ? "隐藏" : "叫出来") { viewModel.onSetOut?(slime, !isOut) } }
        .help(name)
        .accessibilityLabel(name)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}

/// How much memory the app takes, all slimes and this window together: they share too much for
/// there to be a figure for each.
private struct MemoryLine: View {
    let count: Int

    var body: some View {
        TimelineView(.periodic(from: .now, by: 2)) { _ in
            if let bytes = MemoryUse.now {
                Label("内存 \(bytes / 1_048_576) MB" + (count > 1 ? " · \(count) 只" : ""), systemImage: "memorychip")
                    .font(.caption).monospacedDigit().foregroundStyle(.secondary)
            }
        }
        .help("所有史莱姆加上这个设置窗口一共用的内存，和“活动监视器”里显示的一样")
    }
}

private struct SidebarRow: View {
    let page: SettingsView.Page
    let isChosen: Bool
    let choose: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: choose) {
            HStack(spacing: 9) {
                IconTile(symbol: page.symbol, colour: page.colour)
                Text(page.title)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .contentShape(Rectangle())
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isChosen ? AnyShapeStyle(Color.accentColor.opacity(0.28)) : AnyShapeStyle(Color.primary.opacity(isHovered ? 0.07 : 0))))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}

/// A white symbol on a small coloured tile.
private struct IconTile: View {
    let symbol: String
    let colour: Color

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 22, height: 22)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(colour.gradient))
    }
}

/// The window's own sidebar look, with what is behind the window showing faintly.
private struct SidebarMaterial: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .sidebar
        return view
    }
    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

// MARK: - Rows used on several pages

/// A setting's name with a few words on it underneath.
private struct Named: View {
    let title: String
    let note: String?
    init(_ title: String, _ note: String? = nil) {
        self.title = title
        self.note = note
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
            if let note {
                Text(note).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// A slider, between two symbols or words if they say more than a number, else with what it is set to.
private struct SliderRow: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var note: String? = nil
    var low: String? = nil
    var high: String? = nil
    var shown: String? = nil

    var body: some View {
        LabeledContent {
            HStack(spacing: 8) {
                if let low { Text(low).font(.caption).foregroundStyle(.secondary) }
                Slider(value: $value, in: range).labelsHidden().accessibilityLabel(title)
                if let high { Text(high).font(.caption).foregroundStyle(.secondary) }
                if let shown { Text(shown).monospacedDigit().foregroundStyle(.secondary).frame(width: 52, alignment: .trailing) }
            }
            .frame(width: 250)
        } label: {
            Named(title, note)
        }
    }

    static func percent(_ value: Double) -> String { "\(Int((value * 100).rounded())) %" }
}

// MARK: - 外观

private struct AppearancePage: View {
    @Bindable var viewModel: SettingsViewModel
    @State private var isLettingGo = false

    var body: some View {
        @Bindable var preferences = viewModel.preferences
        Form {
            if viewModel.slimes.count > 1 {
                Section {
                    TextField("名字", text: Binding(get: { preferences.name ?? "" }, set: { preferences.name = $0.isEmpty ? nil : $0 }),
                              prompt: Text(viewModel.activeCharacter?.manifest.displayName ?? ""))
                }
            }
            Section {
                Toggle(isOn: $viewModel.isOut) {
                    Named("显示在桌面上", "关掉只是先收起来，样子、设置和肚子里的东西都留着，随时能再叫出来")
                }
            }
            // With only one to choose from there is nothing to choose.
            if viewModel.characters.count > 1 {
                Section {
                    Picker("形象", selection: $viewModel.selectedCharacterID) {
                        ForEach(viewModel.characters) { character in
                            Text(character.manifest.displayName).tag(character.id)
                        }
                    }
                    .onChange(of: viewModel.selectedCharacterID) { _, id in
                        viewModel.selectCharacter(id)
                    }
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
                          note: "也可以在宠物上双指捏合", shown: SliderRow.percent(preferences.scale))
            }

            Section("身体") {
                if viewModel.canRecolorBody {
                    LabeledContent("颜色") { ColourSwatches(viewModel: viewModel) }
                } else {
                    Named("颜色", "这个形象的身体颜色还不能单独改").foregroundStyle(.secondary)
                }
                if viewModel.canRefract, viewModel.refraction {
                    SliderRow(title: "颜色浓度", value: $preferences.colourDepth, range: 0...1,
                              note: "越淡越像清水，越浓越像果冻", shown: SliderRow.percent(preferences.colourDepth))
                }
                SliderRow(title: "不透明度", value: $preferences.opacity, range: PetPreferences.opacityRange,
                          shown: SliderRow.percent(preferences.opacity))
            }

            if viewModel.canRefract { glass }

            if let slime = viewModel.chosen, !slime.isFirst { lettingGo(slime) }
        }
    }

    private var glass: some View {
        @Bindable var preferences = viewModel.preferences
        return Section(viewModel.slimes.count > 1 ? "玻璃（所有史莱姆共用）" : "玻璃") {
            Toggle(isOn: $viewModel.refraction) { Named("玻璃质感", "像放大镜一样折射身后的画面") }
            if viewModel.refraction, WindowServerGlass.isSupported {
                Toggle(isOn: $preferences.glassUsesScreenCapture) {
                    Named("用屏幕录制来画", "只有玻璃显示不正常时才需要打开")
                }
            }
            if viewModel.refraction, viewModel.glassReadsTheScreen, !viewModel.screenCaptureAllowed {
                LabeledContent {
                    Button("打开系统设置") { ScreenCaptureAccess.openSystemSettings() }
                } label: {
                    Label { Named("需要“屏幕录制”权限", "画面只用来画宠物，不会保存或上传") } icon: {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    }
                }
            }
        }
    }

    private func lettingGo(_ slime: Slime) -> some View {
        let name = viewModel.name(of: slime.preferences)
        return Section {
            LabeledContent {
                Button("送走…", role: .destructive) { isLettingGo = true }
            } label: {
                Named("送走「\(name)」", "肚子里的文件会先放回原处")
            }
            .confirmationDialog("要送走「\(name)」吗？", isPresented: $isLettingGo) {
                Button("送走", role: .destructive) { viewModel.onRemoveSlime?(slime) }
                Button("留下", role: .cancel) {}
            } message: {
                Text("它的名字、颜色和文件去处都不会保留。肚子里的文件会先放回原处。只是暂时不想看到它，关掉上面的“显示在桌面上”就行。")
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

/// A few colours to pick from, the pet's own first, and a well for any other.
private struct ColourSwatches: View {
    @Bindable var viewModel: SettingsViewModel

    var body: some View {
        let chosen = viewModel.preferences.bodyColorHex
        let own = viewModel.activeCharacter?.manifest.tintBaseColor ?? "#FFFFFF"
        HStack(spacing: 9) {
            swatch("原色", own, isChosen: chosen == nil) { viewModel.preferences.bodyColorHex = nil }
            ForEach(SlimeRoster.colours, id: \.hex) { colour in
                swatch(colour.name, colour.hex, isChosen: chosen == colour.hex) { viewModel.preferences.bodyColorHex = colour.hex }
            }
            Divider().frame(height: 18)
            ColorPicker("其他颜色", selection: $viewModel.bodyColor, supportsOpacity: false).labelsHidden().help("其他颜色")
        }
    }

    private func swatch(_ name: String, _ hex: String, isChosen: Bool, choose: @escaping () -> Void) -> some View {
        Button(action: choose) {
            Circle()
                .fill(Color(nsColor: NSColor(hex: hex) ?? .white).gradient)
                .frame(width: 20, height: 20)
                .padding(3)
                .overlay(Circle().strokeBorder(isChosen ? Color.accentColor : .clear, lineWidth: 2))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(name)
        .accessibilityLabel(name)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}

// MARK: - 行为

private struct BehaviourPage: View {
    @Bindable var viewModel: SettingsViewModel

    var body: some View {
        @Bindable var preferences = viewModel.preferences
        Form {
            Section("走动") {
                Toggle(isOn: $preferences.roamingEnabled) { Named("在附近走动", "关掉就一直待在原地") }
                Group {
                    SliderRow(title: "活跃程度", value: $preferences.activity, range: PetPreferences.activityRange, low: "安静", high: "爱动")
                    SliderRow(title: "活动范围", value: $preferences.roamRadius, range: PetPreferences.roamRadiusRange, low: "近", high: "远")
                }
                .disabled(!preferences.roamingEnabled)
                Toggle(isOn: $preferences.climbs) { Named("爬窗口", "坐到别的窗口顶上，跟着窗口走；也可以拎起来放上去") }
                if viewModel.slimes.count > 1 {
                    Toggle(isOn: $preferences.visits) { Named("互相串门", "会去找别的史莱姆打招呼、推推挤挤、靠着打盹") }
                        .disabled(!preferences.roamingEnabled)
                    Toggle(isOn: $preferences.collides) { Named("互相碰撞", "走路会被别的史莱姆挡住，甩出去能把它撞开") }
                }
            }

            Section("地面") {
                Toggle(isOn: $preferences.groundIsFixed) { Named("固定地面", "拎到哪里松手都会落回地面；关掉就是放到哪站在哪") }
                if preferences.groundIsFixed {
                    SliderRow(title: "地面高度", value: $preferences.groundHeight, range: PetPreferences.groundHeightRange,
                              note: "拖动时它们会跟着移动", low: "低", high: "高")
                }
                SliderRow(title: "摩擦力", value: $preferences.groundFriction, range: 0...1,
                          note: "越滑，甩出去溜得越远", low: "滑", high: "涩")
            }

            Section("作息") {
                Toggle(isOn: $preferences.keepsHours) { Named("跟着作息", "傍晚打哈欠、少走动；深夜没人理就打盹，碰一下就醒") }
            }

            Section("感知") {
                Toggle(isOn: $preferences.sensesMac) { Named("感觉得到电脑", "快没电会蔫，电脑一直很忙会冒汗，磁盘快满会撑得圆滚滚") }
            }

            Section("打扮") {
                Toggle(isOn: $preferences.dressesUp) { Named("过节打扮", "圣诞节前后会戴上小红帽") }
            }
        }
    }
}

// MARK: - 吃文件

private struct FilesPage: View {
    @Bindable var viewModel: SettingsViewModel

    var body: some View {
        @Bindable var preferences = viewModel.preferences
        Form {
            // Files that are sent on do not stay; there may be some left from before.
            if viewModel.job == .trash || !viewModel.meals.isEmpty { belly }

            if !viewModel.held.isEmpty {
                Section("替你拿着") {
                    ForEach(viewModel.held) { bundle in
                        LabeledContent {
                            Button("放下") { viewModel.onLetGo?(bundle.id) }
                        } label: {
                            Text(bundle.name).lineLimit(1).truncationMode(.middle)
                        }
                    }
                }
            }

            Section {
                Picker("喂它的文件", selection: $viewModel.job) {
                    Text("删除").tag(Job.trash)
                    Text("送到文件夹").tag(Job.folder)
                    Text("认字").tag(Job.read)
                    Text("打包").tag(Job.pack)
                    Text("先拿着").tag(Job.hold)
                }
                .pickerStyle(.segmented)
                switch viewModel.job {
                case .folder:
                    folder
                    Toggle(isOn: $preferences.sendsCopies) { Named("复制一份送过去", "原来的文件留在原处，不移动") }
                case .trash:
                    Picker(selection: $preferences.digestionTime) {
                        ForEach(PetPreferences.digestionTimes, id: \.self) { Text(Self.name(for: $0)).tag($0) }
                    } label: {
                        Named("消化一个要多久", "消化完进废纸篓。只影响之后吃的文件")
                    }
                case .read, .pack, .hold: EmptyView()
                }
            } header: {
                Text("吃下去之后")
            } footer: {
                Text(Self.note(on: viewModel.job))
                    .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            Section("下载") {
                Toggle(isOn: $preferences.asksAboutDownloads) {
                    Named("来了新下载就问我", "叼着探头，问你留着、归档还是删除。你不点就原样留着")
                }
                if preferences.asksAboutDownloads {
                    if viewModel.seesDownloads == false {
                        LabeledContent {
                            Button("去打开…") {
                                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders")!)
                            }
                        } label: {
                            Label { Named("看不到“下载”文件夹", "在系统设置里允许 Gulpy，再把上面的开关关掉重开") } icon: {
                                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                            }
                        }
                    }
                    LabeledContent {
                        Button(viewModel.downloadsFolder == nil ? "选择…" : "更改…") { viewModel.chooseDownloadsFolder() }
                    } label: {
                        Named("归档到", viewModel.downloadsFolder.map { FileManager.default.displayName(atPath: $0.path) } ?? "还没选，第一次归档时会问你")
                    }
                }
            }

            if let keepsakes = viewModel.keepsakes {
                Section("文字和链接") {
                    LabeledContent {
                        Button("全部忘掉") { keepsakes.forgetAll() }.disabled(keepsakes.items.isEmpty)
                    } label: {
                        Named(keepsakes.items.isEmpty ? "还没记住什么" : "记着 \(keepsakes.items.count) 条",
                              "把选中的文字或链接拖给任何一只，之后右键它就能再复制。最多 \(Keepsakes.limit) 条，只存在这台 Mac 上")
                    }
                }
            }
        }
    }

    private static func note(on job: Job) -> String {
        switch job {
        case .trash: return "没消化完的文件由宠物保管，吐出来会放回原处，关掉应用也不会丢。外接磁盘上的文件例外，消化完才会离开原处。"
        case .folder: return "把文件拖到它嘴边，马上就送到，一次多少个都行。"
        case .read: return "喂它截图或照片，它会认出里面的字并帮你复制好。图片不动，也不会上传。"
        case .pack: return "喂它文件，它会在旁边放一个压缩包；喂它压缩包，就帮你解开。原来的文件不动。"
        case .hold: return "把文件交给它拿着，到了要用的地方，从它肚子里拖出来就行；一起拖进去的会一起出来，最多拿 \(Stomach.capacity) 份。在拖出来之前，文件一直留在原处。"
        }
    }

    private var belly: some View {
        Section("肚子里") {
            if viewModel.meals.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "tray").font(.title).foregroundStyle(.tertiary)
                    Text("肚子空空的")
                    Text("把文件拖到宠物嘴边喂它，一次最多装 \(Stomach.capacity) 个").font(.caption).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
            } else {
                ForEach(viewModel.meals) { meal in
                    TimelineView(.periodic(from: .now, by: 1)) { row(meal, at: $0.date) }
                }
            }
        }
    }

    private var folder: some View {
        LabeledContent {
            Button("更改…") { viewModel.chooseFolder() }
        } label: {
            if let folder = viewModel.digestedFolder {
                HStack(spacing: 8) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: folder.path)).resizable().frame(width: 26, height: 26)
                    Named(FileManager.default.displayName(atPath: folder.path), "同名文件会自动加编号，不会覆盖").lineLimit(1)
                }
                .help(folder.path)
            } else {
                Label { Named("文件夹找不到了", "重新选一个，它才肯吃") } icon: {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
            }
        }
    }

    private func row(_ meal: Stomach.Meal, at now: Date) -> some View {
        let left = meal.remaining(at: now)
        return HStack(spacing: 10) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: meal.current.path)).resizable().frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(meal.name).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Text(left < 60 ? "还剩 \(Int(left.rounded(.up))) 秒" : "还剩 \(Int((left / 60).rounded(.up))) 分钟")
                        .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                }
                Bar(value: 1 - left / max(meal.duration, 1), colour: .blue)
            }
            Button("吐出来") { viewModel.onSpitOut?(meal.id) }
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

/// How full something is. Keeps its colour when the window is not in front, unlike the system's.
private struct Bar: View {
    let value: Double
    let colour: Color

    var body: some View {
        let share = min(max(value, 0), 1)
        GeometryReader { space in
            ZStack(alignment: .leading) {
                Capsule().fill(.primary.opacity(0.1))
                Capsule().fill(colour.gradient).frame(width: share == 0 ? 0 : max(space.size.width * share, space.size.height))
            }
        }
        .frame(height: 6)
        .animation(.easeOut(duration: 0.3), value: share)
        .accessibilityElement()
        .accessibilityValue(SliderRow.percent(share))
    }
}

// MARK: - 养成

private struct CarePage: View {
    @Bindable var viewModel: SettingsViewModel

    var body: some View {
        @Bindable var preferences = viewModel.preferences
        Form {
            Section {
                Toggle(isOn: $preferences.careEnabled.animation()) {
                    Named("需要照顾", preferences.careEnabled ? "会饿、会困，要喂、要陪。关掉就只是陪着你"
                        : "现在不会饿也不会困，一直都开心。照样能摸、能玩、能吃文件")
                }
            }
            if preferences.careEnabled { needs }
        }
    }

    @ViewBuilder private var needs: some View {
        @Bindable var preferences = viewModel.preferences
        Section("现在的状态") {
            NeedRow(title: "饱腹", symbol: "fork.knife", colour: .orange, value: 1 - viewModel.needs.hunger)
            NeedRow(title: "精力", symbol: "bolt.fill", colour: .yellow, value: viewModel.needs.energy)
            NeedRow(title: "心情", symbol: "face.smiling.inverse", colour: .pink, value: viewModel.needs.happiness)
            NeedRow(title: "健康", symbol: "heart.fill", colour: .green, value: viewModel.needs.health)
            HStack(spacing: 8) {
                ForEach(CareAction.allCases) { action in
                    Button { viewModel.care(action) } label: {
                        Label(action.title, systemImage: action.symbol).frame(maxWidth: .infinity)
                    }
                    .controlSize(.large)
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
            Text(viewModel.personality.summary).font(.caption).foregroundStyle(.secondary)
            SliderRow(title: "饿和困来得", value: $preferences.needsRate, range: PetPreferences.needsRateRange, low: "慢", high: "快")
        }
    }
}

private struct NeedRow: View {
    let title: String
    let symbol: String
    let colour: Color
    let value: Double

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).foregroundStyle(colour).frame(width: 18)
            Text(title).frame(width: 36, alignment: .leading)
            Bar(value: value, colour: colour)
            Text(SliderRow.percent(min(max(value, 0), 1)))
                .monospacedDigit()
                .foregroundStyle(value < 0.3 ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
                .frame(width: 48, alignment: .trailing)
        }
        .accessibilityElement(children: .combine)
    }
}

private extension Personality {
    var summary: String {
        switch self {
        case .playful: return "饿得快、精力恢复快，要多陪它玩。"
        case .lazy: return "饿得慢、精力掉得慢，容易犯困。"
        case .clingy: return "心情掉得快，最需要陪，一陪就开心。"
        case .independent: return "心情掉得慢，自己待着也没事。"
        }
    }
}

// MARK: - 通用

private struct GeneralPage: View {
    @Bindable var viewModel: SettingsViewModel

    var body: some View {
        @Bindable var preferences = viewModel.preferences
        Form {
            Section("应用") {
                Toggle("登录 Mac 时自动启动", isOn: $preferences.launchAtLogin)
                Toggle(isOn: $preferences.alwaysOnTop) { Named("始终显示在最前面", "不会被其他窗口挡住") }
            }

            Section("说话和声音") {
                Toggle(isOn: $preferences.showMessages) { Named("用气泡说话", preferences.careEnabled ? "饿了、困了、吃了东西时会在头顶说一句" : "吃了东西、被摸了会在头顶说一句") }
                Toggle("音效", isOn: $preferences.soundEnabled)
                if preferences.soundEnabled {
                    SliderRow(title: "音量", value: $preferences.soundVolume, range: 0...1,
                              shown: SliderRow.percent(preferences.soundVolume))
                }
            }

            Section {
                LabeledContent("Gulpy") {
                    Text("版本 \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "开发版")")
                }
            }
        }
    }
}
