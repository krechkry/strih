import Foundation

// The small NEW label on new features in the editor (iOS 1.5.2 48, Krystof 2026-12-24): it shows people what to try.
// Everything about it is counted on the phone only, nothing is sent anywhere.

/// Something that can carry the NEW label.
enum NewThing: Hashable, Sendable {
    /// A tool in the bottom bar, by its English label.
    case tool(String)
    /// A tile in Effects.
    case effect(FXKind)
    /// A category in GIFs, by its id.
    case gifs(String)
    /// A tab or a choice inside Adjust, by its English name.
    case adjust(String)
    /// A choice inside Background.
    case background(Backdrop.Kind)

    /// Kept in the list of what was tapped.
    var id: String {
        switch self {
        case .tool(let label): return "tool." + label
        case .effect(let kind): return "fx." + kind.rawValue
        case .gifs(let shelf): return "gifs." + shelf
        case .adjust(let name): return "adjust." + name
        case .background(let kind): return "background." + kind.rawValue
        }
    }
}

/// Which features carry the label now. It goes away with a tap on the feature, and after three launches of the app
/// that got to the editor. Every version with news of its own starts over.
@MainActor
final class WhatsNew: ObservableObject {
    struct Release: Sendable {
        let version: String
        let things: [NewThing]
    }

    /// The one list of news, newest version first. For the next version add a row on top, nothing else.
    /// The rule (Krystof 2026-12-24): only features people can try. Never the logo, looks, small changes of the
    /// interface or fixes. Keep it short, when everything is new nothing is. Something inside a panel also needs the
    /// tool that opens the panel. A version without a row shows no labels at all.
    nonisolated static let releases: [Release] = [
        // (the first four are tools of a selected clip, in Adjust it is the color wheels, Krystof 2026-12-28;
        // Background is in the bar when nothing is selected, Krystof 2027-01-01)
        Release(version: "1.6", things: [
            .tool("Stabilize"), .tool("Audio FX"),
            .tool("Adjust"), .adjust("Advanced"), .adjust("Wheels"),
            .tool("Effects"), .effect(.fisheye), .effect(.lensDistortion),
            .tool("Background"), .background(.blur), .background(.glow),
        ]),
        Release(version: "1.5.2", things: [
            .tool("Effects"), .effect(.wiggle), .effect(.paper), .effect(.gaussianBlur), .effect(.invertColor),
            .tool("GIFs"), .gifs(GifLibrary.basics),
        ]),
        Release(version: "1.5", things: [
            .tool("Sound library"), .effect(.censor), .effect(.censorBar), .effect(.lensBlur), .effect(.helios),
        ]),
    ]

    /// How many launches show the labels.
    static let launches = 3

    static let versionKey = "whatsNew.version"
    static let launchesKey = "whatsNew.launches"
    static let tappedKey = "whatsNew.tapped"
    static let newcomerKey = "whatsNew.newcomer"

    static let shared = WhatsNew(
        version: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "",
        // the old Mac app stays as it is, and pictures for the App Store go without labels
        on: !Device.mac && Demo.mode == nil)

    /// What carries the label. Empty until the editor opens.
    @Published private(set) var showing: Set<NewThing> = []

    private let version: String
    private let releases: [Release]
    private let on: Bool
    private let defaults: UserDefaults
    /// This launch is counted.
    private var counted = false

    init(version: String, releases: [Release] = WhatsNew.releases, on: Bool = true, defaults: UserDefaults = .standard) {
        self.version = version
        self.releases = releases
        self.on = on
        self.defaults = defaults
    }

    /// The news of a version. A newcomer also gets the ones from the update before it.
    static func things(_ version: String, newcomer: Bool, in releases: [Release]) -> [NewThing] {
        guard let i = releases.firstIndex(where: { $0.version == version }) else { return [] }
        let before = newcomer && i + 1 < releases.count ? releases[i + 1].things : []
        return releases[i].things + before
    }

    /// The editor opened (not Bombo's practice one). The first time in a launch counts it.
    func editorOpened() {
        guard on, !counted else { return }
        counted = true
        let last = defaults.string(forKey: Self.versionKey)
        if last != version {
            // a newcomer went through the hello of the first launch and has never been in the editor;
            // everybody else has only updated
            defaults.set(last == nil && defaults.bool(forKey: FirstRun.seenKey), forKey: Self.newcomerKey)
            defaults.set(version, forKey: Self.versionKey)
            defaults.set(0, forKey: Self.launchesKey)
            defaults.removeObject(forKey: Self.tappedKey)
        }
        let launch = min(defaults.integer(forKey: Self.launchesKey), Self.launches) + 1
        defaults.set(launch, forKey: Self.launchesKey)
        guard launch <= Self.launches else { return }
        let tapped = Set(defaults.stringArray(forKey: Self.tappedKey) ?? [])
        let things = Self.things(version, newcomer: defaults.bool(forKey: Self.newcomerKey), in: releases)
        showing = Set(things.filter { !tapped.contains($0.id) })
    }

    /// The feature was tapped: its label is gone for good.
    func tapped(_ thing: NewThing) {
        guard showing.contains(thing) else { return }
        showing.remove(thing)
        defaults.set((defaults.stringArray(forKey: Self.tappedKey) ?? []) + [thing.id], forKey: Self.tappedKey)
    }
}
