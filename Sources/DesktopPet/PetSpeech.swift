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
