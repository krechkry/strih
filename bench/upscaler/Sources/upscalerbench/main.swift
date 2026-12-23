import Foundation
import UpscalerKit

setvbuf(stdout, nil, _IOLBF, 0)

let help = """
upscalerbench: porovnání upscalerů na Macu

  upscalerbench apple
      požádá macOS o stažení modelu Super Resolution od Applu
  upscalerbench srovnani MODELY ZABERY.json LUT.cube VYSTUP [jméno záběru ...]
      obrázky vedle sebe, videa a čísla podle seznamu záběrů
  upscalerbench rychlost MODELY MODEL ŠÍŘKAxVÝŠKA ZVĚTŠENÍ SNÍMKŮ [dlaždice ŠxV] [ane|gpu|cpu|all]
      čas na snímek a paměť jednoho modelu (plain, piper, esrgan, apple), na kresleném obrazu
"""

struct Speed: Codable {
    var model: String, units: String, input: String, scale: Int, tile: String, tiles: Int
    /// Milliseconds per frame in the model (middle, best) and the whole step with copying around.
    var ms: Double, best: Double, whole: Double
    var firstMs: Double, memory: Double, peak: Double, load: Double
}

func size(_ s: String) throws -> (Int, Int) {
    let p = s.split(separator: "x").compactMap { Int($0) }
    guard p.count == 2 else { throw Trouble("velikost piš jako 1280x720") }
    return (p[0], p[1])
}

let a = CommandLine.arguments
do {
    switch a.dropFirst().first {
    case "apple":
        try Models.downloadApple()
        print("model od Applu je připravený")

    case "srovnani" where a.count >= 6:
        let shots = try JSONDecoder().decode([Shot].self, from: Data(contentsOf: URL(fileURLWithPath: a[3])))
        let out = URL(fileURLWithPath: a[5]), only = a.dropFirst(6)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let c = Comparison(models: Models(root: URL(fileURLWithPath: a[2])), look: try LogLook(cubeFile: URL(fileURLWithPath: a[4])), out: out, work: FileManager.default.temporaryDirectory)
        let file = out.appendingPathComponent("cisla.json")
        var all = (try? JSONDecoder().decode([Score].self, from: Data(contentsOf: file))) ?? []
        for s in shots where only.isEmpty || only.contains(s.name) {
            let r = try autoreleasepool { try c.run(s) }
            for x in r {
                let l = x.likeness.map { String(format: "PSNR %.2f  SSIM %.4f  detail %.2f  správně %.2f", $0.psnr, $0.ssim, $0.detail, $0.match) } ?? ""
                let b = x.shimmer.map { String(format: "zrno %.3f", $0) } ?? "", v = x.flicker.map { String(format: "blikání %.3f", $0) } ?? "", d = x.stillShare.map { String(format: "(stojí %.0f %%)", $0 * 100) } ?? ""
                print("  \(x.model.padding(toLength: 34, withPad: " ", startingAt: 0)) \(l)  \(b)  \(v) \(d)  jas \(String(format: "%.4f", x.brightness))")
            }
            all.removeAll { $0.shot == s.name }
            all += r
            let e = JSONEncoder()
            e.outputFormatting = [.prettyPrinted, .sortedKeys]
            try e.encode(all).write(to: file)
        }

    case "rychlost" where a.count >= 7:
        guard let kind = Models.Kind(rawValue: a[3]) else { throw Trouble("model: plain, piper, esrgan nebo apple") }
        let (w, h) = try size(a[4]), scale = Int(a[5]) ?? 2, count = Int(a[6]) ?? 20
        let tile = a.count > 7 ? try size(a[7]) : nil, units = a.count > 8 ? a[8] : nil
        // a drawn picture that slowly moves (the networks take the same time for any picture)
        let frames = (0..<4).map { n in
            Picture(w: w, h: h) { x, y in
                let u = Float(x + n * 3), v = Float(y + n)
                let g = 0.5 + 0.25 * sin(u * 0.21) * cos(v * 0.17) + 0.15 * sin(u * 0.9 + v * 0.7)
                return (g, g * 0.8 + 0.1, 0.9 - g * 0.6)
            }
        }
        let empty = Memory.now
        let u = try Models(root: URL(fileURLWithPath: a[2])).make(kind, tile: tile, units: units)
        var ms: [Double] = [], whole: [Double] = [], first = 0.0
        for i in 0..<(count + 1) {
            u.modelSeconds = 0
            let t0 = Date()
            _ = try autoreleasepool { try u.enlarge(frames[[0, 1, 2, 3, 2, 1][i % 6]], scale: scale, fresh: i == 0) }
            let all = Date().timeIntervalSince(t0) * 1000
            if i == 0 { first = all } else { ms.append(u.modelSeconds * 1000); whole.append(all) }
        }
        var load = [0.0, 0, 0]
        getloadavg(&load, 3)
        let n = u as? Network
        let r = Speed(model: kind.rawValue, units: units ?? "vychozi", input: a[4], scale: scale, tile: a.count > 7 ? a[7] : "vychozi", tiles: n?.tiles(for: w, h) ?? 1,
                      ms: ms.sorted()[ms.count / 2], best: ms.min()!, whole: whole.sorted()[whole.count / 2], firstMs: first, memory: Memory.now - empty, peak: Memory.peak - empty, load: load[0])
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]
        print(String(decoding: try e.encode(r), as: UTF8.self))

    default:
        print(help)
        exit(a.count > 1 ? 1 : 0)
    }
} catch {
    print("chyba:", error)
    exit(1)
}
