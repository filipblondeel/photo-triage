import Foundation
import ImageIO
import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ImageMeta {
    var width: Int
    var height: Int
    /// Candidate capture dates: the EXIF date if present, otherwise file dates.
    var dates: [Date]
    /// True when no EXIF/TIFF date exists and `dates` are the file's creation/modification dates.
    var datesFromFile = false
}

/// Capture date for display; `fromFile` means there was no EXIF/TIFF date.
final class CaptureDate: @unchecked Sendable {
    let date: Date?
    let fromFile: Bool

    init(date: Date?, fromFile: Bool) {
        self.date = date
        self.fromFile = fromFile
    }
}

enum ImageTools {
    private static let dateCache: NSCache<NSString, CaptureDate> = {
        let cache = NSCache<NSString, CaptureDate>()
        cache.countLimit = 20_000
        return cache
    }()

    /// Reads capture dates for many files in parallel (header only) and fills the cache.
    /// Call from a background task; results are in the same order as `urls`.
    static func captureDates(for urls: [URL]) -> [CaptureDate] {
        var results = [CaptureDate?](repeating: nil, count: urls.count)
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: urls.count) { i in
            let url = urls[i]
            let meta = metadata(for: url)
            let value = CaptureDate(date: meta?.dates.min(), fromFile: meta?.datesFromFile ?? true)
            dateCache.setObject(value, forKey: url.path as NSString)
            lock.lock()
            results[i] = value
            lock.unlock()
        }
        return results.map { $0 ?? CaptureDate(date: nil, fromFile: true) }
    }

    /// Reads the capture date from the file header off the main thread; cached per path.
    static func captureDate(for url: URL) async -> CaptureDate {
        let key = url.path as NSString
        if let cached = dateCache.object(forKey: key) { return cached }
        return await Task.detached(priority: .utility) {
            let meta = metadata(for: url)
            let value = CaptureDate(date: meta?.dates.min(), fromFile: meta?.datesFromFile ?? true)
            dateCache.setObject(value, forKey: key)
            return value
        }.value
    }

    private static let cache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 600
        return cache
    }()

    private static let exifFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone.current
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        return formatter
    }()

    /// Reads pixel size and capture date from the file header (no full decode).
    static func metadata(for url: URL) -> ImageMeta? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        else { return nil }

        let width = (props[kCGImagePropertyPixelWidth] as? Int) ?? 0
        let height = (props[kCGImagePropertyPixelHeight] as? Int) ?? 0

        var dates: [Date] = []
        if let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any],
           let text = exif[kCGImagePropertyExifDateTimeOriginal] as? String,
           let date = exifFormatter.date(from: text) {
            dates.append(date)
        } else if let tiff = props[kCGImagePropertyTIFFDictionary] as? [CFString: Any],
                  let text = tiff[kCGImagePropertyTIFFDateTime] as? String,
                  let date = exifFormatter.date(from: text) {
            dates.append(date)
        }
        let datesFromFile = dates.isEmpty
        if datesFromFile,
           let values = try? url.resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey]) {
            if let created = values.creationDate { dates.append(created) }
            if let modified = values.contentModificationDate { dates.append(modified) }
        }
        return ImageMeta(width: width, height: height, dates: dates, datesFromFile: datesFromFile)
    }

    private static func makeThumbnail(for url: URL, maxPixel: Int) -> NSImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else { return nil }
        return NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
    }

    /// Pixel size as displayed, i.e. with width and height swapped for rotated EXIF orientations.
    static func orientedPixelSize(of url: URL) -> CGSize? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = props[kCGImagePropertyPixelWidth] as? Int,
              let height = props[kCGImagePropertyPixelHeight] as? Int
        else { return nil }
        let orientation = (props[kCGImagePropertyOrientation] as? Int) ?? 1
        return orientation >= 5
            ? CGSize(width: height, height: width)
            : CGSize(width: width, height: height)
    }

    /// Full-resolution images are large, so only the last couple are kept.
    private static let fullCache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 2
        return cache
    }()

    /// Decodes the whole image at its original resolution (for checking focus).
    static func loadFull(_ url: URL, longestSide: Int) async -> NSImage? {
        let key = url.path as NSString
        if let cached = fullCache.object(forKey: key) { return cached }
        return await Task.detached(priority: .userInitiated) {
            let image = makeThumbnail(for: url, maxPixel: longestSide)
            if let image { fullCache.setObject(image, forKey: key) }
            return ImageBox(image: image)
        }.value.image
    }

    static func load(_ url: URL, maxPixel: Int) async -> NSImage? {
        let key = "\(maxPixel)|\(url.path)" as NSString
        if let cached = cache.object(forKey: key) { return cached }
        return await Task.detached(priority: .userInitiated) {
            let image = makeThumbnail(for: url, maxPixel: maxPixel)
            if let image { cache.setObject(image, forKey: key) }
            return ImageBox(image: image)
        }.value.image
    }
}

/// Carries a freshly decoded, never-mutated `NSImage` out of a detached task.
/// `NSImage` is only `Sendable` from macOS 14; the deployment target is 13.
private struct ImageBox: @unchecked Sendable {
    let image: NSImage?
}

enum FolderScanner {
    /// Recursively finds image files; returns (relative path, URL), sorted by path.
    static func scan(_ root: URL) -> [(String, URL)] {
        let keys: [URLResourceKey] = [.isRegularFileKey, .contentTypeKey]
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else { return [] }

        let rootPath = root.standardizedFileURL.path
        var found: [(String, URL)] = []
        for case let url as URL in enumerator {
            guard let values = try? url.resourceValues(forKeys: Set(keys)),
                  values.isRegularFile == true,
                  let type = values.contentType,
                  type.conforms(to: .image)
            else { continue }
            let path = url.standardizedFileURL.path
            let relative = path.hasPrefix(rootPath + "/")
                ? String(path.dropFirst(rootPath.count + 1))
                : url.lastPathComponent
            found.append((relative, url))
        }
        return found.sorted { $0.0.localizedStandardCompare($1.0) == .orderedAscending }
    }
}

/// Image view that decodes a downsized version of the file off the main thread.
struct AsyncThumbnail: View {
    let url: URL
    let maxPixel: Int
    @State private var image: NSImage?

    var body: some View {
        ZStack {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
            } else {
                Rectangle().fill(Color.gray.opacity(0.15))
            }
        }
        .task(id: url) {
            image = await ImageTools.load(url, maxPixel: maxPixel)
        }
    }
}
