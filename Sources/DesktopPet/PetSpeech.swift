import Foundation

/// What the pet says, and when. It has a few ways of putting each thing, so that it does not
/// repeat itself exactly.
@MainActor
final class PetSpeech {
    /// The mood at the last look. The first look only takes it in: the pet does not complain
    /// about how it finds itself, only about how it has come to be.
    private(set) var lastMood: PetState.Mood?

    /// Thanks for being looked after.
    func thanks(for action: CareAction) -> String {
        Self.one(of: Self.thanks[action] ?? ["谢谢你！"])
    }

    /// Remarks on the pet's state: on its mood having changed, or nothing when it has not.
    func remark(on state: PetState) -> String? {
        defer { lastMood = state.mood }
        guard let before = lastMood, before != state.mood else { return nil }
        if state.mood == .happy {
            return Self.one(of: Self.relieved)
        }
        guard let lines = Self.complaints[state.mood] else { return nil }
        return Self.one(of: lines)
    }

    /// Being petted. Not every time: only now and then, so that it does not chatter.
    func petted(at time: Date = Date()) -> String? {
        if let last = lastPettedRemark, time.timeIntervalSince(last) < Self.pettedRemarkGap { return nil }
        lastPettedRemark = time
        return Self.one(of: Self.pettedLines)
    }

    private var lastPettedRemark: Date?
    /// The least time between two remarks on being petted, in seconds.
    static let pettedRemarkGap: TimeInterval = 90

    /// Poked once too often. Not every time either.
    func annoyed(at time: Date = Date()) -> String? {
        if let last = lastAnnoyedRemark, time.timeIntervalSince(last) < Self.pettedRemarkGap { return nil }
        lastAnnoyedRemark = time
        return Self.one(of: Self.annoyedLines)
    }

    private var lastAnnoyedRemark: Date?

    /// Dozing off late at night. At most once an hour.
    func dozingOff(at time: Date = Date()) -> String? {
        if let last = lastDozingRemark, time.timeIntervalSince(last) < 3600 { return nil }
        lastDozingRemark = time
        return Self.one(of: Self.dozingLines)
    }

    private var lastDozingRemark: Date?

    /// After being shaken until dizzy.
    func dizzy() -> String {
        Self.one(of: Self.dizzyLines)
    }

    // MARK: Files

    func ate(_ names: [String], leftOver: Int) -> String {
        if leftOver > 0 { return "只吃得下 \(names.count) 个，剩下的先放着～" }
        if names.count == 1 { return Self.one(of: ["啊呜！「\(Self.short(names[0]))」好香～", "嚼嚼嚼……", "咕咚！吞下去啦～"]) }
        return "啊呜！一口气吃了 \(names.count) 个～"
    }

    /// Why it will not eat what it is offered.
    func refuses(_ refusal: Stomach.Refusal) -> String {
        switch refusal {
        case .full: return "肚子满了，等我消化一下……"
        case .alreadyEaten: return "这个已经在我肚子里啦～"
        case .precious: return "这个太重要了，我不敢吃！"
        case .missing: return "咦，我找不到这个文件。"
        case .locked: return "这个锁得太紧，咬不动……"
        case .noFolder: return "要送去的文件夹找不到了，去设置里重新选一个吧。"
        case .alreadyHeld: return "这个我正拿着呢～"
        case .handsFull: return "拿不下啦，先拖走几个吧～"
        case .noPicture: return "我只会认图片里的字～"
        case .alreadyThere: return "这个已经在要送去的地方啦～"
        }
    }

    /// Files have been sent to a folder, but for those of which there is no telling where they went.
    func sent(_ files: [URL], to folder: URL, stayed: [URL], copying: Bool = false) -> String {
        let place = Self.short(folder.lastPathComponent)
        if let first = stayed.first {
            return stayed.count == 1 ? "「\(Self.short(first.lastPathComponent))」送不过去，还在原来的地方" : "有 \(stayed.count) 个送不过去，还在原来的地方"
        }
        if copying {
            return "嗖！" + (files.count == 1 ? "「\(Self.short(files[0].lastPathComponent))」" : "\(files.count) 个都") + "复制到「\(place)」啦，原来的还在～"
        }
        guard files.count == 1 else { return "嗖！\(files.count) 个都送到「\(place)」啦～" }
        return "嗖！「\(Self.short(files[0].lastPathComponent))」送到「\(place)」啦～"
    }

    /// Seeing another slime. Meeting and shoving are not remarked on every time.
    func inCompany(_ line: Company.Line) -> String? {
        switch line {
        case .hello: return Bool.random() ? Self.one(of: ["我来找你玩啦！", "嘿，你在这儿呀～", "想你啦～"]) : nil
        case .tussle: return Bool.random() ? Self.one(of: ["别挤我！", "哎哟～", "看我的！"]) : nil
        case .beg: return Self.one(of: ["分我一口嘛～", "好吃吗？我也想吃……", "闻到香味了！"])
        case .refuse: return Self.one(of: ["不给！", "已经吃完啦～", "这是我的！"])
        }
    }

    /// The window it sat on is gone. Not every time.
    func falling() -> String? { Bool.random() ? Self.one(of: ["哎呀！", "窗口去哪了？", "屁股好痛……"]) : nil }

    /// How the Mac is doing. Said when it comes to that, and not again for hours; when it is about
    /// to run out of power, that is always said.
    func feels(_ event: MacFeelings.Event, _ reading: MacReading, at now: Date = Date()) -> String? {
        let gap: TimeInterval
        switch event {
        case .low, .veryLow, .pluggedIn: gap = 0
        case .busy: gap = 3 * 3600
        case .full: gap = 24 * 3600
        case .calm, .roomAgain: return nil
        }
        if let last = lastFelt["\(event)"], now.timeIntervalSince(last) < gap { return nil }
        lastFelt["\(event)"] = now
        let left = Int(((reading.battery ?? 0) * 100).rounded())
        switch event {
        case .low: return "没力气了……只剩 \(left)% 的电"
        case .veryLow: return "快撑不住啦，只剩 \(left)%，快插电！"
        case .pluggedIn: return Self.one(of: ["活过来啦！", "充电真舒服～"])
        case .busy: return Self.one(of: ["好热……电脑在忙什么呀", "呼——忙了好久了"])
        case .full: return "好撑……磁盘只剩 \((reading.diskFree ?? 0) / 1_000_000_000) GB 了"
        case .calm, .roomAgain: return nil
        }
    }
    private var lastFelt: [String: Date] = [:]

    /// Something has been downloaded.
    func asksAbout(_ files: [URL]) -> (title: String, detail: String) {
        guard files.count == 1 else { return ("下好了 \(files.count) 个文件，怎么办？", files.map(\.lastPathComponent).joined(separator: "、")) }
        return (Self.one(of: ["这个下好啦，怎么办？", "叼来一个新文件～", "接住了！这个要留吗？"]), files[0].lastPathComponent)
    }

    /// What it was given takes a while.
    func stillAtIt() -> String { "等我一下，还在弄～" }

    /// The writing in a picture has been read out.
    func read(_ text: String) -> String {
        text.isEmpty ? "看来看去，没找到字……" : "认出 \(text.filter { !$0.isWhitespace }.count) 个字，已经帮你复制好啦～"
    }

    func packed(_ archive: URL?) -> String {
        archive.map { "呸！打包成「\(Self.short($0.lastPathComponent))」，放在原来的地方啦～" } ?? "打包不了……原来的文件都没动"
    }

    func unpacked(_ worked: Bool) -> String { worked ? "拆开啦，就放在旁边～" : "这个拆不开……" }

    func remembered(isLink: Bool) -> String { isLink ? "链接记住啦，右键找我要～" : "记住啦，右键找我要～" }
    func holds(_ count: Int) -> String {
        count > 1 ? "这 \(count) 个我拿好啦，要用时从我肚子里拖出来～" : "拿好啦，要用时从我肚子里拖出来～"
    }
    func letsGo() -> String { "放下啦，文件还在原来的地方～" }
    func lostHold() -> String { "咦，原来的文件不见了……" }
    func copiedAgain() -> String { "给你，已经复制好啦～" }
    func tooLong() -> String { "太长啦，我记不住……" }

    func digested(_ outcome: Stomach.Outcome) -> String {
        let name = Self.short(outcome.meal.name)
        switch outcome {
        case .digested: return "嗝～「\(name)」消化完了，在废纸篓里"
        case .leftAlone: return "「\(name)」你好像还在用，还给你～"
        case .failed(let meal, let place):
            return "「\(name)」消化不了，" + (Self.isBack(meal, at: place) ? "还在原来的地方" : "给你放在桌面上了")
        case .stuck: return "「\(name)」卡在肚子里了……重新打开我再试试"
        }
    }

    func spatOut(_ files: [(meal: Stomach.Meal, place: URL)]) -> String {
        guard let first = files.first else { return "吐不出来，卡住了……" }
        if files.contains(where: { !Self.isBack($0.meal, at: $0.place) }) { return "呸！原来的文件夹不在了，给你放桌面上啦" }
        return files.count == 1 ? "呸！「\(Self.short(first.meal.name))」放回原处啦～" : "呸呸！\(files.count) 个都放回原处啦～"
    }

    private static func isBack(_ meal: Stomach.Meal, at place: URL) -> Bool {
        meal.url.deletingLastPathComponent().path == place.deletingLastPathComponent().path
    }

    /// A file's name, short enough for a bubble or a menu: the middle goes, the ending stays.
    nonisolated static func short(_ name: String, to length: Int = 16) -> String {
        guard name.count > length else { return name }
        let tail = min(6, length / 2)
        return name.prefix(length - tail - 1) + "…" + name.suffix(tail)
    }

    /// Says that a habit is due.
    func reminder(for habit: Habit) -> String {
        "到时间\(habit.title)啦"
    }

    private static func one(of lines: [String]) -> String {
        lines.randomElement() ?? ""
    }

    private static let thanks: [CareAction: [String]] = [
        .feed: ["好好吃，谢谢你！", "吃饱啦，好满足～", "又是一顿美餐！"],
        .play: ["太好玩了，再来一次！", "咯咯咯，好开心～", "还没玩够呢！"],
        .sleep: ["晚安，呼……", "困困的，我去睡了～"],
        .groom: ["擦得亮晶晶～", "舒服，谢谢你！"],
    ]

    private static let pettedLines = ["嘿嘿，好舒服～", "再摸摸嘛～", "喜欢被摸摸！"]
    private static let annoyedLines = ["别戳啦！", "哼，不理你了！", "戳戳戳，烦死啦～"]
    private static let dozingLines = ["好晚了，我先眯一会儿～", "困了，晚安……"]
    private static let dizzyLines = ["转得我头好晕……", "世界在转圈圈……", "别晃啦，晕晕的……"]

    private static let relieved = ["现在舒服多了，谢谢你！", "心情又变好了！", "元气恢复！"]

    private static let complaints: [PetState.Mood: [String]] = [
        .hungry: ["肚子咕咕叫了……", "好饿，给我吃点东西吧？"],
        .sleepy: ["眼皮好重……", "好困，想去睡觉……"],
        .bored: ["好无聊，陪我玩一会儿嘛？", "没人理我，好孤单……"],
        .sick: ["有点不舒服，照顾照顾我吧？", "浑身没力气……"],
    ]
}
