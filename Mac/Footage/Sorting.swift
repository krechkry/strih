import Foundation

/// Tells footage apart by what it is: video, photos, music, sound effects, voices, and gives sounds that came with a
/// name of digits a name a person understands. It says what it knows and how it knows it, and what it doesn't know it
/// leaves where it is. Nothing here changes anything.
enum Sorting {
    /// Said in both languages, the window picks one.
    struct Both: Equatable, Sendable {
        var en: String, cs: String
        init(_ en: String, _ cs: String) { (self.en, self.cs) = (en, cs) }
        func said(_ czech: Bool) -> String { czech ? cs : en }
    }

    /// The folders it sorts into. The word in the project (`Shelf.Folder.sort`) is the same in every language.
    enum Drawer: String, CaseIterable, Codable, Sendable {
        case video, spoken, illustrative, photos, music, effects, ambience, unnamed, voice
        var name: Both {
            switch self {
            case .video: Both("Video", "Video")
            case .spoken: Both("Talking", "Mluvené")
            case .illustrative: Both("B-roll", "Ilustrační")
            case .photos: Both("Photos", "Fotky")
            case .music: Both("Music", "Hudba")
            case .effects: Both("Sound effects", "Zvukové efekty")
            case .ambience: Both("Ambience", "Atmosféry")
            case .unnamed: Both("Without a name", "Bez jména")
            case .voice: Both("Voice", "Hlas")
            }
        }
        /// Sounds are looked for by name, the order they were added in says nothing.
        var byName: Bool { [.music, .effects, .ambience, .unnamed, .voice].contains(self) }
        /// The folder it lies in.
        var inside: Drawer? {
            switch self { case .spoken, .illustrative: .video; case .ambience, .unnamed: .effects; default: nil }
        }
    }

    /// What is known about a file when it is being sorted.
    struct Item: Sendable {
        var file: String
        /// The name it came with, and the folders it lay in on the disk.
        var name: String, way: [String] = []
        var kind: FootageFile.Kind
        var length = 0.0
        var ear: Ear?
        /// What was written down from it (nil: nobody listened to it yet).
        var said: Said?
        /// Why it couldn't be read.
        var trouble: Both?
    }

    /// What is said in a file.
    struct Said: Equatable, Sendable {
        var words = 0
        /// How much of the file is talk (0 to 1), and how it begins.
        var share = 0.0, begins = ""
        /// Somebody can be heard (also when there are no words), and nobody has written it down yet.
        var voice = false, unwritten = false
        /// Beats a minute, when it is a song and they are certain.
        var bpm: Double?
    }

    struct Guess: Equatable, Sendable {
        /// Where it belongs. nil: it isn't known, and `why` says so.
        var drawer: Drawer?
        /// What a person would call it. nil: the name it has is good, or nobody knows a better one.
        var name: Both?
        /// What it was told by, or why it stays where it is.
        var why: Both
        /// An effect whose name says nothing and nobody knows a better one: those are kept apart from the named ones.
        var nameless = false
    }

    // MARK: Where it belongs

    static func guess(_ i: Item) -> Guess {
        if let t = i.trouble { return Guess(why: t) }
        switch i.kind {
        case .photo: return Guess(drawer: .photos, why: Both("a photo", "fotka"))
        case .video: return video(i)
        case .sound: return sound(i)
        }
    }

    private static func video(_ i: Item) -> Guess {
        guard let s = i.said else { return Guess(drawer: .video, why: Both("a video, nobody listened to it yet", "video, ještě neposlechnuté")) }
        if s.unwritten { return Guess(drawer: .video, why: Both("somebody talks in it, what they say isn't written down yet", "někdo v něm mluví, přepis řeči ještě není")) }
        if s.words >= 8, s.share > 0.3 { return Guess(drawer: .spoken, why: Both("somebody talks in it", "mluví se v něm")) }
        // (a word or two from behind the camera belong to every shot)
        if s.words == 0 && !s.voice || s.words > 0 && s.words <= 3 && s.share < 0.1 { return Guess(drawer: .illustrative, why: Both("nobody talks in it", "nemluví se v něm")) }
        return Guess(drawer: .video, why: Both("a few words are heard in it", "je v něm slyšet pár slov"))
    }

    private static func sound(_ i: Item) -> Guess {
        let words = Words(i.name), bad = words.isNonsense
        func named(_ d: Drawer, _ name: Both?, _ why: Both) -> Guess {
            // (a name that says something stays, only without what the shop has put around it)
            if !bad { return Guess(drawer: d, name: words.cleaned.map { Both($0, $0) }, why: why) }
            return Guess(drawer: d, name: name, why: why)
        }
        guard let e = i.ear else { return Guess(why: Both("its sound can't be read", "zvuk nejde přečíst")) }
        guard !e.top.isEmpty else { return Guess(why: Both("there is only silence in it", "je v něm jen ticho")) }

        // What it is called and what lay around it says more than the ear, when the ear doesn't say the opposite.
        let told = words.drawer ?? i.way.reversed().lazy.compactMap { Words($0).drawer }.first
        let tune = title(e, i)
        let talk = max(e.mostly("speech"), e.mostly("whispering")), many = e.mostly("babble", "chatter", "crowd", "laughter")

        // Talk: heard for most of the time, or written down.
        let spoken = (i.said?.words ?? 0) >= 4 && (i.said?.share ?? 0) > 0.35
        // (in a crowd too, but there it is many voices, and in a café music plays as well)
        if talk > 0.65 && many < talk * 0.6 || talk > 0.42 && many < 0.2 && e.mostly("music") < 0.3 && e.at("clapping", "applause") < 0.5 || talk > 0.25 && spoken && many < 0.4 && e.mostly("music") < 0.55 {
            return named(.voice, voice(i), Both("somebody talks in it", "mluví se v něm"))
        }
        let music = e.mostly("music"), played = e.mostly("percussion", "drum_kit", "guitar", "piano", "orchestra", "bass_guitar", "bowed_string_instrument", "brass_instrument", "plucked_string_instrument", "synthesizer", "keyboard_musical")
        if e.length >= 25, music > 0.45 || music > 0.3 && played > 0.4 { return named(.music, tune, Both("music for most of it", "hudba po většinu času")) }
        if e.length >= 25, told == .music, music > 0.2 { return named(.music, tune, Both("music by its name and by ear", "hudba podle názvu i poslechu")) }
        // A loop: short, and it has a beat and an instrument.
        if e.length >= 7, music > 0.6, e.mostly("percussion", "drum_kit", "drum") > 0.6 || told == .music || e.title != nil && played > 0.4, Double(e.hits) > e.length { return named(.music, tune, Both("a short piece of music", "krátká hudba")) }

        let what = sign(e)
        if let w = what {
            let long = w.place && e.length >= 10
            return named(long ? .ambience : .effects, long ? w.wide ?? w.name : w.name, Both("sounds like: \(w.name.en.lowercased())", "zní jako: \(w.name.cs.lowercased())"))
        }
        if told == .effects || told == .ambience, let told, e.length < 25 || told == .ambience { return named(told, nil, Both("by its name", "podle názvu")) }
        // Nothing this short is a song or a talk: it is an effect, only nobody knows which one.
        if e.length < 6, talk < 0.2 {
            var g = named(.effects, plain(e), Both("a short sound, it isn't clear which", "krátký zvuk, není jasné jaký"))
            g.nameless = bad && g.name == nil
            return g
        }
        // A place: many quiet things at once, nobody near and no music.
        if e.length >= 15, music < 0.42, talk < 0.6, place(e) > 0.45 { return named(.ambience, nil, Both("sounds of a place", "zvuky místa")) }
        return Guess(why: Both("it isn't clear what it is", "není jasné, co to je"))
    }

    private static func place(_ e: Ear) -> Double {
        let outside = [e.mostly("wind", "wind_rustling_leaves", "wind_noise_microphone"), e.mostly("water", "rain", "ocean", "sea_waves", "stream_burbling", "waterfall"), e.mostly("bird", "bird_vocalization", "bird_squawk"), e.mostly("insect", "cricket_chirp"), e.mostly("thunderstorm")]
        let town = [e.mostly("traffic_noise", "engine", "car_passing_by", "engine_accelerating_revving"), e.mostly("rail_transport", "subway_metro"), e.mostly("aircraft"), e.mostly("mechanical_fan", "air_conditioner")]
        let people = [e.mostly("crowd", "chatter", "babble"), e.mostly("glass_clink", "dishes_pots_pans", "cutlery_silverware"), e.mostly("door", "door_sliding", "drawer_open_close"), e.mostly("laughter")]
        return (outside + town + people).reduce(0, +)
    }

    /// What can be said about a sound nobody recognized. Only what is certainly true of it.
    private static func plain(_ e: Ear) -> Both? {
        if e.heard < 0.3, e.hiss < -45, e.pitch > 400, e.pitch < 1500 { return Both("Pop", "Lupnutí") }
        if e.hiss < -36, e.at("synthesizer", "keyboard_musical", "beep", "bell") > 0.6 {
            if e.heard < 0.6 { return Both("Short tone", "Krátký tón") }
            return e.bend > 1.6 ? Both("Rising tone", "Tón, stoupá") : e.bend < 0.5 ? Both("Falling tone", "Tón, klesá") : Both("Tone", "Tón")
        }
        if e.peak < 0.1, e.heard > 0.15, e.sway > 6.5, e.hits < 3, e.pitch < 1500, e.at("thump_thud", "drum", "bass_drum", "hammer", "slap_smack", "door_slam") > 0.3 {
            return e.low > 0.5 ? Both("Deep hit", "Úder, hluboký") : Both("Hit", "Úder")
        }
        return nil
    }

    // MARK: What it is

    /// One thing the ear can be sure about.
    struct Sign {
        var labels: [String], sure: Double, name: Both
        /// Also what a whole place sounds like, when it is long, and how such a place is called.
        var place = false, wide: Both?
        /// Many things sound like this too (rain like water, a saw like an engine): what is told closer goes first.
        var broad = false
        init(_ labels: String, _ sure: Double, _ en: String, _ cs: String, place: Bool = false, wide: Both? = nil, broad: Bool = false) {
            self.broad = broad
            (self.labels, self.sure, self.name, self.place, self.wide) = (labels.split(separator: " ").map(String.init), sure, Both(en, cs), place || wide != nil, wide)
        }
    }

    private static let people: [Sign] = [
        Sign("applause clapping", 0.6, "Applause", "Potlesk"), Sign("cheering", 0.7, "Cheering", "Jásot"),
        Sign("laughter belly_laugh giggling chuckle_chortle baby_laughter", 0.75, "Laughter", "Smích"), Sign("booing", 0.75, "Booing", "Bučení"),
        Sign("crying_sobbing baby_crying", 0.8, "Crying", "Pláč"), Sign("screaming", 0.8, "Scream", "Křik"),
        Sign("cough", 0.75, "Cough", "Kašel"), Sign("sneeze", 0.75, "Sneeze", "Kýchnutí"), Sign("snoring", 0.8, "Snoring", "Chrápání"),
        Sign("breathing gasp", 0.75, "Breath", "Dech", broad: true), Sign("sigh", 0.72, "Sigh", "Povzdech"), Sign("whistling", 0.8, "Whistling", "Pískání"),
        Sign("person_walking", 0.7, "Footsteps", "Kroky"), Sign("finger_snapping", 0.8, "Finger snap", "Lusknutí"),
        Sign("chewing biting", 0.8, "Chewing", "Žvýkání"), Sign("slurp", 0.8, "Slurp", "Srkání"), Sign("toothbrush", 0.75, "Brushing teeth", "Čištění zubů"),
        Sign("chatter babble crowd", 0.6, "Crowd", "Dav", wide: Both("Crowd", "Hlasy lidí"), broad: true),
    ]
    private static let home: [Sign] = [
        Sign("typing typing_computer_keyboard", 0.72, "Keyboard typing", "Psaní na klávesnici"), Sign("camera", 0.6, "Camera shutter", "Závěrka foťáku"),
        Sign("door door_slam", 0.7, "Door", "Dveře"), Sign("knock", 0.7, "Knocking", "Klepání"), Sign("door_bell", 0.75, "Doorbell", "Zvonek u dveří"),
        Sign("zipper", 0.7, "Zipper", "Zip"), Sign("scissors", 0.8, "Scissors", "Nůžky"), Sign("glass_breaking", 0.7, "Breaking glass", "Rozbité sklo"),
        Sign("glass_clink", 0.8, "Glass clink", "Cinknutí skla"), Sign("keys_jangling", 0.8, "Keys", "Klíče"), Sign("coin_dropping", 0.8, "Coin", "Mince"),
        Sign("telephone telephone_bell_ringing ringtone", 0.75, "Telephone", "Telefon"), Sign("alarm_clock smoke_detector", 0.75, "Alarm", "Budík"),
        Sign("vacuum_cleaner", 0.75, "Vacuum cleaner", "Vysavač"), Sign("hair_dryer", 0.8, "Hair dryer", "Fén"), Sign("blender", 0.8, "Blender", "Mixér"),
        Sign("toilet_flush", 0.75, "Toilet flush", "Spláchnutí"), Sign("water_tap_faucet sink_filling_washing", 0.75, "Running water", "Tekoucí voda", place: true),
        Sign("liquid_pouring liquid_filling_container", 0.7, "Pouring water", "Nalévání vody"), Sign("liquid_dripping", 0.75, "Dripping water", "Kapání vody"),
        Sign("frying_food", 0.75, "Frying", "Smažení"), Sign("printer", 0.8, "Printer", "Tiskárna"), Sign("sewing_machine", 0.85, "Sewing machine", "Šicí stroj"),
        Sign("crumpling_crinkling", 0.8, "Rustling", "Šustění"), Sign("tearing", 0.8, "Tearing", "Trhání"), Sign("disc_scratching", 0.7, "Vinyl scratch", "Vinyl scratch"),
    ]
    private static let tools: [Sign] = [
        Sign("hammer", 0.75, "Hammer", "Kladivo"), Sign("saw", 0.75, "Saw", "Pila"), Sign("chainsaw", 0.75, "Chainsaw", "Motorová pila"), Sign("drill power_tool", 0.7, "Drill", "Vrtačka"),
        Sign("gunshot_gunfire", 0.8, "Gunshot", "Výstřel"), Sign("fireworks firecracker", 0.7, "Fireworks", "Ohňostroj"), Sign("fire fire_crackle", 0.7, "Fire", "Oheň", place: true),
        Sign("church_bell", 0.8, "Church bell", "Zvon"), Sign("bicycle_bell", 0.8, "Bicycle bell", "Zvonek na kole"), Sign("gong", 0.85, "Gong", "Gong"),
    ]
    private static let traffic: [Sign] = [
        Sign("car_horn air_horn", 0.75, "Horn", "Klakson"), Sign("siren civil_defense_siren police_siren ambulance_siren fire_engine_siren emergency_vehicle", 0.7, "Siren", "Siréna"),
        Sign("train rail_transport railroad_car subway_metro", 0.75, "Train", "Vlak", place: true), Sign("helicopter", 0.75, "Helicopter", "Vrtulník"), Sign("airplane", 0.6, "Airplane", "Letadlo", broad: true),
        Sign("engine engine_accelerating_revving motorcycle race_car car_passing_by engine_idling engine_starting truck bus", 0.65, "Engine", "Motor", broad: true),
        Sign("traffic_noise", 0.6, "Traffic", "Doprava", place: true), Sign("motorboat_speedboat boat_water_vehicle", 0.75, "Boat", "Člun"),
    ]
    private static let nature: [Sign] = [
        Sign("rain", 0.62, "Rain", "Déšť", place: true), Sign("thunder thunderstorm", 0.7, "Thunder", "Hrom", wide: Both("Storm", "Bouřka")), Sign("wind wind_rustling_leaves", 0.7, "Wind", "Vítr", place: true, broad: true),
        Sign("ocean sea_waves", 0.72, "Sea", "Moře", place: true), Sign("water stream_burbling waterfall", 0.72, "Water", "Voda", place: true, broad: true),
        Sign("bird bird_vocalization bird_chirp_tweet bird_squawk", 0.72, "Birds", "Ptáci", place: true, broad: true), Sign("cricket_chirp", 0.72, "Crickets", "Cvrčci", place: true),
        Sign("insect fly_buzz mosquito_buzz bee_buzz", 0.8, "Insects", "Hmyz", place: true, broad: true), Sign("frog frog_croak", 0.75, "Frogs", "Žáby", place: true),
        Sign("dog_bark dog_bow_wow dog", 0.72, "Dog", "Pes"), Sign("cat_meow cat", 0.75, "Cat", "Kočka"), Sign("rooster_crow", 0.88, "Rooster", "Kohout"), Sign("chicken_cluck", 0.7, "Hens", "Slepice"),
        Sign("cow_moo", 0.8, "Cow", "Kráva"), Sign("pig_oink", 0.8, "Pig", "Prase"), Sign("sheep_bleat", 0.9, "Sheep", "Ovce"), Sign("horse_clip_clop horse_neigh", 0.8, "Horse", "Kůň"),
        Sign("crow_caw", 0.72, "Crow", "Vrána", wide: Both("Crows", "Vrány")), Sign("owl_hoot", 0.8, "Owl", "Sova"), Sign("duck_quack", 0.85, "Ducks", "Kachny"), Sign("goose_honk", 0.85, "Geese", "Husy"),
    ]
    static let signs = people + home + tools + traffic + nature

    /// What the sound is: first by its shape, that is how film effects are told (the ear hears a synthesizer in all of
    /// them), then by what the ear is sure about. nil when nothing stands out, or two different things do.
    static func sign(_ e: Ear) -> Sign? {
        var all: [(sign: Sign, by: Double)] = []
        for s in signs {
            let t = s.labels.map { e.top[$0] ?? 0 }.max() ?? 0
            if t >= s.sure { all.append((s, t - s.sure + (s.labels.map { e.mean[$0] ?? 0 }.max() ?? 0) / 2)) }
        }
        if let s = shape(e, all.isEmpty) { return s }
        // (closer doesn't mean surer: birds with one croak among them stay birds)
        if let near = all.filter({ !$0.sign.broad }).map(\.by).max() { all.removeAll { $0.sign.broad && $0.by < near + 0.15 } }
        all.sort { $0.by > $1.by }
        guard let best = all.first, all.count < 2 || all[1].by < best.by - 0.04 else { return nil }
        // (something that is heard for a moment in a long recording isn't what the recording is)
        guard e.length < 12 || best.sign.labels.contains(where: { (e.mean[$0] ?? 0) > 0.3 }) else { return nil }
        return best.sign
    }

    /// Effects made for films have shapes of their own. `free`: the ear is sure about nothing real in it.
    private static func shape(_ e: Ear, _ free: Bool) -> Sign? {
        let tone = e.at("synthesizer", "keyboard_musical", "music", "theremin"), whoosh = e.at("whoosh_swoosh_swish")
        if e.at("tick", "tick_tock", "clock") > 0.5, e.length > 2.5, e.hits > 2 { return Sign("clock", 0, "Clock ticking", "Tikání hodin") }
        guard e.length < 25 else { return nil }
        // it grows to its end and stops
        if e.peak > 0.85, e.heard > 0.9, e.hits <= 1, e.sway > 6, free { return Sign("riser", 0, "Riser", "Riser") }
        // all of it is deep, and it is a blow
        if free, e.low > 0.9, e.pitch < 130, e.peak < 0.35, e.heard > 0.3, e.heard < 5, e.sway > 7 { return Sign("impact", 0, "Impact", "Náraz") }
        // it slides down
        if free, e.bend < 0.32, e.heard > 1, e.heard < 6, tone > 0.7, e.peak < 0.7, e.hiss < -15, e.hits < 4 { return Sign("downer", 0, "Downer", "Downer") }
        // a long deep horn
        if free, e.heard > 3.2, e.heard < 9, e.low > 0.4, e.pitch < 260, e.peak < 0.2, e.at("synthesizer", "brass_instrument", "foghorn") > 0.7, tone > 0.75 { return Sign("braam", 0, "Braam", "Braam") }
        // (what is deep and starts at its loudest is a blow, however much air there is in it)
        if free, whoosh > 0.6, e.heard < 6, e.low < 0.7 || e.peak > 0.3, tone < 0.6 || whoosh > tone + 0.2 { return Sign("whoosh", 0, "Whoosh", "Švih") }
        // a tone that stands
        if free, e.heard > 4, tone > 0.75, e.sway < 6, e.pitch < 450, e.at("percussion", "drum", "guitar") < 0.7, e.hits < Int(e.heard * 2.2) { return Sign("drone", 0, "Drone", "Dron") }
        if e.at("beep") > 0.45, e.heard < 5, tone < 0.6 || e.at("beep") > tone { return Sign("beep", 0, "Beep", "Pípnutí") }
        if e.heard < 0.35, e.at("click", "tick") > 0.45, e.at("click", "tick") > whoosh, e.at("speech") < 0.3 { return Sign("click", 0, "Click", "Klik") }
        // plain noise, without anything moving in it
        if e.hiss > -4, e.sway < 2, e.length < 12, free { return Sign("noise", 0, "Static noise", "Šum") }
        return nil
    }

    // MARK: What it is called

    /// Written in the file by who made it, or how it sounds.
    private static func title(_ e: Ear, _ i: Item) -> Both {
        if let t = written(e) {
            let by = e.artist.flatMap { $0.count <= 30 && !Words($0).isNonsense && !t.localizedCaseInsensitiveContains($0) ? $0 : nil }
            let all = by.map { "\(t), \($0)" } ?? t
            return Both(all, all)
        }
        var en = ["Music"], cs = ["Hudba"]
        if let m = mood(e) { en.append(m.en); cs.append(m.cs) }
        if let l = lead(e) { en.append(l.en); cs.append(l.cs) }
        if let b = i.said?.bpm { let t = "\(Int(b.rounded())) BPM"; en.append(t); cs.append(t) }
        return Both(en.joined(separator: ", "), cs.joined(separator: ", "))
    }

    /// The title in the file without its number on the record, when it says something.
    static func written(_ e: Ear) -> String? {
        guard var t = e.title, !Words(t).isNonsense else { return nil }
        if let r = t.range(of: #"^(\d{1,3}\s*[-.]\s+|0\d\s+)"#, options: .regularExpression) { t.removeSubrange(r) }
        return t.isEmpty || t.count > 60 ? nil : t
    }

    /// Calm or driving, only when it is one of them clearly.
    static func mood(_ e: Ear) -> Both? {
        let drums = e.mostly("drum_kit", "drum", "percussion", "bass_drum", "snare_drum"), loud = e.mostly("electric_guitar")
        if drums < 0.18, loud < 0.3 { return Both("calm", "klidná") }
        if loud > 0.55, drums > 0.3 || e.pitch > 800 { return Both("hard", "tvrdá") }
        if drums > 0.5 { return Both("rhythmic", "rytmická") }
        return nil
    }

    /// The instrument heard over the others.
    static func lead(_ e: Ear) -> Both? {
        let all: [([String], Both)] = [
            (["piano", "electric_piano"], Both("piano", "klavír")), (["acoustic_guitar", "ukulele", "guitar_strum"], Both("acoustic guitar", "akustická kytara")),
            (["electric_guitar"], Both("electric guitar", "elektrická kytara")), (["orchestra", "violin_fiddle", "cello", "bowed_string_instrument"], Both("strings", "smyčce")),
            (["saxophone"], Both("saxophone", "saxofon")), (["trumpet", "trombone", "french_horn"], Both("brass", "žestě")), (["flute"], Both("flute", "flétna")),
            (["organ", "electronic_organ", "hammond_organ"], Both("organ", "varhany")), (["accordion"], Both("accordion", "harmonika")), (["choir_singing", "singing"], Both("singing", "zpěv")),
            (["marimba_xylophone", "glockenspiel", "vibraphone"], Both("mallets", "zvonkohra")),
        ]
        let s = all.map { l, n in (l.map { e.mean[$0] ?? 0 }.max() ?? 0, n) }.sorted { $0.0 > $1.0 }
        return s[0].0 > 0.5 && s[0].0 > s[1].0 + 0.08 ? s[0].1 : nil
    }

    /// A voice is known by how it begins.
    private static func voice(_ i: Item) -> Both {
        if let t = i.ear.flatMap(written) { return Both(t, t) }
        guard let b = i.said?.begins, !b.isEmpty else { return Both("Voice", "Hlas") }
        return Both("Voice: \(b)", "Hlas: \(b)")
    }
    /// A name it gave to a voice before anybody knew what is said.
    static func isPlain(_ name: String) -> Bool { name.range(of: #"^(Voice|Hlas)( \d+)?$"#, options: .regularExpression) != nil }

    // MARK: Names

    /// A name of a file in words, without what only the shop or a computer understands.
    struct Words {
        let raw: String
        private let stem: String
        /// Words with a meaning, as they are written.
        private(set) var good: [String] = []

        init(_ name: String) {
            raw = name
            var t = name.removingPercentEncoding ?? name
            if let k = t.firstIndex(of: "?") { t = String(t[..<k]) }
            t = (t as NSString).deletingPathExtension.isEmpty || (t as NSString).pathExtension.count > 4 ? t : (t as NSString).deletingPathExtension
            stem = t
            // "ES_Whoosh 3 - SFX Producer": the author after the dash isn't what it is
            if t.hasPrefix("ES_"), let r = t.range(of: " - ", options: .backwards) { t = String(t[t.index(t.startIndex, offsetBy: 3)..<r.lowerBound]) }
            // "123456__somebody__name": the last part is the name
            let parts = t.components(separatedBy: "__")
            if parts.count >= 3, parts[0].allSatisfy(\.isNumber) { t = parts[2...].joined(separator: " ") }
            for w in Self.pieces(t) where Self.says(w) { good.append(w) }
        }

        /// "FastWhoosh_02-final" in pieces: Fast, Whoosh, 02, final.
        private static func pieces(_ t: String) -> [String] {
            var out: [String] = [], now = "", was: Character?
            for c in t {
                guard c.isLetter || c.isNumber || c == "'" else { if !now.isEmpty { out.append(now) }; now = ""; was = nil; continue }
                if let w = was, w.isNumber != c.isNumber || w.isLowercase && c.isUppercase && now != "Mac" && now != "Mc" { out.append(now); now = "" }
                now.append(c)
                was = c
            }
            if !now.isEmpty { out.append(now) }
            return out
        }

        private static let nothings: String = """
            mixkit pixabay freesound zapsplat epidemic artlist soundstripe uppbeat envato elements motionarray videohive audiojungle storyblocks bensound youtube videoplayback soundcloud spotify tiktok \
            instagram facebook whatsapp telegram ssstik snaptik savefrom mate com net org www http https audio sound sounds sfx fx track tracks file files download downloads downloaded untitled unnamed new final \
            copy version recording record rec nahravka zvuk zvuky soubor sample samples example examples ukazka music hudba song vo voice memo export render mix mixdown master stereo mono wav mp mp3 m4a aif aiff flac ogg kbps hz khz bit \
            img vid mov dji gopr gx clip video media output input temp tmp test loop full short long preview free royalty edit take ep pt part vol no id utm source campaign content original unknown artist title kopie kopia \
            bez nazvu stazeno stazene zaznam novy nova zoom community multimedia universfield floraphonic soundreality creatorshome soundeffect soundeffects effect effects efekt efekty sampled ab cc by the and of a an s v z na
            """
        private static let empty: Set<String> = {
            let all: [Substring] = nothings.split { $0.isWhitespace }
            return Set(all.map { String($0) })
        }()
        private static let vowels = Set("aeiouyáéíóúůýěöüäôrl")

        /// A word a person can read: letters only, long enough, with vowels, not one of the empty ones, not a piece of a code.
        private static func says(_ w: String) -> Bool {
            let l = w.lowercased(), plain = l.folding(options: .diacriticInsensitive, locale: nil)
            guard w.count >= 3, Set(l).count > 1, w.allSatisfy({ $0.isLetter || $0 == "'" }), !empty.contains(plain) else { return false }
            let v = l.filter { vowels.contains($0) && $0 != "r" && $0 != "l" }.count
            // ("krk", "vlk": r and l make a syllable too, in a short word)
            guard v > 0 || w.count <= 4 && l.contains(where: { vowels.contains($0) }) else { return false }
            var run = 0
            for c in l { run = "aeiouyáéíóúůýěöüäô".contains(c) ? 0 : run + 1; if run > 4 { return false } }
            return w.hasPrefix("Mac") || w.hasPrefix("Mc") || !(w.count > 3 && w.dropFirst().contains(where: \.isUppercase) && w.contains(where: \.isLowercase))
        }

        /// Whether the name says nothing: digits, a code, or only the name of a shop.
        var isNonsense: Bool {
            guard !good.isEmpty else { return true }
            // (a code of forty letters falls apart into a few pieces that look like words)
            let letters = raw.filter { $0.isLetter || $0.isNumber }.count, said = good.reduce(0) { $0 + $1.count }
            let solid = raw.split { !$0.isLetter && !$0.isNumber }.contains { $0.count > 16 && $0.contains(where: \.isNumber) && $0.contains(where: \.isLetter) }
            return solid && Double(said) < Double(letters) * 0.8 || Double(said) < Double(letters) * 0.3
        }

        /// The name without the shop, its number and its underscores. nil: it is all right as it is.
        var cleaned: String? {
            guard !isNonsense else { return nil }
            let l = raw.lowercased()
            let shop = ["mixkit", "pixabay", "freesound", "zapsplat", "epidemic", "artlist", "soundstripe", "uppbeat", "envato", "motionarray", "audiojungle", "storyblocks", "utm_source", "ssstik", "snaptik", "y2mate"].contains { l.contains($0) }
            let coded = raw.hasPrefix("ES_") || raw.contains("__") || raw.removingPercentEncoding != raw || stem.range(of: #"[-_ ]\d{4,}$"#, options: .regularExpression) != nil
            guard shop || coded else { return nil }
            let t = good.joined(separator: " ")
            return t.prefix(1).uppercased() + (t == t.uppercased() ? t.dropFirst().lowercased() : String(t.dropFirst()))
        }

        /// The folder its words point to.
        var drawer: Drawer? {
            let all = Set(Self.pieces(raw.removingPercentEncoding ?? raw).map { $0.lowercased().folding(options: .diacriticInsensitive, locale: nil) })
            func has(_ t: String) -> Bool { t.split(separator: " ").contains { all.contains(String($0)) } }
            if has("ambience ambient ambiance atmosfera atmosfery atmo atmos roomtone ruch ruchy") && !has("music hudba song") { return .ambience }
            if has("sfx fx whoosh woosh swoosh swish riser downer impact braam boom click klik pop glitch transition prechod effect effects efekt efekty foley stinger hit drone applause potlesk") { return .effects }
            if has("music hudba song songs pisnicka pisnicky soundtrack instrumental remix bpm beat beats") { return .music }
            if has("voiceover voice vo hlas komentar rozhovor interview namluveni dabing podcast") { return .voice }
            return nil
        }
    }
}
