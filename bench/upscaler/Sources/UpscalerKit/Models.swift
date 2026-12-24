import CoreML
import Foundation
import VideoToolbox

/// The compared upscalers, made from the folder with the downloaded models.
public struct Models {
    public let root: URL
    public init(root: URL) { self.root = root }

    public enum Kind: String, CaseIterable {
        case plain, piper, esrgan, apple
        public var title: String {
            switch self {
            case .plain: "Obyčejné zvětšení"
            case .piper: "PiperSR"
            case .esrgan: "Real-ESRGAN"
            case .apple: "Apple"
            }
        }
    }

    public static func units(_ s: String) -> MLComputeUnits {
        switch s {
        case "ane": .cpuAndNeuralEngine
        case "gpu": .cpuAndGPU
        case "cpu": .cpuOnly
        default: .all
        }
    }

    /// `tile`: size of the network's tile, `units`: ane, gpu, cpu or all. Without them the best ones from the measuring.
    public func make(_ k: Kind, still: Bool = false, tile: (Int, Int)? = nil, units: String? = nil) throws -> Upscaler {
        switch k {
        case .plain: return Plain()
        case .apple: return AppleScaler(still: still)
        case .piper:
            let t = tile ?? (1280, 720)
            return try Network(name: k.title, package: root.appendingPathComponent("pipersr-coreml/PiperSR_2x_frame_\(t.0)x\(t.1).mlpackage"), factor: 2,
                               tile: t, border: 14, units: Models.units(units ?? "ane"))
        case .esrgan:
            let t = tile ?? (1280, 720)
            return try Network(name: k.title, package: root.appendingPathComponent("realesrgan-coreml/RealESRGAN_general_x4v3_\(t.0)x\(t.1).mlpackage"), factor: 4,
                               tile: t, border: 34, units: Models.units(units ?? "gpu"))
        }
    }

    /// Asks macOS to download Apple's model (once for the whole Mac).
    public static func downloadApple() throws {
        for kind in [VTSuperResolutionScalerConfiguration.InputType.video, .image] {
            guard let c = VTSuperResolutionScalerConfiguration(frameWidth: 1920, frameHeight: 1080, scaleFactor: 4, inputType: kind, usePrecomputedFlow: false,
                                                               qualityPrioritization: .normal, revision: .revision1) else { throw Trouble("tenhle Mac Super Resolution neumí") }
            if c.configurationModelStatus == .ready { continue }
            let done = DispatchSemaphore(value: 0)
            nonisolated(unsafe) var problem: Error?
            c.downloadConfigurationModel { e in problem = e; done.signal() }
            done.wait()
            if let problem, c.configurationModelStatus != .ready { throw problem }
        }
    }
}
