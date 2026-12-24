import Accelerate
import CoreML
import CoreVideo
import Foundation
import VideoToolbox

/// One way of making a picture bigger.
public protocol Upscaler: AnyObject {
    var name: String { get }
    /// How many times bigger one pass makes the picture.
    var factor: Int { get }
    /// Seconds spent in the model itself since the last reset (without copying pictures around).
    var modelSeconds: Double { get set }
    /// `fresh`: a new clip starts, forget the frames before.
    func up(_ p: Picture, fresh: Bool) throws -> Picture
}

extension Upscaler {
    /// Exactly `scale` times bigger: a 2x model runs again for 4x, a 4x model is shrunk for 2x.
    public func enlarge(_ p: Picture, scale: Int, fresh: Bool) throws -> Picture {
        var out = p, done = 1
        while done < scale { out = try up(out, fresh: fresh); done *= factor }
        return out.resized(w: p.w * scale, h: p.h * scale).clamped()
    }
}

/// The ordinary resize.
public final class Plain: Upscaler {
    public let name = "Obyčejné zvětšení", factor = 4
    public var modelSeconds = 0.0
    public init() {}
    public func up(_ p: Picture, fresh: Bool) -> Picture { p.resized(w: p.w * 4, h: p.h * 4) }
}

/// A Core ML network that sees the picture in tiles. Every tile is read with a border as wide as the network can
/// see and only its middle is kept, so the result is the same as from one big picture: no seams.
public final class Network: Upscaler {
    public let name: String, factor: Int
    public var modelSeconds = 0.0
    let model: MLModel, input: String, output: String, tile: (w: Int, h: Int), border: Int, half: Bool

    /// `border`: number of 3x3 layers in the network = how many pixels around it sees.
    public init(name: String, package: URL, factor: Int, tile: (Int, Int), border: Int, units: MLComputeUnits) throws {
        self.name = name
        self.factor = factor
        self.tile = (tile.0, tile.1)
        self.border = border
        let c = MLModelConfiguration()
        c.computeUnits = units
        let compiled = try Network.compiled(package)
        model = try MLModel(contentsOf: compiled, configuration: c)
        input = model.modelDescription.inputDescriptionsByName.keys.first!
        output = model.modelDescription.outputDescriptionsByName.keys.first!
        half = model.modelDescription.inputDescriptionsByName[input]!.multiArrayConstraint!.dataType == .float16
    }

    /// Compiles once and keeps the result next to the package.
    static func compiled(_ package: URL) throws -> URL {
        let kept = package.deletingPathExtension().appendingPathExtension("mlmodelc")
        if FileManager.default.fileExists(atPath: kept.path) { return kept }
        let made = try MLModel.compileModel(at: package)
        try? FileManager.default.moveItem(at: made, to: kept)
        return FileManager.default.fileExists(atPath: kept.path) ? kept : made
    }

    /// Where the tiles start and which part of them is kept, along one side.
    static func steps(_ length: Int, tile: Int, border: Int) -> [(start: Int, keep: Range<Int>)] {
        if length == tile { return [(0, 0..<tile)] }
        let inner = tile - 2 * border
        var list: [(Int, Range<Int>)] = [], at = 0
        while at < length {
            let n = min(inner, length - at)
            list.append((at - border, border..<(border + n)))
            at += n
        }
        return list
    }

    public func tiles(for w: Int, _ h: Int) -> Int {
        Network.steps(w, tile: tile.w, border: border).count * Network.steps(h, tile: tile.h, border: border).count
    }

    public func up(_ p: Picture, fresh: Bool) throws -> Picture {
        let f = factor, big = (w: p.w * f, h: p.h * f)
        var out = [[Float]](repeating: [Float](repeating: 0, count: big.w * big.h), count: 3)
        for row in Network.steps(p.h, tile: tile.h, border: border) {
            for col in Network.steps(p.w, tile: tile.w, border: border) {
                let piece = p.window(x: col.start, y: row.start, w: tile.w, h: tile.h)
                let made = try run(piece)
                for k in 0..<3 {
                    made[k].withUnsafeBufferPointer { s in
                        out[k].withUnsafeMutableBufferPointer { d in
                            let left = (col.start + col.keep.lowerBound) * f, n = col.keep.count * f
                            for y in (row.keep.lowerBound * f)..<(row.keep.upperBound * f) {
                                let to = (row.start * f + y) * big.w + left
                                (d.baseAddress! + to).update(from: s.baseAddress! + y * tile.w * f + col.keep.lowerBound * f, count: n)
                            }
                        }
                    }
                }
            }
        }
        return Picture(w: big.w, h: big.h, planes: out)
    }

    /// One tile through the network.
    private func run(_ p: Picture) throws -> [[Float]] {
        let n = p.w * p.h
        let a = try MLMultiArray(shape: [1, 3, p.h as NSNumber, p.w as NSNumber], dataType: half ? .float16 : .float32)
        a.withUnsafeMutableBytes { raw, strides in
            for k in 0..<3 {
                p.planes[k].withUnsafeBufferPointer { s in
                    if half {
                        let d = raw.bindMemory(to: Float16.self).baseAddress! + k * strides[1]
                        for y in 0..<p.h { Network.toHalf(s.baseAddress! + y * p.w, d + y * strides[2], p.w) }
                    } else {
                        let d = raw.bindMemory(to: Float.self).baseAddress! + k * strides[1]
                        for y in 0..<p.h { (d + y * strides[2]).update(from: s.baseAddress! + y * p.w, count: p.w) }
                    }
                }
            }
        }
        _ = n
        let feed = try MLDictionaryFeatureProvider(dictionary: [input: a])
        let t0 = DispatchTime.now().uptimeNanoseconds
        let result = try model.prediction(from: feed)
        modelSeconds += Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e9
        let o = result.featureValue(for: output)!.multiArrayValue!
        let w = p.w * factor, h = p.h * factor
        var planes = [[Float]](repeating: [Float](repeating: 0, count: w * h), count: 3)
        o.withUnsafeBytes { raw in
            let strides = o.strides.map(\.intValue), type = o.dataType
            for k in 0..<3 {
                planes[k].withUnsafeMutableBufferPointer { d in
                    for y in 0..<h {
                        let at = k * strides[1] + y * strides[2]
                        if type == .float16 {
                            Network.toFloat(raw.bindMemory(to: Float16.self).baseAddress! + at, d.baseAddress! + y * w, w)
                        } else {
                            (d.baseAddress! + y * w).update(from: raw.bindMemory(to: Float.self).baseAddress! + at, count: w)
                        }
                    }
                }
            }
        }
        return planes
    }

    private static func toHalf(_ s: UnsafePointer<Float>, _ d: UnsafeMutablePointer<Float16>, _ n: Int) {
        var a = vImage_Buffer(data: UnsafeMutableRawPointer(mutating: s), height: 1, width: vImagePixelCount(n), rowBytes: n * 4)
        var b = vImage_Buffer(data: d, height: 1, width: vImagePixelCount(n), rowBytes: n * 2)
        vImageConvert_PlanarFtoPlanar16F(&a, &b, 0)
    }

    private static func toFloat(_ s: UnsafePointer<Float16>, _ d: UnsafeMutablePointer<Float>, _ n: Int) {
        var a = vImage_Buffer(data: UnsafeMutableRawPointer(mutating: s), height: 1, width: vImagePixelCount(n), rowBytes: n * 2)
        var b = vImage_Buffer(data: d, height: 1, width: vImagePixelCount(n), rowBytes: n * 4)
        vImageConvert_Planar16FtoPlanarF(&a, &b, 0)
    }
}

/// Apple's Super Resolution from VideoToolbox (macOS 26 and newer): 4x only, it also looks at the frame before.
/// Portrait video is turned on its side, because the video kind refuses it.
public final class AppleScaler: Upscaler {
    public let name = "Apple Super Resolution", factor = 4
    public var modelSeconds = 0.0
    private let still: Bool
    private var processor: VTFrameProcessor?, config: VTSuperResolutionScalerConfiguration?
    private var last: (source: VTFrameProcessorFrame, result: VTFrameProcessorFrame)?
    private var count: Int64 = 0

    /// `still`: the kind for photos (no frame before).
    public init(still: Bool = false) { self.still = still }

    public func up(_ p: Picture, fresh: Bool) throws -> Picture {
        if p.h > p.w { return try wide(p.turned(clockwise: true), fresh: fresh).turned(clockwise: false) }
        return try wide(p, fresh: fresh)
    }

    private func start(_ w: Int, _ h: Int) throws {
        guard w <= 1920, h <= 1080 else { throw Trouble("Apple bere nejvýš 1920 x 1080, dostal \(w) x \(h)") }
        guard let c = VTSuperResolutionScalerConfiguration(frameWidth: w, frameHeight: h, scaleFactor: 4, inputType: still ? .image : .video,
                                                           usePrecomputedFlow: false, qualityPrioritization: .normal, revision: .revision1)
        else { throw Trouble("Apple odmítl \(w) x \(h)") }
        guard c.configurationModelStatus == .ready else { throw Trouble("Model od Applu není stažený (příkaz apple)") }
        processor?.endSession()
        let v = VTFrameProcessor()
        try v.startSession(configuration: c)
        processor = v
        config = c
        last = nil
    }

    private func buffer(_ w: Int, _ h: Int, _ attributes: [String: any Sendable]) throws -> CVPixelBuffer {
        var a = attributes as [String: Any]
        a[kCVPixelBufferWidthKey as String] = w
        a[kCVPixelBufferHeightKey as String] = h
        a[kCVPixelBufferPixelFormatTypeKey as String] = kCVPixelFormatType_64RGBAHalf
        a[kCVPixelBufferIOSurfacePropertiesKey as String] = [:] as [String: Any]
        var b: CVPixelBuffer?
        let e = CVPixelBufferCreate(nil, w, h, kCVPixelFormatType_64RGBAHalf, a as CFDictionary, &b)
        guard let b else { throw Trouble("bez místa na snímek (\(e))") }
        CVBufferSetAttachment(b, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2, .shouldPropagate)
        // The photo kind gives back linear light when the buffer says Rec.709 (macOS 27.0.1), with sRGB or no mark
        // the numbers stay as they are. The video kind ignores the mark.
        CVBufferSetAttachment(b, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_sRGB, .shouldPropagate)
        return b
    }

    private func wide(_ p: Picture, fresh: Bool) throws -> Picture {
        if config?.frameWidth != p.w || config?.frameHeight != p.h { try start(p.w, p.h) }
        let c = config!, first = fresh || still || last == nil
        let source = try buffer(p.w, p.h, c.sourcePixelBufferAttributes), target = try buffer(p.w * 4, p.h * 4, c.destinationPixelBufferAttributes)
        p.write(to: source)
        let time = CMTime(value: count * 1000, timescale: 30000)
        count += 1
        guard let s = VTFrameProcessorFrame(buffer: source, presentationTimeStamp: time),
              let d = VTFrameProcessorFrame(buffer: target, presentationTimeStamp: time),
              let job = VTSuperResolutionScalerParameters(sourceFrame: s, previousFrame: first ? nil : last!.source,
                                                          previousOutputFrame: first ? nil : last!.result, opticalFlow: nil,
                                                          submissionMode: first ? .random : .sequential, destinationFrame: d)
        else { throw Trouble("Apple nevzal snímek") }
        let done = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var problem: Error?
        let t0 = DispatchTime.now().uptimeNanoseconds
        processor!.process(parameters: job) { _, e in problem = e; done.signal() }
        done.wait()
        modelSeconds += Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e9
        if let problem { throw problem }
        last = (s, d)
        return Picture(target)
    }

    deinit { processor?.endSession() }
}
