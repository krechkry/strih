import AVFoundation
import CoreMedia

/// What a camera's video track is made of, read from its codec settings: Sony's H.264 4:2:2 10-bit (XAVC S) carries
/// neither a bit depth nor color tags in the places iPhone video has them.
struct CameraVideo: Equatable {
    /// "H.264", "HEVC" (nil: another codec, ProRes for one).
    var codec: String?
    var bits = 8
    /// 1 = 4:2:0 (what phones shoot), 2 = 4:2:2, 3 = 4:4:4.
    var chroma = 1
    /// No color tags, or plain Rec.709: nothing converts the picture on the way in.
    var plainColor = true
    /// Tagged Apple Log (HEVC or ProRes from an iPhone, always 10-bit): its numbers come in as they were recorded too.
    var appleLog = false

    init(codec: String? = nil, bits: Int = 8, chroma: Int = 1, plainColor: Bool = true, appleLog: Bool = false) {
        self.codec = codec
        self.bits = bits
        self.chroma = chroma
        self.plainColor = plainColor
        self.appleLog = appleLog
    }

    init(_ f: CMFormatDescription) {
        func ext(_ k: CFString) -> Any? { CMFormatDescriptionGetExtension(f, extensionKey: k) }
        bits = (ext(kCMFormatDescriptionExtension_BitsPerComponent) as? NSNumber)?.intValue ?? 8
        let atoms = ext(kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms) as? [String: Any]
        if let d = atoms?["avcC"] as? Data { readAVC([UInt8](d)) }
        if let d = atoms?["hvcC"] as? Data { readHEVC([UInt8](d)) }
        let primaries = ext(kCMFormatDescriptionExtension_ColorPrimaries) as? String
        let transfer = ext(kCMFormatDescriptionExtension_TransferFunction) as? String
        plainColor = (primaries == nil || primaries == kCMFormatDescriptionColorPrimaries_ITU_R_709_2 as String)
            && (transfer == nil || transfer == kCMFormatDescriptionTransferFunction_ITU_R_709_2 as String)
            && ext(kCMFormatDescriptionExtension_LogTransferFunction) == nil
        appleLog = (ext(kCMFormatDescriptionExtension_LogTransferFunction) as? String)
            == kCMFormatDescriptionLogTransferFunction_AppleLog as String
    }

    /// The H.264 settings (avcC): the profile, and for the High ones the chroma and bit depth after the
    /// parameter sets.
    mutating func readAVC(_ b: [UInt8]) {
        codec = "H.264"
        guard b.count > 6 else { return }
        switch b[1] {
        case 110: bits = max(bits, 10)
        case 122, 244: bits = max(bits, 10); chroma = b[1] == 122 ? 2 : 3
        default: break
        }
        guard [100, 110, 122, 244].contains(b[1]) else { return }
        var at = 5
        for mask: UInt8 in [0x1F, 0xFF] {
            guard at < b.count else { return }
            let count = Int(b[at] & mask)
            at += 1
            for _ in 0..<count {
                guard at + 2 <= b.count else { return }
                at += 2 + Int(b[at]) << 8 + Int(b[at + 1])
            }
        }
        guard at + 1 < b.count else { return }
        chroma = Int(b[at] & 3)
        bits = Int(b[at + 1] & 7) + 8
    }

    /// The HEVC settings (hvcC): chroma and bit depth sit at fixed places.
    mutating func readHEVC(_ b: [UInt8]) {
        codec = "HEVC"
        guard b.count > 17 else { return }
        chroma = Int(b[16] & 3)
        bits = Int(b[17] & 7) + 8
    }

    /// More than 8 bits in plain colors (Sony S-Log3 and the like) or in Apple Log: worth reading in full precision, as
    /// a conversion from log stretches the picture so far that 8 bits show steps in skies and skin. iPhone HDR keeps its
    /// own way in. ProRes doesn't always say its depth (`codec` nil), it has 10 bits at least.
    var deep: Bool { appleLog ? bits > 8 || codec == nil : bits > 8 && plainColor }

    /// The kind of video some iPhones have no decoder for.
    var unusual: Bool { chroma > 1 || (codec == "H.264" && bits > 8) }

    /// "H.264 4:2:2 10-bit"
    var title: String {
        [codec ?? "Video", chroma == 3 ? "4:4:4" : chroma == 2 ? "4:2:2" : "4:2:0", "\(bits)-bit"].joined(separator: " ")
    }

    /// Why this iPhone can't show the video at all (nil: it can). Only the unusual kinds are tried out, by decoding
    /// their first picture for real: Apple doesn't publish which iPhone decodes H.264 4:2:2 10-bit, and a clip that
    /// can't be decoded would sit on the timeline black.
    static func problem(_ url: URL) async -> String? {
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .video).first,
              let (formats, decodable) = try? await track.load(.formatDescriptions, .isDecodable),
              let kind = formats.map(CameraVideo.init).first(where: \.unusual) else { return nil }
        if decodable, firstPicture(asset, track) { return nil }
        return String(format: loc("This iPhone can't play %@ video. In the camera choose HEVC 4:2:0 10-bit (XAVC HS on Sony), it records S-Log3 too, or convert the file on a computer."), kind.title)
    }

    private static func firstPicture(_ asset: AVAsset, _ track: AVAssetTrack) -> Bool {
        guard let reader = try? AVAssetReader(asset: asset) else { return false }
        let out = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        ])
        out.alwaysCopiesSampleData = false
        guard reader.canAdd(out) else { return false }
        reader.add(out)
        defer { reader.cancelReading() }
        guard reader.startReading() else { return false }
        while let s = out.copyNextSampleBuffer() {
            if CMSampleBufferGetImageBuffer(s) != nil { return true }
        }
        return false
    }
}
