import Foundation

public enum Peek {
    /// Prints every tag of one packet, to look around an unknown file.
    public static func tags(_ url: URL, frame: Int) throws {
        let mp4 = try CameraFile(url: url)
        for t in mp4.tracks { print("track", t.handler, t.format, t.width, t.height, "samples", t.count) }
        print(mp4.cameraXML ?? "no xml")
        guard let track = mp4.tracks.first(where: { $0.format == "rtmd" }) else { print("no rtmd"); return }
        try mp4.each(track, limit: frame + 1) { n, _, bytes in
            guard n == frame, let tags = SonyTags(bytes) else { return }
            for tag in tags.order { print(String(format: "%04x", tag), tags.size(tag), tags.hex(tag)) }
        }
    }
}

extension Peek {
    /// Clocks of the first frames, to see how the camera cuts its readings into packets.
    public static func clocks(_ url: URL, frames: Int) throws {
        let m = try SonyMotion(url: url, accel: true)
        print(m.file, "fps", m.fps, "frames", m.frames.count, "model", m.model ?? "-")
        let total = m.frames.reduce(0) { $0 + $1.gyro.count }
        print("gyro samples", total, "per second", Double(total) / m.duration, "accel", m.frames.reduce(0) { $0 + $1.accel.count })
        for (i, f) in m.frames.enumerated().prefix(frames) {
            let s = f.sensorShift.map { String(format: "%.3f:%.0f/%.0f/%.0f", $0.time * 1000, $0.value.x * 1000, $0.value.y * 1000, $0.value.z * 1000) }.joined(separator: " ")
            let r = f.sensorRoll.map { String(format: "%.3f:%.3f", $0.time * 1000, $0.value.z * 180 / .pi) }.joined(separator: " ")
            print(i, String(format: "t%.3f start %.3f exp %.3f read %.3f off %.3f", f.time * 1000, f.start * 1000, f.exposure * 1000, f.readout * 1000, f.gyroOffset * 1000), "n", f.gyro.count, "f", f.focal ?? 0, "shift", s, "roll", r)
        }
        // sample index times, if the stream has no holes
        var index = 0
        var drift: [Double] = []
        for f in m.frames { drift.append((f.time + f.gyroOffset - Double(index) / f.gyroRate) * 1000); index += f.gyro.count }
        print("clock minus sample count, ms: first", drift.prefix(5), "last", drift.suffix(3), "min", drift.min()!, "max", drift.max()!)
    }
}
