import Foundation

/// A filter on a clip, a Stack or a picture / video layer: one look from the library (built in or an imported
/// LUT) and how strong it is. Applied after Adjust, the same in the preview and the export.
struct LookFilter: Codable, Hashable {
    var extra = Extra()
    /// `FilterLibrary` key: a built-in id ("bw", "orangeTeal"...) or "lut:<file>" for an imported LUT.
    var id: String
    var strength = 1.0          // 0...1
    /// The film effects changed in the filter's Adjust menu (nil = the filter's own, `FilterDef.fx`).
    var fx: FilterFX?
    /// A filter you saved from Adjust ("my:..." ids): a copy of its look travels with every clip that uses it,
    /// so a shared project or a deleted filter still looks the same.
    var own: MyFilter?
    /// Its sliders moved here (LookParam raw value → value), on top of the saved look.
    var tweaks: [String: Double]?

    init(id: String, strength: Double = 1, fx: FilterFX? = nil, own: MyFilter? = nil) {
        self.id = id
        self.strength = strength
        self.fx = fx
        self.own = own
    }

    enum CodingKeys: String, CodingKey { case extra, id, strength, fx, own, tweaks }

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        strength = (try? c.decodeIfPresent(Double.self, forKey: .strength)) ?? 1
        fx = try? c.decodeIfPresent(FilterFX.self, forKey: .fx)
        own = try? c.decodeIfPresent(MyFilter.self, forKey: .own)
        tweaks = try? c.decodeIfPresent([String: Double].self, forKey: .tweaks)
        extra = try c.decode(Extra.self, forKey: .extra)
    }

    /// The film effects this filter draws (at full strength): your changes, or the filter's own.
    var shownFX: FilterFX? { fx ?? FilterLibrary.def(id)?.fx }

    /// A saved filter's look at full strength, with the sliders moved here (nil for library filters).
    var ownEffects: Effects? {
        guard let own else { return nil }
        guard let tweaks, !tweaks.isEmpty else { return own.effects }
        var l = Look()
        l.effects = own.effects
        for (k, v) in tweaks { if let p = LookParam(rawValue: k) { p.set(&l, v) } }
        return l.effects
    }

    /// The value a saved filter's slider shows here.
    func ownValue(_ p: LookParam) -> Double? {
        guard let own else { return nil }
        if let v = tweaks?[p.rawValue] { return v }
        var l = Look()
        l.effects = own.effects
        return p.get(l)
    }
}

/// A look you saved from Adjust as a filter: everything changed there (light and color, curves, HSL and the
/// effects) plus which of its sliders you can still move when you use it (strength is always there).
struct MyFilter: Codable, Hashable, Identifiable {
    var extra = Extra()
    /// "my:" + a UUID, the `LookFilter` id.
    var id: String
    var name: String
    var effects: Effects
    /// LookParam raw values shown as sliders in the filter's Adjust menu.
    var sliders: [String]

    var params: [LookParam] { sliders.compactMap(LookParam.init(rawValue:)) }

    /// The adjustments that can become a saved filter: everything in Adjust but Opacity.
    static let savable: [LookParam] = LookParam.basic.filter { $0 != .opacity } + LookParam.effects

    /// The sliders that changed in this look (a sub control like Grain size counts for its effect).
    static func changed(_ e: Effects) -> [LookParam] {
        var l = Look()
        l.effects = e
        return savable.filter { abs($0.get(l) - $0.neutral) > 0.005 }
    }

    /// The look as it goes into a filter (motion blur lives on the clip, not in a look).
    static func look(_ e: Effects) -> Effects {
        var out = e
        out.motionBlur = 0
        return out
    }
}

/// Your saved filters, shared by all projects and synced with the presets (Settings > iCloud).
enum MyFilterStore {
    static let fileName = "my-filters.json"

    static func load() -> [MyFilter] { SyncedLists.shared.load(MyFilter.self, fileName) }

    static func save(_ list: [MyFilter]) {
        SyncedLists.shared.save(list, fileName)
        CloudPrefs.fileSaved()
    }

    /// Newest first.
    static func add(_ f: MyFilter) { save([f] + load().filter { $0.id != f.id }) }

    static func remove(_ id: String) {
        SyncedLists.shared.delete([id], fileName)
        CloudPrefs.fileSaved()
    }

    static func filter(_ id: String) -> MyFilter? { load().first { $0.id == id } }
}

/// The film effects a filter adds on top of its colors (at full strength), from the app's own effects.
struct FilterFX: Codable, Hashable {
    var grain = 0.0
    var grainSize = 0.4
    var vignette = 0.0
    var halation = 0.0

    var isEmpty: Bool { grain < 0.001 && vignette < 0.001 && halation < 0.001 }

    /// Which effects the filter comes with, so its Adjust menu shows a slider for each (and only those).
    var uses: (grain: Bool, vignette: Bool, halation: Bool) { (grain > 0.001, vignette > 0.001, halation > 0.001) }
}

/// What a filter is: its colors (a 3D LUT, made from a formula or read from a .cube file) and optional film
/// effects. Made so a filter of your own can later be the same thing: a LUT plus effect settings.
struct FilterDef: Identifiable, Hashable {
    enum Colors: Hashable {
        case builtIn(String)        // FilterLooks formula
        case lut(String)            // file in LUTLibrary.folder
        case bundled(String)        // .cube that ships in the app (Resources), name without extension
        case sLog3(SLog3.Gamut, String)   // Sony S-Log3 brought to the look of that bundled Apple Log .cube
        case own                    // a look saved from Adjust (`LookFilter.own`)
    }

    let id: String
    let name: String
    let colors: Colors
    /// The log this filter turns into normal colors (nil: a look for ordinary pictures).
    var log: LogCurve? {
        switch colors {
        case .bundled: return .appleLog
        case .sLog3(let gamut, _): return LogCurve(gamut)
        case .builtIn, .lut, .own: return nil
        }
    }
    var fx = FilterFX()
    /// Black and white (the gallery groups them).
    var mono = false
}

enum FilterLibrary {
    /// The filters that come with the app, in gallery order.
    static let builtIn: [FilterDef] = [
        FilterDef(id: "bw", name: "BW", colors: .builtIn("bw"), mono: true),
        FilterDef(id: "bwPunch", name: "BW Punchy", colors: .builtIn("bwPunch"), mono: true),
        FilterDef(id: "bwVintage", name: "BW Vintage", colors: .builtIn("bwVintage"),
                  fx: FilterFX(grain: 0.45, grainSize: 0.5, vignette: 0.45, halation: 0.35), mono: true),
        FilterDef(id: "orangeTeal", name: "Orange / Teal", colors: .builtIn("orangeTeal")),
        FilterDef(id: "retro", name: "Retro", colors: .builtIn("retro"), fx: FilterFX(grain: 0.2, vignette: 0.2)),
        FilterDef(id: "warmFilm", name: "Warm Film", colors: .builtIn("warmFilm"), fx: FilterFX(grain: 0.25, grainSize: 0.35)),
        FilterDef(id: "coolNight", name: "Cool Night", colors: .builtIn("coolNight"), fx: FilterFX(vignette: 0.3)),
        FilterDef(id: "bleach", name: "Bleach Bypass", colors: .builtIn("bleach")),
        FilterDef(id: "matte", name: "Faded Matte", colors: .builtIn("matte")),
        FilterDef(id: "vivid", name: "Vivid Pop", colors: .builtIn("vivid")),
        FilterDef(id: "vhs", name: "VHS", colors: .builtIn("vhs"), fx: FilterFX(grain: 0.15, grainSize: 0.6)),
    ]

    /// Grading for iPhone ProRes Log (Apple Log, Rec.2020) footage: each takes the flat log picture to a finished
    /// Rec.709 one, so they only look right on log clips (their own tab in the gallery). Neutral = Apple Log decoded
    /// with Apple's published curve, Rec.2020 to Rec.709, a gentle filmic curve (18 % grey to 0.445). Cinematic and
    /// Film are film emulations made with Spectral Film LUT (Jan Lohse, MIT) from Kodak's published film data:
    /// Vision3 250D on 2393 print, and Vision3 500T on 2383 print with the app's grain, halation and a little vignette.
    static let appleLog: [FilterDef] = [
        FilterDef(id: "logNeutral", name: "Log Neutral", colors: .bundled("LogNeutral")),
        FilterDef(id: "logCinematic", name: "Log Cinematic", colors: .bundled("LogCinematic")),
        FilterDef(id: "logFilm", name: "Log Film", colors: .bundled("LogFilm"),
                  fx: FilterFX(grain: 0.35, grainSize: 0.4, vignette: 0.15, halation: 0.4)),
    ]

    /// The same looks for Sony S-Log3 footage (`SLog3`): Sony's own curve and gamut decoded, then the look of the Apple
    /// Log filter of that name. The first three are for S-Gamut3.Cine (what most people shoot), the last one is Neutral
    /// for S-Gamut3.
    static let sonyLog: [FilterDef] = [
        FilterDef(id: "sLog3Neutral", name: "S-Log3 Neutral", colors: .sLog3(.cine, "LogNeutral")),
        FilterDef(id: "sLog3Cinematic", name: "S-Log3 Cinematic", colors: .sLog3(.cine, "LogCinematic")),
        FilterDef(id: "sLog3Film", name: "S-Log3 Film", colors: .sLog3(.cine, "LogFilm"),
                  fx: FilterFX(grain: 0.35, grainSize: 0.4, vignette: 0.15, halation: 0.4)),
        FilterDef(id: "sGamut3Neutral", name: "S-Gamut3 Neutral", colors: .sLog3(.full, "LogNeutral")),
    ]

    /// Every filter that only suits log footage (the LOG tab).
    static let log: [FilterDef] = appleLog + sonyLog

    /// The log each of them was made for, by its key.
    static let logCurves: [String: LogCurve] = Dictionary(uniqueKeysWithValues: log.compactMap { d in d.log.map { (d.id, $0) } })

    static func lutID(_ file: String) -> String { "lut:" + file }

    /// Any filter by its key (an imported LUT whose file is gone: nil, the picture stays as it is).
    static func def(_ id: String) -> FilterDef? {
        if let d = builtIn.first(where: { $0.id == id }) ?? log.first(where: { $0.id == id }) { return d }
        if id.hasPrefix("my:") { return MyFilterStore.filter(id).map(def) }
        guard id.hasPrefix("lut:") else { return nil }
        let file = String(id.dropFirst(4))
        guard FileManager.default.fileExists(atPath: LUTLibrary.folder.appendingPathComponent(file).path) else { return nil }
        return FilterDef(id: id, name: LUTLibrary.title(file), colors: .lut(file))
    }

    static func def(_ f: MyFilter) -> FilterDef { FilterDef(id: f.id, name: f.name, colors: .own) }

    /// The filter as it goes on a clip (a saved one carries its look).
    static func pick(_ id: String) -> LookFilter {
        LookFilter(id: id, own: id.hasPrefix("my:") ? MyFilterStore.filter(id) : nil)
    }
}

/// Imported .cube LUTs, kept in Application Support/LUTs.
enum LUTLibrary {
    static var folder: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("LUTs", isDirectory: true)
    }

    /// The imported files, newest first.
    static func files() -> [String] {
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.creationDateKey]) else { return [] }
        let cubes = urls.filter { $0.pathExtension.lowercased() == "cube" }
        func date(_ u: URL) -> Date { (try? u.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast }
        return cubes.sorted { date($0) > date($1) }.map(\.lastPathComponent)
    }

    static func title(_ file: String) -> String {
        (file as NSString).deletingPathExtension.replacingOccurrences(of: "_", with: " ")
    }

    /// Copies .cube files in (only ones that read as a LUT). Returns how many were added.
    @discardableResult
    static func add(_ urls: [URL]) -> Int {
        let fm = FileManager.default
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        var n = 0
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let read = (try? String(contentsOf: url, encoding: .utf8)) ?? (try? String(contentsOf: url, encoding: .isoLatin1))
            guard let text = read, CubeLUT.parse(text) != nil else { continue }
            var name = url.lastPathComponent
            if url.pathExtension.lowercased() != "cube" { name += ".cube" }
            var dest = folder.appendingPathComponent(name)
            var k = 2
            while fm.fileExists(atPath: dest.path) {
                dest = folder.appendingPathComponent("\((name as NSString).deletingPathExtension) \(k).cube")
                k += 1
            }
            if (try? text.write(to: dest, atomically: true, encoding: .utf8)) != nil { n += 1 }
        }
        if n > 0 { Task { @MainActor in CloudFiles.shared.sync() } }
        return n
    }

    static func remove(_ file: String) {
        try? FileManager.default.removeItem(at: folder.appendingPathComponent(file))
        CloudFiles.removed("LUTs", file)
    }
}

/// A 3D LUT as Core Image wants it: size³ RGBA floats, red changing fastest, over the 0...1 domain.
struct CubeLUT {
    let size: Int
    let data: [Float]

    /// Only greys come out of it.
    var isMono: Bool {
        stride(from: 0, to: data.count, by: 4).allSatisfy { i in
            abs(data[i] - data[i + 1]) < 0.002 && abs(data[i + 1] - data[i + 2]) < 0.002
        }
    }

    /// Reads a .cube file (Resolve and others): a 3D LUT up to 65 points, or a 1D LUT (made into 3D), with
    /// DOMAIN_MIN / DOMAIN_MAX (other domains are resampled onto 0...1).
    static func parse(_ text: String) -> CubeLUT? {
        var size3 = 0, size1 = 0
        var lo: [Double] = [0, 0, 0], hi: [Double] = [1, 1, 1]
        var rows: [(Double, Double, Double)] = []
        rows.reserveCapacity(36_000)
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            let parts = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
            guard let head = parts.first else { continue }
            switch head.uppercased() {
            case "TITLE": continue
            case "LUT_3D_SIZE": size3 = Int(parts.dropFirst().first ?? "") ?? 0
            case "LUT_1D_SIZE": size1 = Int(parts.dropFirst().first ?? "") ?? 0
            case "DOMAIN_MIN": lo = parts.dropFirst().compactMap { Double($0) }
            case "DOMAIN_MAX": hi = parts.dropFirst().compactMap { Double($0) }
            case "LUT_3D_INPUT_RANGE", "LUT_1D_INPUT_RANGE":
                let v = parts.dropFirst().compactMap { Double($0) }
                if v.count == 2 { lo = [v[0], v[0], v[0]]; hi = [v[1], v[1], v[1]] }
            default:
                let v = parts.compactMap { Double($0) }
                if v.count == 3 { rows.append((v[0], v[1], v[2])) }
            }
        }
        guard lo.count == 3, hi.count == 3 else { return nil }
        if size3 >= 2, size3 <= 65, rows.count >= size3 * size3 * size3 {
            let n = size3
            func at(_ r: Int, _ g: Int, _ b: Int) -> (Double, Double, Double) { rows[r + n * (g + n * b)] }
            let plain = lo == [0, 0, 0] && hi == [1, 1, 1]
            if plain {
                var d = [Float](repeating: 1, count: n * n * n * 4)
                for i in 0..<(n * n * n) {
                    d[i * 4] = Float(rows[i].0); d[i * 4 + 1] = Float(rows[i].1); d[i * 4 + 2] = Float(rows[i].2)
                }
                return CubeLUT(size: n, data: d)
            }
            // another input domain: sample it over 0...1
            let top: Double = Double(n - 1)
            return make(33) { (c: [Double]) -> (Double, Double, Double) in
                let u: [Double] = [unit(c[0], lo[0], hi[0]) * top, unit(c[1], lo[1], hi[1]) * top, unit(c[2], lo[2], hi[2]) * top]
                return trilinear(u, n, at)
            }
        }
        if size1 >= 2, rows.count >= size1 {
            let n = size1
            func channel(_ row: (Double, Double, Double), _ k: Int) -> Double { k == 0 ? row.0 : (k == 1 ? row.1 : row.2) }
            func curve(_ v: Double, _ k: Int) -> Double {
                let x: Double = unit(v, lo[k], hi[k]) * Double(n - 1)
                let i: Int = min(Int(x), n - 2)
                let f: Double = x - Double(i)
                let a: Double = channel(rows[i], k)
                let b: Double = channel(rows[i + 1], k)
                return a + (b - a) * f
            }
            return make(33) { (c: [Double]) -> (Double, Double, Double) in (curve(c[0], 0), curve(c[1], 1), curve(c[2], 2)) }
        }
        return nil
    }

    /// Where v sits between lo and hi, as 0...1.
    private static func unit(_ v: Double, _ lo: Double, _ hi: Double) -> Double {
        let span: Double = max(hi - lo, 1e-9)
        return min(max((v - lo) / span, 0), 1)
    }

    private static func clamp01(_ v: Double) -> Float { Float(min(max(v, 0), 1)) }

    /// A cube of `n` points from a formula on 0...1 values.
    static func make(_ n: Int, _ f: ([Double]) -> (Double, Double, Double)) -> CubeLUT {
        var d = [Float](repeating: 1, count: n * n * n * 4)
        let s = 1 / Double(n - 1)
        var i = 0
        for b in 0..<n {
            for g in 0..<n {
                for r in 0..<n {
                    let o = f([Double(r) * s, Double(g) * s, Double(b) * s])
                    d[i] = clamp01(o.0)
                    d[i + 1] = clamp01(o.1)
                    d[i + 2] = clamp01(o.2)
                    i += 4
                }
            }
        }
        return CubeLUT(size: n, data: d)
    }

    /// The LUT's color for an input (0...1, trilinear like the picture gets it).
    func sample(_ r: Double, _ g: Double, _ b: Double) -> (Double, Double, Double) {
        let n = size, top = Double(size - 1)
        func grid(_ v: Double) -> Double { min(max(v, 0), 1) * top }
        return Self.trilinear([grid(r), grid(g), grid(b)], n) { r, g, b in
            let i = (r + n * (g + n * b)) * 4
            return (Double(data[i]), Double(data[i + 1]), Double(data[i + 2]))
        }
    }

    private static func trilinear(_ u: [Double], _ n: Int, _ at: (Int, Int, Int) -> (Double, Double, Double)) -> (Double, Double, Double) {
        let i0: [Int] = u.map { min(Int($0), n - 2) }
        let f: [Double] = [u[0] - Double(i0[0]), u[1] - Double(i0[1]), u[2] - Double(i0[2])]
        var r = 0.0, g = 0.0, b = 0.0
        for corner in 0..<8 {
            let dr: Int = corner & 1
            let dg: Int = (corner >> 1) & 1
            let db: Int = (corner >> 2) & 1
            let wr: Double = dr == 1 ? f[0] : 1 - f[0]
            let wg: Double = dg == 1 ? f[1] : 1 - f[1]
            let wb: Double = db == 1 ? f[2] : 1 - f[2]
            let w: Double = wr * wg * wb
            let v = at(i0[0] + dr, i0[1] + dg, i0[2] + db)
            r += v.0 * w
            g += v.1 * w
            b += v.2 * w
        }
        return (r, g, b)
    }
}

/// The built-in looks as formulas on display values (0...1).
enum FilterLooks {
    static func lut(_ name: String) -> CubeLUT {
        CubeLUT.make(33) { c in
            let o = apply(name, (c[0], c[1], c[2]))
            return (o.0, o.1, o.2)
        }
    }

    typealias RGB = (Double, Double, Double)

    static func apply(_ name: String, _ c: RGB) -> RGB {
        switch name {
        case "bw":
            let l: Double = s(luma(c), 1.5)
            return (l, l, l)
        case "bwPunch":
            // crushed blacks, blown whites, hard contrast
            let x: Double = (luma(c) - 0.07) / 0.83
            let l: Double = s(clamp(x), 7)
            return (l, l, l)
        case "bwVintage":
            let l: Double = 0.09 + s(luma(c), 3.5) * 0.83
            return add((l, l, l), 0.012, 0, -0.018)
        case "orangeTeal":
            let o: RGB = map(c) { s($0, 4.5) }
            let l: Double = luma(o)
            let ws: Double = (1 - l) * (1 - l)
            let wh: Double = l * l
            let r: Double = -0.05 * ws + 0.07 * wh
            let g: Double = 0.015 * ws + 0.02 * wh
            let b: Double = 0.07 * ws - 0.06 * wh
            return saturate(add(o, r, g, b), 1.12)
        case "retro":
            let o: RGB = saturate(map(c) { lifted($0, 0.08, 0.86, 2.5) }, 1.3)
            return add(o, 0.02, 0.005, -0.02)
        case "warmFilm":
            let o: RGB = map(c) { lifted($0, 0.04, 0.92, 3.5) }
            // greens a touch quieter, everything slightly warm
            let green: Double = max(0, o.1 - max(o.0, o.2))
            return saturate(add(o, 0.03, 0.008 - green * 0.25, -0.03), 0.94)
        case "coolNight":
            let base: RGB = map(c) { s($0 * 0.93, 3.5) }
            let l: Double = luma(base)
            let ws: Double = (1 - l) * (1 - l)
            // skin (warm, moderately saturated) keeps its color
            let k: Double = 1 - skinWeight(c) * 0.8
            let r: Double = -(0.03 + 0.03 * ws) * k
            let b: Double = (0.04 + 0.07 * ws) * k
            return saturate(add(base, r, -0.005 * k, b), 0.9)
        case "bleach":
            let gray: Double = s(luma(c), 7.5) * 0.15
            let o: RGB = map(saturate(c, 0.45)) { s($0, 7.5) * 0.85 + gray }
            return o
        case "matte":
            return saturate(map(c) { lifted($0, 0.12, 0.8, 2) }, 0.85)
        case "vhs":
            // a tape copy: washed out, blacks lifted to a dull gray, whites dimmed, colors a bit thin and warm-magenta
            let o: RGB = map(c) { lifted($0, 0.07, 0.84, 2.2) }
            let red: Double = max(0, o.0 - max(o.1, o.2))
            return saturate(add(o, 0.012 + red * 0.08, -0.012, 0.01), 0.78)
        case "vivid":
            // more color where there is little, contrast
            let o: RGB = map(c) { s($0, 5) }
            let more: Double = 1.15 + 0.35 * (1 - chroma(o))
            return saturate(o, more)
        default:
            return c
        }
    }

    /// Contrast k, then the range squeezed into black...black + span (lifted shadows, softer whites).
    private static func lifted(_ x: Double, _ black: Double, _ span: Double, _ k: Double) -> Double {
        black + s(x, k) * span
    }

    private static func add(_ c: RGB, _ r: Double, _ g: Double, _ b: Double) -> RGB { (c.0 + r, c.1 + g, c.2 + b) }

    private static func clamp(_ x: Double) -> Double { min(max(x, 0), 1) }
    private static func luma(_ c: RGB) -> Double {
        let r: Double = 0.2126 * c.0
        let g: Double = 0.7152 * c.1
        let b: Double = 0.0722 * c.2
        return r + g + b
    }
    private static func map(_ c: RGB, _ f: (Double) -> Double) -> RGB { (f(c.0), f(c.1), f(c.2)) }

    private static func saturate(_ c: RGB, _ k: Double) -> RGB {
        let l: Double = luma(c)
        let r: Double = l + (c.0 - l) * k
        let g: Double = l + (c.1 - l) * k
        let b: Double = l + (c.2 - l) * k
        return (r, g, b)
    }

    private static func chroma(_ c: RGB) -> Double {
        let hi: Double = max(c.0, c.1, c.2)
        let lo: Double = min(c.0, c.1, c.2)
        return hi - lo
    }

    /// S-curve contrast around the middle (k ≈ 0 flat, bigger is harder), ends kept at 0 and 1.
    private static func s(_ value: Double, _ k: Double) -> Double {
        let x: Double = clamp(value)
        guard k > 0.01 else { return x }
        func f(_ v: Double) -> Double {
            let e: Double = exp(-k * (v - 0.5))
            return 1 / (1 + e)
        }
        let a: Double = f(0)
        let b: Double = f(1)
        return (f(x) - a) / (b - a)
    }

    /// How much a color looks like skin: warm hue (red to orange) with some but not much saturation.
    private static func skinWeight(_ c: RGB) -> Double {
        let mx: Double = max(c.0, c.1, c.2)
        let mn: Double = min(c.0, c.1, c.2)
        let range: Double = mx - mn
        guard mx > 0.08, range > 0.04, c.0 >= c.1, c.1 >= c.2 else { return 0 }
        let sat: Double = range / mx
        let hue: Double = (c.1 - c.2) / max(range, 1e-6) * 60       // 0 (red) ... 60 (yellow)
        let h: Double = max(0, 1 - abs(hue - 25) / 25)
        let w: Double = max(0, 1 - abs(sat - 0.4) / 0.35)
        return h * w
    }
}
