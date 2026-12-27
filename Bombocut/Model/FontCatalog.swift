import CoreText
import os
import SwiftUI
import UIKit

/// How a family looks, for the font picker's tabs (a family can be in several).
enum FontLook: String, CaseIterable, Hashable {
    case light, fat, clean, round, technical, elegant, handwritten, wacky

    var title: String {
        switch self {
        case .light: return "Light"
        case .fat: return "Fat"
        case .clean: return "Clean"
        case .round: return "Round"
        case .technical: return "Technical"
        case .elegant: return "Elegant"
        case .handwritten: return "Handwritten"
        case .wacky: return "Wacky"
        }
    }
}

/// One font file of a family: a fixed weight, or a weight axis (`range`) when the file is variable.
struct FontFace: Hashable {
    let ps: String          // PostScript name, what CaptionStyle.fontName stores
    let weight: Double      // the file's own weight (a variable file's default)
    let italic: Bool
    var range: ClosedRange<Double>? = nil
}

/// A typeface with its weights and italics.
struct FontFamily: Identifiable, Hashable {
    let id: String
    let title: String
    let looks: [FontLook]
    /// The weight it starts with when picked (the cut that suits captions best).
    let defaultWeight: Double
    let faces: [FontFace]
    var imported = false

    var hasItalic: Bool { faces.contains { $0.italic } }

    /// The weights that can be picked (named steps of 100 on a weight axis, or the files there are).
    func weights(italic: Bool) -> [Double] {
        let pool = faces.filter { $0.italic == italic }
        let use = pool.isEmpty ? faces : pool
        var out = Set<Double>()
        for f in use {
            if let r = f.range {
                for w in stride(from: 100.0, through: 900.0, by: 100.0) where r.contains(w) { out.insert(w) }
                if out.isEmpty { out.insert(f.weight) }
            } else {
                out.insert(f.weight)
            }
        }
        return out.sorted()
    }

    /// The file and the axis value for a weight and slant (the nearest there is).
    func resolve(weight: Double, italic: Bool) -> (face: FontFace, weight: Double?) {
        let pool = faces.filter { $0.italic == italic }
        let use = pool.isEmpty ? faces : pool
        if let v = use.first(where: { $0.range != nil }), let r = v.range {
            return (v, min(max(weight, r.lowerBound), r.upperBound))
        }
        let f = use.min { abs($0.weight - weight) < abs($1.weight - weight) } ?? faces[0]
        return (f, nil)
    }
}

/// The fonts that come with the app (`bundled`, generated into FontCatalogData.swift) and the ones imported from
/// Files (`FontLibrary`). Everything is registered for this app the first time a font is needed.
enum FontCatalog {
    static let weightAxis = 0x7767_6874 as NSNumber   // 'wght'

    /// Makes the bundled and imported fonts usable by name (once per launch; safe from any thread).
    static func register() { _ = registered }

    private static let registered: Bool = {
        var urls = Bundle.main.urls(forResourcesWithExtension: "ttf", subdirectory: nil) ?? []
        urls += Bundle.main.urls(forResourcesWithExtension: "otf", subdirectory: nil) ?? []
        for url in urls { CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil) }
        // the imported ones always after the bundled ones, in the same order every launch
        for url in FontLibrary.storedFiles().sorted(by: { $0.path < $1.path }) { take(url) }
        return true
    }()

    /// A cut in an imported file that can't be reached by its name, because another font has it (a font of iOS, or one
    /// that came with an update of the app). It is drawn straight from the file.
    private struct Loose {
        let url: URL
        let cut: CTFontDescriptor
        let axis: Bool
        /// The name belongs to a font of iOS (or to nothing): the imported one goes first.
        let first: Bool
    }

    private static let unreachable = OSAllocatedUnfairLock<[String: Loose]>(uncheckedState: [:])

    /// Whether a registered font is from the app or from an imported file, not from iOS.
    private static func isOurs(_ font: UIFont) -> Bool {
        guard let name = file(of: font)?.lastPathComponent else { return false }
        return Bundle.main.url(forResource: name, withExtension: nil) != nil
            || FileManager.default.fileExists(atPath: FontLibrary.folder.appendingPathComponent(name).path)
    }

    /// Makes an imported file's fonts usable. False when iOS doesn't accept the file.
    @discardableResult
    static func take(_ url: URL) -> Bool {
        var err: Unmanaged<CFError>?
        if !CTFontManagerRegisterFontsForURL(url as CFURL, .process, &err) {
            // a name that is taken is no reason to turn the file down
            let code = err.map { CFErrorGetCode($0.takeRetainedValue()) }
            guard code == CTFontManagerError.alreadyRegistered.rawValue
                || code == CTFontManagerError.duplicatedName.rawValue else { return false }
        }
        // also when iOS says yes: it takes a variable font with some of its names taken, and says nothing
        for d in (CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor]) ?? [] {
            let f = CTFontCreateWithFontDescriptor(d, 20, nil) as UIFont
            let there = UIFont(name: f.fontName, size: 20)
            if let there, file(of: there)?.resolvingSymlinksInPath() == url.resolvingSymlinksInPath() { continue }
            let loose = Loose(url: url, cut: d, axis: weightRange(f) != nil, first: there.map { !isOurs($0) } ?? true)
            unreachable.withLockUnchecked { if $0[f.fontName] == nil { $0[f.fontName] = loose } }
        }
        return true
    }

    private static func file(of font: UIFont) -> URL? { CTFontCopyAttribute(font as CTFont, kCTFontURLAttribute) as? URL }

    /// An imported file is going away.
    static func drop(_ url: URL) {
        CTFontManagerUnregisterFontsForURL(url as CFURL, .process, nil)
        unreachable.withLockUnchecked { all in all = all.filter { $0.value.url != url } }
    }

    /// A font by its exact name, as it is in its file. `weighted`: a weight will be set on it, so a file with a weight
    /// axis goes before a plain one that took its name.
    private static func named(_ ps: String, weighted: Bool = false, size: CGFloat) -> UIFont? {
        let has = UIFont(name: ps, size: size)
        guard let own = unreachable.withLockUnchecked({ $0[ps] }) else { return has }
        if let has, !own.first, !(weighted && own.axis && weightRange(has) == nil) { return has }
        return CTFontCreateWithFontDescriptor(own.cut, size, nil) as UIFont
    }

    /// The weight a named cut of a variable font stands for (Figtree-ExtraBold: 800), nil for any other font.
    private static func cutWeight(_ font: UIFont) -> Double? {
        let set = CTFontCopyVariation(font as CTFont) as? [NSNumber: NSNumber]
        return set?[weightAxis]?.doubleValue
    }

    /// A font by PostScript name, at a weight on its weight axis when it has one (nil when it is missing).
    /// Names stored by older projects are found where they live now.
    static func font(_ name: String, weight: Double? = nil, size: CGFloat) -> UIFont? {
        register()
        var ps = name
        var w = weight
        if let l = legacy[name] {
            ps = l.ps
            if w == nil { w = l.weight }
        }
        guard let base = named(ps, weighted: w != nil, size: size) else { return nil }
        guard var w else { return base }
        // CoreText can drop a weight set exactly on the axis default (the font then draws in some other cut):
        // keep the value a hair off the default, inside the axis
        if let axis = weightRange(base) {
            w = min(max(w, axis.lo), axis.hi)
            if abs(w - axis.def) < 0.5 { w = axis.def + (axis.def + 0.5 <= axis.hi ? 0.5 : -0.5) }
        }
        let desc = CTFontDescriptorCreateCopyWithVariation(base.fontDescriptor as CTFontDescriptor, weightAxis, CGFloat(w))
        return CTFontCreateWithFontDescriptor(desc, size, nil) as UIFont
    }

    /// A font's weight axis: lowest, highest and default (nil when it has none).
    static func weightRange(_ font: UIFont) -> (lo: Double, hi: Double, def: Double)? {
        guard let axes = CTFontCopyVariationAxes(font as CTFont) as? [[String: Any]] else { return nil }
        for a in axes where (a[kCTFontVariationAxisIdentifierKey as String] as? NSNumber)?.intValue == weightAxis.intValue {
            let lo = (a[kCTFontVariationAxisMinimumValueKey as String] as? NSNumber)?.doubleValue ?? 0
            let hi = (a[kCTFontVariationAxisMaximumValueKey as String] as? NSNumber)?.doubleValue ?? 0
            let def = (a[kCTFontVariationAxisDefaultValueKey as String] as? NSNumber)?.doubleValue ?? lo
            return hi > lo ? (lo, hi, def) : nil
        }
        return nil
    }

    /// Every family to pick from: the bundled ones and the imported ones.
    @MainActor static var families: [FontFamily] { bundled + FontLibrary.shared.families }

    /// The family a stored font belongs to, with the weight and slant it is set to. Also for the name of a cut inside
    /// a variable font (Figtree-ExtraBold is Figtree at 800).
    @MainActor static func lookup(_ name: String?, weight: Double?) -> (family: FontFamily, weight: Double, italic: Bool)? {
        guard let name else { return nil }
        var ps = name
        var w = weight
        if let l = legacy[name] {
            ps = l.ps
            if w == nil { w = l.weight }
        }
        register()
        let all = families
        for fam in all {
            guard let f = fam.faces.first(where: { $0.ps == ps }) else { continue }
            if w == nil, f.range != nil { w = named(ps, size: 20).flatMap(cutWeight) }
            return (fam, w ?? f.weight, f.italic)
        }
        guard let font = named(ps, size: 20), let cut = cutWeight(font),
              let url = file(of: font) else { return nil }
        for (_, own) in FontLibrary.faces(in: url) {
            for fam in all {
                if let f = fam.faces.first(where: { $0.ps == own.ps }) { return (fam, w ?? cut, f.italic) }
            }
        }
        return nil
    }
}

/// What came out of adding font files.
struct FontImport {
    enum Why: CaseIterable { case unreadable, notFont, wrongKind, refused }
    struct Failure { let file: String; let why: Why }

    /// PostScript names of the new ones.
    var added: [String] = []
    /// The ones the app has already, each as its family at the weight and slant of the file.
    var known: [(family: FontFamily, weight: Double, italic: Bool)] = []
    var failed: [Failure] = []

    /// The font to pick right away: the only one that was tried, and the app has it.
    var only: (family: FontFamily, weight: Double, italic: Bool)? {
        guard added.isEmpty, failed.isEmpty, let k = known.first,
              known.allSatisfy({ $0.family.id == k.family.id && $0.weight == k.weight && $0.italic == k.italic }) else { return nil }
        return k
    }

    /// What to say about it, nil when everything was simply added.
    var note: String? {
        var lines: [String] = []
        let have = Self.list(known.map(\.family.title))
        if have.count == 1 {
            lines.append(String(format: loc("%@ is already here."), have.text))
        } else if have.count > 1 {
            lines.append(String(format: loc("Already here: %@."), have.text))
        }
        for why in Why.allCases {
            let files = Self.list(failed.filter { $0.why == why }.map(\.file))
            guard files.count > 0 else { continue }
            let say: String
            switch why {
            case .unreadable: say = loc("Can't read %@. Is it downloaded?")
            case .notFont: say = loc("Not a working font: %@.")
            case .wrongKind: say = loc("Only .ttf and .otf work: %@.")
            case .refused: say = loc("iOS didn't accept %@.")
            }
            lines.append(String(format: say, files.text))
        }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    /// Names in a row, each once, the first three.
    private static func list(_ names: [String]) -> (text: String, count: Int) {
        var out: [String] = []
        for n in names where !out.contains(n) { out.append(n) }
        return (out.prefix(3).joined(separator: ", ") + (out.count > 3 ? "…" : ""), out.count)
    }
}

/// Fonts you add from Files (.ttf, .otf): copied into the app, registered, grouped into families by name.
@MainActor
final class FontLibrary: ObservableObject {
    static let shared = FontLibrary()

    @Published private(set) var families: [FontFamily] = []

    private init() { reload() }

    nonisolated static var folder: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Fonts", isDirectory: true)
    }

    nonisolated static func storedFiles() -> [URL] {
        let all = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return all.filter { ["ttf", "otf"].contains($0.pathExtension.lowercased()) }
    }

    /// Takes in files picked in Files. Reading them can mean waiting for iCloud, so that part is off the main thread.
    func bring(_ urls: [URL]) async -> FontImport {
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("Fonts-" + UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: temp) }
        let got = await Task.detached(priority: .userInitiated) { Self.read(urls, into: temp) }.value
        var out = add(got.files)
        out.failed = got.failed + out.failed
        return out
    }

    /// Copies of the picked files, each in a folder of its own (two can have the same name).
    nonisolated private static func read(_ urls: [URL], into temp: URL) -> (files: [URL], failed: [FontImport.Failure]) {
        let fm = FileManager.default
        var files: [URL] = [], failed: [FontImport.Failure] = []
        for (i, url) in urls.enumerated() {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let folder = temp.appendingPathComponent("\(i)", isDirectory: true)
            let copy = folder.appendingPathComponent(url.lastPathComponent)
            try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
            var err: NSError?, ok = false
            // a file that is still in iCloud is downloaded here
            NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &err) { src in
                ok = (try? fm.copyItem(at: src, to: copy)) != nil
            }
            if ok { files.append(copy) } else { failed.append(.init(file: url.lastPathComponent, why: .unreadable)) }
        }
        return (files, failed)
    }

    /// Copies font files in and registers them. A font the app already has (bundled or imported, by PostScript name)
    /// is not added again, the result says which one it is.
    @discardableResult
    func add(_ urls: [URL]) -> FontImport {
        let fm = FileManager.default
        try? fm.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        FontCatalog.register()
        var out = FontImport()
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let file = url.lastPathComponent
            func fail(_ why: FontImport.Why) { out.failed.append(.init(file: file, why: why)) }
            guard ["ttf", "otf"].contains(url.pathExtension.lowercased()) else { fail(.wrongKind); continue }
            guard fm.isReadableFile(atPath: url.path) else { fail(.unreadable); continue }
            guard let ps = Self.faces(in: url).first?.face.ps else { fail(.notFont); continue }
            if out.added.contains(ps) { continue }   // the same font twice in one go (.ttf and .otf)
            if let have = FontCatalog.lookup(ps, weight: nil) { out.known.append(have); continue }
            let dst = Self.place(file, ps: ps)
            guard (try? fm.copyItem(at: url, to: dst)) != nil else { fail(.unreadable); continue }
            guard FontCatalog.take(dst) else {
                try? fm.removeItem(at: dst)
                fail(.refused)
                continue
            }
            out.added.append(ps)
            reload()
        }
        if !out.added.isEmpty { CloudFiles.shared.sync() }
        return out
    }

    /// Where a new font goes: under its own file name, or its PostScript name when another font has that file name.
    private static func place(_ file: String, ps: String) -> URL {
        let ext = (file as NSString).pathExtension
        let ps = ps.replacingOccurrences(of: "/", with: "-")
        var url = folder.appendingPathComponent(file)
        var n = 1
        while FileManager.default.fileExists(atPath: url.path) {
            url = folder.appendingPathComponent(n == 1 ? "\(ps).\(ext)" : "\(ps) \(n).\(ext)")
            n += 1
        }
        return url
    }

    /// Removes an imported family's files (videos that used it fall back to the default font).
    func remove(_ family: FontFamily) {
        for url in Self.storedFiles() where Self.faces(in: url).contains(where: { f in family.faces.contains { $0.ps == f.face.ps } }) {
            FontCatalog.drop(url)
            try? FileManager.default.removeItem(at: url)
            CloudFiles.removed("Fonts", url.lastPathComponent)
        }
        reload()
    }

    func reload() {
        FontCatalog.register()
        var byFamily: [String: [FontFace]] = [:]
        for url in Self.storedFiles() {
            for (fam, face) in Self.faces(in: url) { byFamily[fam, default: []].append(face) }
        }
        families = byFamily.keys.sorted().map { name in
            let faces = byFamily[name]!.sorted { ($0.italic ? 1 : 0, $0.weight) < ($1.italic ? 1 : 0, $1.weight) }
            let upright = faces.filter { !$0.italic }
            let start = upright.contains { $0.range != nil } ? 700 : (upright.min { abs($0.weight - 400) < abs($1.weight - 400) }?.weight ?? 400)
            return FontFamily(id: "imported." + name, title: name, looks: [], defaultWeight: start, faces: faces, imported: true)
        }
    }

    /// The fonts in a file: family name and face (weight from the OS/2 table, weight axis when variable).
    nonisolated static func faces(in url: URL) -> [(family: String, face: FontFace)] {
        guard let descs = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor] else { return [] }
        return descs.compactMap { d in
            let font = CTFontCreateWithFontDescriptor(d, 20, nil)
            let ps = CTFontCopyPostScriptName(font) as String
            let family = CTFontCopyFamilyName(font) as String
            let traits = CTFontGetSymbolicTraits(font)
            let style = (CTFontCopyName(font, kCTFontStyleNameKey) as String?) ?? ""
            let italic = traits.contains(.traitItalic) || style.localizedCaseInsensitiveContains("italic")
                || style.localizedCaseInsensitiveContains("oblique")
            var weight = 400.0
            if let os2 = CTFontCopyTable(font, CTFontTableTag(kCTFontTableOS2), []) as Data?, os2.count >= 6 {
                weight = Double(UInt16(os2[4]) << 8 | UInt16(os2[5]))
            }
            var range: ClosedRange<Double>?
            if let axes = CTFontCopyVariationAxes(font) as? [[String: Any]] {
                for a in axes where (a[kCTFontVariationAxisIdentifierKey as String] as? NSNumber)?.intValue == FontCatalog.weightAxis.intValue {
                    let lo = (a[kCTFontVariationAxisMinimumValueKey as String] as? NSNumber)?.doubleValue ?? weight
                    let hi = (a[kCTFontVariationAxisMaximumValueKey as String] as? NSNumber)?.doubleValue ?? weight
                    let def = (a[kCTFontVariationAxisDefaultValueKey as String] as? NSNumber)?.doubleValue ?? weight
                    if hi > lo { range = lo...hi; weight = def }
                }
            }
            return (family, FontFace(ps: ps, weight: weight, italic: italic, range: range))
        }
    }
}
