// Puts a sound under a video (no ffmpeg on the Mac): swift tools/store-art/mux.swift video.mp4 sound.aiff out.mp4
import AVFoundation

let a = CommandLine.arguments
let video = AVURLAsset(url: URL(fileURLWithPath: a[1]))
let sound = AVURLAsset(url: URL(fileURLWithPath: a[2]))
let out = URL(fileURLWithPath: a[3])
try? FileManager.default.removeItem(at: out)
let sem = DispatchSemaphore(value: 0)
Task {
    let comp = AVMutableComposition()
    let vt = try await video.loadTracks(withMediaType: .video)[0]
    let dur = try await video.load(.duration)
    let cv = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)!
    try cv.insertTimeRange(CMTimeRange(start: .zero, duration: dur), of: vt, at: .zero)
    cv.preferredTransform = try await vt.load(.preferredTransform)
    let at = try await sound.loadTracks(withMediaType: .audio)[0]
    let sdur = try await sound.load(.duration)
    let ca = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)!
    try ca.insertTimeRange(CMTimeRange(start: .zero, duration: min(dur, sdur)), of: at, at: .zero)
    let ex = AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetHighestQuality)!
    try await ex.export(to: out, as: .mp4)
    sem.signal()
}
sem.wait()
