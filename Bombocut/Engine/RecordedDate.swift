import AVFoundation
import Foundation
import ImageIO

/// When a clip or a picture was shot (iOS 1.5.2, VHS: the tape's date and clock are the footage's own, Krystof
/// 2026-12-22 "datum pořízení"): a video's creation date from its metadata (the iPhone writes it, and Photos'
/// original file keeps it), a photo's EXIF date, else the file's own date. Read once per file and kept, so the
/// preview and the export show the same.
enum RecordedDate {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var cache: [String: Date] = [:]

    /// `file`: a name inside Documents/Media, or a full path. nil: no such file.
    static func of(_ file: String?) -> Date? {
        guard let file, !file.isEmpty else { return nil }
        lock.lock()
        if let hit = cache[file] { lock.unlock(); return hit }
        lock.unlock()
        let url = file.hasPrefix("/") ? URL(fileURLWithPath: file) : Paths.mediaURL(file)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        guard let date = shot(url) ?? fileDate(url) else { return nil }
        lock.lock()
        cache[file] = date
        lock.unlock()
        return date
    }

    /// The date in the footage itself: a photo's EXIF (or TIFF) date, a video's creation date.
    static func shot(_ url: URL) -> Date? { photoDate(url) ?? videoDate(url) }

    /// The same without holding the thread up (for making a movie out of it).
    static func found(in url: URL) async -> Date? {
        if let d = photoDate(url) { return d }
        guard let item = try? await AVURLAsset(url: url).load(.creationDate) else { return nil }
        return try? await item.load(.dateValue)
    }

    private static func photoDate(_ url: URL) -> Date? {
        if let src = CGImageSourceCreateWithURL(url as CFURL, nil), CGImageSourceGetCount(src) > 0,
           let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] {
            let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any]
            let tiff = props[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
            if let text = (exif?[kCGImagePropertyExifDateTimeOriginal] ?? tiff?[kCGImagePropertyTIFFDateTime]) as? String,
               let d = exifDate(text, offset: exif?[kCGImagePropertyExifOffsetTimeOriginal] as? String) {
                return d
            }
        }
        return nil
    }

    /// The date to write in a movie made from other footage (a photo, a frozen frame, a clip played backwards), so it
    /// still says when that was shot.
    static func stamp(_ date: Date) -> AVMetadataItem {
        let item = AVMutableMetadataItem()
        item.identifier = .quickTimeMetadataCreationDate
        item.dataType = kCMMetadataBaseDataType_UTF8 as String
        item.value = ISO8601DateFormatter().string(from: date) as NSString
        return item
    }

    /// "2026:12:22 15:48:47" (+ "+01:00"): without an offset it is the phone's own time zone.
    static func exifDate(_ text: String, offset: String?) -> Date? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        if let offset, !offset.isEmpty {
            f.dateFormat = "yyyy:MM:dd HH:mm:ssxxx"
            if let d = f.date(from: text + offset) { return d }
        }
        f.dateFormat = "yyyy:MM:dd HH:mm:ss"
        return f.date(from: text)
    }

    /// A video's creation date. AVFoundation only reads it asynchronously: waited for here (a moment, once per
    /// file, never on the main thread in practice: the frames are drawn on the compositor's own queue).
    private static func videoDate(_ url: URL) -> Date? {
        final class Box: @unchecked Sendable { var date: Date? }
        let box = Box()
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            let asset = AVURLAsset(url: url)
            if let item = try? await asset.load(.creationDate) {
                box.date = try? await item.load(.dateValue)
            }
            done.signal()
        }
        _ = done.wait(timeout: .now() + 3)
        return box.date
    }

    private static func fileDate(_ url: URL) -> Date? {
        let a = try? FileManager.default.attributesOfItem(atPath: url.path)
        return (a?[.creationDate] as? Date) ?? (a?[.modificationDate] as? Date)
    }
}
