import AppKit
import Foundation

public extension NSColor {
    /// `nil` for anything that is not #RRGGBB.
    convenience init?(hex: String) {
        var value: UInt64 = 0
        guard Scanner(string: String(hex.dropFirst())).scanHexInt64(&value), hex.hasPrefix("#"), hex.count == 7 else { return nil }
        self.init(srgbRed: CGFloat((value >> 16) & 0xFF) / 255, green: CGFloat((value >> 8) & 0xFF) / 255,
                  blue: CGFloat(value & 0xFF) / 255, alpha: 1)
    }

    /// #RRGGBB in sRGB, dropping anything after the second digit, so that round trips are exact.
    var hexString: String {
        let c = usingColorSpace(.sRGB) ?? self
        func channel(_ value: CGFloat) -> String {
            let scaled = (Double(value) * 255).rounded() / 255
            return String(format: "%02X", Int((scaled * 255).rounded()))
        }
        return "#" + channel(c.redComponent) + channel(c.greenComponent) + channel(c.blueComponent)
    }
}

/// Everything the user can configure, in one place.
///
/// This is the single source of truth: the settings panel writes to it, while the pet window and
/// the habit engine read from it and react through `observe`. Values persist in `UserDefaults`.
///
/// Each slime has one. Some settings are its own (`Key.isOwn`); the rest are the same for all of
/// them, and changing one of those anywhere changes it everywhere.
@MainActor
@Observable
public final class PetPreferences {
    static let shared = PetPreferences()

    public enum Key: String, CaseIterable {
        case scale, alwaysOnTop, roamingEnabled, activity, roamRadius, clickSound, needsRate, personality, launchAtLogin,
             bodyColorHex, opacity, soundEnabled, soundVolume, refractionEnabled, glassUsesScreenCapture, showMessages,
             keepsHours, job, digestedFolderPath, sendsCopies, digestionTime, name, careEnabled, dressesUp, visits, climbs, collides, groundIsFixed, groundHeight, groundFriction, sensesMac, asksAboutDownloads, downloadsFolderPath, colourDepth, isAway

        /// Whether each slime has its own.
        var isOwn: Bool {
            switch self {
            case .name, .scale, .bodyColorHex, .opacity, .colourDepth, .job, .digestedFolderPath, .sendsCopies, .digestionTime, .isAway: return true
            default: return false
            }
        }
    }

    public static let scaleRange: ClosedRange<Double> = 0.5...2
    public static let activityRange: ClosedRange<Double> = 0.25...2
    public static let roamRadiusRange: ClosedRange<Double> = 40...400
    public static let needsRateRange: ClosedRange<Double> = 0.25...3
    /// Below a fifth the pet is too faint to see, let alone to click.
    public static let opacityRange: ClosedRange<Double> = 0.2...1

    /// What the slime is called. `nil` for the name its looks come with.
    public var name: String? {
        didSet { if name != oldValue { changed(.name) } }
    }
    /// How much bigger than normal the pet is drawn. Set it through `setScale`, which keeps it in range.
    /// (A `didSet` on an observable property must not assign to that property: it would call itself.)
    public var scale: Double {
        didSet { if scale != oldValue { changed(.scale) } }
    }
    /// Whether the pet stays above other windows.
    public var alwaysOnTop: Bool {
        didSet { if alwaysOnTop != oldValue { changed(.alwaysOnTop) } }
    }
    /// Whether the pet strolls around on its own.
    public var roamingEnabled: Bool {
        didSet { if roamingEnabled != oldValue { changed(.roamingEnabled) } }
    }
    /// How often the pet starts something on its own. 1 is normal.
    public var activity: Double {
        didSet { if activity != oldValue { changed(.activity) } }
    }
    /// How far from its spot the pet strolls, in points.
    public var roamRadius: Double {
        didSet { if roamRadius != oldValue { changed(.roamRadius) } }
    }
    /// Whether the pet makes sounds at all.
    public var soundEnabled: Bool {
        didSet { if soundEnabled != oldValue { changed(.soundEnabled) } }
    }
    /// How loud they are: 1 is full volume.
    public var soundVolume: Double {
        didSet { if soundVolume != oldValue { changed(.soundVolume) } }
    }
    /// Whether the pet has needs at all, and wants looking after. Off, it is company and nothing more.
    public var careEnabled: Bool {
        didSet { if careEnabled != oldValue { changed(.careEnabled) } }
    }
    /// How fast the pet's needs grow. 1 is normal.
    public var needsRate: Double {
        didSet { if needsRate != oldValue { changed(.needsRate) } }
    }
    /// Chosen in settings. `nil` means the pet keeps its own nature.
    public var personality: Personality? {
        didSet { if personality != oldValue { changed(.personality) } }
    }
    public var launchAtLogin: Bool {
        didSet { if launchAtLogin != oldValue { changed(.launchAtLogin) } }
    }
    /// The pet's body colour as #RRGGBB. `nil` keeps the artwork's own colour.
    public var bodyColorHex: String? {
        didSet { if bodyColorHex != oldValue { changed(.bodyColorHex) } }
    }
    /// How solid the pet is: 1 is opaque, lower values let the desktop show through.
    /// How full the glass's colour is: from nearly clear water, 0, to a thick jelly, 1.
    public var colourDepth: Double {
        didSet { if colourDepth != oldValue { changed(.colourDepth) } }
    }

    public var opacity: Double {
        didSet { if opacity != oldValue { changed(.opacity) } }
    }
    /// Whether the pet is drawn as glass that refracts the desktop behind it. Off until the user
    /// switches it on.
    public var refractionEnabled: Bool {
        didSet { if refractionEnabled != oldValue { changed(.refractionEnabled) } }
    }
    /// Whether that glass is drawn from a picture of the screen, which takes permission to record
    /// it, rather than by the window server, which takes none. Off: the window server's is the one
    /// used wherever there is one; this is kept for when there is not, or should it ever misbehave.
    public var glassUsesScreenCapture: Bool {
        didSet { if glassUsesScreenCapture != oldValue { changed(.glassUsesScreenCapture) } }
    }
    /// Whether what the pet has to say is shown in a speech bubble over its head.
    public var showMessages: Bool {
        didSet { if showMessages != oldValue { changed(.showMessages) } }
    }

    /// Whether the pet keeps hours (see `DayRhythm`): yawning in the evening, dozing late at night.
    public var keepsHours: Bool {
        didSet { if keepsHours != oldValue { changed(.keepsHours) } }
    }

    /// Whether it dresses up on holidays (see `Holiday`).
    public var dressesUp: Bool {
        didSet { if dressesUp != oldValue { changed(.dressesUp) } }
    }

    /// Whether one of them asks what to do with a new file in the downloads folder.
    public var asksAboutDownloads: Bool {
        didSet { if asksAboutDownloads != oldValue { changed(.asksAboutDownloads) } }
    }

    /// Where downloads are put that are to be filed away; `nil` until one has been chosen.
    public var downloadsFolderPath: String? {
        didSet { if downloadsFolderPath != oldValue { changed(.downloadsFolderPath) } }
    }

    /// Whether they feel how the Mac is doing (see `MacSense`).
    public var sensesMac: Bool {
        didSet { if sensesMac != oldValue { changed(.sensesMac) } }
    }

    /// Whether they may sit on top of other apps' windows.
    public var climbs: Bool {
        didSet { if climbs != oldValue { changed(.climbs) } }
    }

    /// Whether there is one ground for all, which they fall back to wherever they are let go;
    /// otherwise the ground is wherever each is put down.
    public var groundIsFixed: Bool {
        didSet { if groundIsFixed != oldValue { changed(.groundIsFixed) } }
    }
    /// How high up that ground is, as a share of the screen above the Dock.
    public var groundHeight: Double {
        didSet { if groundHeight != oldValue { changed(.groundHeight) } }
    }
    static let groundHeightRange: ClosedRange<Double> = 0...0.8
    /// How soon a thrown one comes to a stop, from 0 (it slides for long) to 1 (it stops at once).
    public var groundFriction: Double {
        didSet { if groundFriction != oldValue { changed(.groundFriction) } }
    }
    static let usualFriction = 0.79

    /// Whether the slimes are in each other's way (see `Bumper`).
    public var collides: Bool {
        didSet { if collides != oldValue { changed(.collides) } }
    }

    /// Whether the slimes go to see each other, while they may move about.
    public var visits: Bool {
        didSet { if visits != oldValue { changed(.visits) } }
    }

    // Eating files (see `Stomach`).
    /// What it does with the files it is fed.
    var job: Job {
        didSet { if job != oldValue { changed(.job) } }
    }
    /// The folder files are sent to. Kept while it does something else, so that it need not be chosen again.
    public var digestedFolderPath: String? {
        didSet { if digestedFolderPath != oldValue { changed(.digestedFolderPath) } }
    }
    /// Whether that folder gets a copy of each file, and the file itself stays where it is.
    public var sendsCopies: Bool {
        didSet { if sendsCopies != oldValue { changed(.sendsCopies) } }
    }
    /// How long a file takes to digest on its way to the Trash, in seconds: one of `digestionTimes`.
    public var digestionTime: Double {
        didSet { if digestionTime != oldValue { changed(.digestionTime) } }
    }
    public static let digestionTimes: [Double] = [10, 60, 600, 1800, 3600]
    /// Whether it has been put away: not on the desktop, but with everything of its own kept for when
    /// it is called back. Set it through `SlimeRoster`, which sees to it that one is always left.
    public internal(set) var isAway: Bool {
        didSet { if isAway != oldValue { changed(.isAway) } }
    }

    private let defaults: UserDefaults
    private var observers: [UUID: (Key) -> Void] = [:]

    /// Which slime these are for; `nil` for the first, whose keys are those from when it was the only one.
    private let slime: String?
    /// The first slime's, for one of the others: what they share is kept there.
    @ObservationIgnored private let main: PetPreferences?
    @ObservationIgnored private var mainToken: UUID?

    convenience init(defaults: UserDefaults = .standard) {
        self.init(defaults: defaults, slime: nil, sharing: nil)
    }

    init(defaults: UserDefaults, slime: String?, sharing main: PetPreferences?) {
        self.defaults = defaults
        self.slime = slime
        self.main = main
        func defaultsKey(_ key: Key) -> String { Self.defaultsKey(key, of: slime) }

        func number(_ key: Key, legacy: String? = nil) -> Double? {
            defaults.object(forKey: defaultsKey(key)) as? Double
                ?? (slime == nil ? legacy : nil).flatMap { defaults.object(forKey: $0) as? Double }
        }
        func flag(_ key: Key, legacy: String? = nil) -> Bool? {
            defaults.object(forKey: defaultsKey(key)) as? Bool
                ?? legacy.flatMap { defaults.object(forKey: $0) as? Bool }
        }
        // The two legacy keys are what earlier versions of this app used.
        scale = Self.clamp(number(.scale, legacy: "desktoppet.scale") ?? 1, to: Self.scaleRange)
        alwaysOnTop = flag(.alwaysOnTop) ?? true
        roamingEnabled = flag(.roamingEnabled, legacy: "desktoppet.roaming-enabled") ?? true
        activity = Self.clamp(number(.activity) ?? 1, to: Self.activityRange)
        roamRadius = Self.clamp(number(.roamRadius) ?? 160, to: Self.roamRadiusRange)
        // "soundEnabled" used to be called "clickSound", when the poke was the only sound there was.
        soundEnabled = flag(.soundEnabled, legacy: defaultsKey(.clickSound)) ?? true
        soundVolume = number(.soundVolume) ?? 0.7
        careEnabled = flag(.careEnabled) ?? true
        needsRate = Self.clamp(number(.needsRate) ?? 1, to: Self.needsRateRange)
        personality = (defaults.object(forKey: defaultsKey(.personality)) as? String).flatMap(Personality.init(rawValue:))
        launchAtLogin = flag(.launchAtLogin) ?? false
        bodyColorHex = defaults.object(forKey: defaultsKey(.bodyColorHex)) as? String
        opacity = Self.clamp(number(.opacity) ?? 1, to: Self.opacityRange)
        colourDepth = Self.clamp(number(.colourDepth) ?? 0.5, to: 0...1)
        refractionEnabled = flag(.refractionEnabled) ?? false
        glassUsesScreenCapture = flag(.glassUsesScreenCapture) ?? false
        showMessages = flag(.showMessages) ?? true
        keepsHours = flag(.keepsHours) ?? true
        dressesUp = flag(.dressesUp) ?? true
        visits = flag(.visits) ?? true
        climbs = flag(.climbs) ?? true
        collides = flag(.collides) ?? true
        groundIsFixed = flag(.groundIsFixed) ?? false
        groundHeight = Self.clamp(number(.groundHeight) ?? 0, to: Self.groundHeightRange)
        groundFriction = Self.clamp(number(.groundFriction) ?? Self.usualFriction, to: 0...1)
        sensesMac = flag(.sensesMac) ?? true
        asksAboutDownloads = flag(.asksAboutDownloads) ?? false
        downloadsFolderPath = defaults.object(forKey: defaultsKey(.downloadsFolderPath)) as? String
        // There used to be only two things to do with them, and a switch between the two.
        let sends = defaults.object(forKey: slime.map { "desktoppet.slime.\($0).digestedToFolder" } ?? "desktoppet.pref.digestedToFolder") as? Bool
        job = (defaults.object(forKey: defaultsKey(.job)) as? String).flatMap(Job.init(rawValue:)) ?? (sends == true ? .folder : .trash)
        digestedFolderPath = defaults.object(forKey: defaultsKey(.digestedFolderPath)) as? String
        sendsCopies = flag(.sendsCopies) ?? false
        digestionTime = number(.digestionTime).flatMap { Self.digestionTimes.contains($0) ? $0 : nil } ?? 600
        isAway = flag(.isAway) ?? false
        name = defaults.object(forKey: defaultsKey(.name)) as? String
        mainToken = main?.observe { [weak self] key in
            if let self, let main = self.main { self.share(key, from: main) }
        }
    }

    /// Takes over one of the settings that are the same for all.
    private func share(_ key: Key, from other: PetPreferences) {
        switch key {
        case .alwaysOnTop: alwaysOnTop = other.alwaysOnTop
        case .roamingEnabled: roamingEnabled = other.roamingEnabled
        case .activity: activity = other.activity
        case .roamRadius: roamRadius = other.roamRadius
        case .soundEnabled: soundEnabled = other.soundEnabled
        case .soundVolume: soundVolume = other.soundVolume
        case .needsRate: needsRate = other.needsRate
        case .careEnabled: careEnabled = other.careEnabled
        case .personality: personality = other.personality
        case .launchAtLogin: launchAtLogin = other.launchAtLogin
        case .refractionEnabled: refractionEnabled = other.refractionEnabled
        case .glassUsesScreenCapture: glassUsesScreenCapture = other.glassUsesScreenCapture
        case .showMessages: showMessages = other.showMessages
        case .keepsHours: keepsHours = other.keepsHours
        case .dressesUp: dressesUp = other.dressesUp
        case .visits: visits = other.visits
        case .climbs: climbs = other.climbs
        case .collides: collides = other.collides
        case .groundIsFixed: groundIsFixed = other.groundIsFixed
        case .groundHeight: groundHeight = other.groundHeight
        case .groundFriction: groundFriction = other.groundFriction
        case .sensesMac: sensesMac = other.sensesMac
        case .asksAboutDownloads: asksAboutDownloads = other.asksAboutDownloads
        case .downloadsFolderPath: downloadsFolderPath = other.downloadsFolderPath
        case .clickSound, .name, .scale, .bodyColorHex, .opacity, .colourDepth, .job, .digestedFolderPath, .sendsCopies, .digestionTime, .isAway: break
        }
    }

    /// Where the slime was last put. Not a setting: nobody is told of it.
    var savedOrigin: CGPoint? {
        get {
            guard let x = defaults.object(forKey: positionKey("x")) as? Double,
                  let y = defaults.object(forKey: positionKey("y")) as? Double else { return nil }
            return CGPoint(x: x, y: y)
        }
        set {
            defaults.set(newValue.map { Double($0.x) }, forKey: positionKey("x"))
            defaults.set(newValue.map { Double($0.y) }, forKey: positionKey("y"))
        }
    }
    private func positionKey(_ axis: String) -> String {
        slime.map { "desktoppet.slime.\($0).position." + axis } ?? "desktoppet.position." + axis
    }

    /// For a slime that is let go: nothing of its own is kept, and it no longer follows the others.
    func forget() {
        guard slime != nil else { return }
        mainToken.map { main?.removeObserver($0) }
        for key in Key.allCases where key.isOwn { defaults.removeObject(forKey: Self.defaultsKey(key, of: slime)) }
        for axis in ["x", "y"] { defaults.removeObject(forKey: positionKey(axis)) }
    }

    /// Sets the size, keeping it inside `scaleRange`.
    public func setScale(_ value: Double) {
        scale = Self.clamp(value, to: Self.scaleRange)
    }

    /// The body colour as a colour, or `nil` for the artwork's own one.
    public var bodyColor: NSColor? { bodyColorHex.flatMap(NSColor.init(hex:)) }

    /// Sets the volume, keeping it between silent and full.
    public func setSoundVolume(_ value: Double) {
        soundVolume = min(max(value, 0), 1)
    }

    /// Sets the opacity, keeping it inside `opacityRange`.
    public func setOpacity(_ value: Double) {
        opacity = Self.clamp(value, to: Self.opacityRange)
    }

    /// Calls `handler` whenever any value changes. The returned token can be used to stop.
    @discardableResult
    public func observe(_ handler: @escaping (Key) -> Void) -> UUID {
        let token = UUID()
        observers[token] = handler
        return token
    }

    public func removeObserver(_ token: UUID) {
        observers[token] = nil
    }

    private static func defaultsKey(_ key: Key, of slime: String?) -> String {
        if let slime, key.isOwn { return "desktoppet.slime.\(slime)." + key.rawValue }
        return "desktoppet.pref." + key.rawValue
    }

    private static func clamp(_ value: Double, to range: ClosedRange<Double>) -> Double {
        min(max(value, range.lowerBound), range.upperBound)
    }

    private func changed(_ key: Key) {
        // What is shared is kept by the first slime's, which tells the others.
        if let main, !key.isOwn { main.share(key, from: self) } else { store(key) }
        for handler in observers.values { handler(key) }
    }

    private func store(_ key: Key) {
        let name = Self.defaultsKey(key, of: slime)
        switch key {
        case .name:
            if let own = self.name { defaults.set(own, forKey: name) } else { defaults.removeObject(forKey: name) }
        case .scale: defaults.set(scale, forKey: name)
        case .alwaysOnTop: defaults.set(alwaysOnTop, forKey: name)
        case .roamingEnabled: defaults.set(roamingEnabled, forKey: name)
        case .activity: defaults.set(activity, forKey: name)
        case .roamRadius: defaults.set(roamRadius, forKey: name)
        case .soundEnabled: defaults.set(soundEnabled, forKey: name)
        case .soundVolume: defaults.set(soundVolume, forKey: name)
        case .clickSound: break   // the old name of "soundEnabled"; only ever read, to move it over
        case .needsRate: defaults.set(needsRate, forKey: name)
        case .careEnabled: defaults.set(careEnabled, forKey: name)
        case .personality:
            if let personality { defaults.set(personality.rawValue, forKey: name) } else { defaults.removeObject(forKey: name) }
        case .launchAtLogin: defaults.set(launchAtLogin, forKey: name)
        case .bodyColorHex:
            if let bodyColorHex { defaults.set(bodyColorHex, forKey: name) } else { defaults.removeObject(forKey: name) }
        case .colourDepth: defaults.set(colourDepth, forKey: name)
        case .opacity: defaults.set(opacity, forKey: name)
        case .refractionEnabled: defaults.set(refractionEnabled, forKey: name)
        case .glassUsesScreenCapture: defaults.set(glassUsesScreenCapture, forKey: name)
        case .showMessages: defaults.set(showMessages, forKey: name)
        case .keepsHours: defaults.set(keepsHours, forKey: name)
        case .job: defaults.set(job.rawValue, forKey: name)
        case .dressesUp: defaults.set(dressesUp, forKey: name)
        case .visits: defaults.set(visits, forKey: name)
        case .climbs: defaults.set(climbs, forKey: name)
        case .collides: defaults.set(collides, forKey: name)
        case .groundIsFixed: defaults.set(groundIsFixed, forKey: name)
        case .groundHeight: defaults.set(groundHeight, forKey: name)
        case .groundFriction: defaults.set(groundFriction, forKey: name)
        case .sensesMac: defaults.set(sensesMac, forKey: name)
        case .asksAboutDownloads: defaults.set(asksAboutDownloads, forKey: name)
        case .downloadsFolderPath:
            if let downloadsFolderPath { defaults.set(downloadsFolderPath, forKey: name) } else { defaults.removeObject(forKey: name) }
        case .digestedFolderPath:
            if let digestedFolderPath { defaults.set(digestedFolderPath, forKey: name) } else { defaults.removeObject(forKey: name) }
        case .sendsCopies: defaults.set(sendsCopies, forKey: name)
        case .digestionTime: defaults.set(digestionTime, forKey: name)
        case .isAway: defaults.set(isAway, forKey: name)
        }
    }
}
