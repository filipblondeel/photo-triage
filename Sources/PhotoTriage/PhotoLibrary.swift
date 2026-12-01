import Foundation
import Photos

/// In-memory index of the Photos library used to answer "is this file already imported?".
///
/// Matching uses metadata only (capture time, pixel size, original file name), so it
/// works even when originals live in iCloud and are not downloaded to this Mac.
final class LibraryIndex: @unchecked Sendable {
    private struct Key: Hashable {
        let minDim: Int
        let maxDim: Int
        let slot: Int
    }

    private struct Entry {
        let localIdentifier: String
        let date: Date
    }

    private var buckets: [Key: [Entry]] = [:]
    private(set) var assetCount = 0

    /// Position of the date within a 15-minute window. Two timestamps that differ only
    /// by a time-zone offset (always a multiple of 15 minutes) share the same slot, which
    /// makes matching robust against EXIF dates that carry no time zone.
    private static func slot(for date: Date) -> Int {
        let seconds = Int(date.timeIntervalSince1970.rounded(.down))
        return ((seconds % 900) + 900) % 900
    }

    private static func datesAgree(_ a: Date, _ b: Date) -> Bool {
        let diff = abs(a.timeIntervalSince(b))
        guard diff < 14 * 3600 + 2 else { return false }
        let remainder = diff.truncatingRemainder(dividingBy: 900)
        return remainder < 1.5 || remainder > 898.5
    }

    static func build() -> LibraryIndex {
        let index = LibraryIndex()
        let options = PHFetchOptions()
        options.includeHiddenAssets = true
        let assets = PHAsset.fetchAssets(with: .image, options: options)
        assets.enumerateObjects { asset, _, _ in
            guard let date = asset.creationDate else { return }
            let key = Key(
                minDim: min(asset.pixelWidth, asset.pixelHeight),
                maxDim: max(asset.pixelWidth, asset.pixelHeight),
                slot: slot(for: date)
            )
            index.buckets[key, default: []].append(
                Entry(localIdentifier: asset.localIdentifier, date: date)
            )
        }
        index.assetCount = assets.count
        return index
    }

    func match(filename: String, meta: ImageMeta) -> LibraryMatch {
        let minDim = min(meta.width, meta.height)
        let maxDim = max(meta.width, meta.height)

        var candidates: Set<String> = []
        for date in meta.dates {
            let base = Self.slot(for: date)
            for delta in -1...1 {
                let key = Key(minDim: minDim, maxDim: maxDim, slot: (base + delta + 900) % 900)
                for entry in buckets[key] ?? [] where Self.datesAgree(entry.date, date) {
                    candidates.insert(entry.localIdentifier)
                }
            }
        }
        guard !candidates.isEmpty else { return .none }

        // Only now look at file names; fetching resources is too slow to do for the whole library.
        let options = PHFetchOptions()
        options.includeHiddenAssets = true
        let assets = PHAsset.fetchAssets(withLocalIdentifiers: Array(candidates), options: options)
        let wanted = filename.lowercased()
        var sameName = false
        assets.enumerateObjects { asset, _, stop in
            for resource in PHAssetResource.assetResources(for: asset)
            where resource.originalFilename.lowercased() == wanted {
                sameName = true
                stop.pointee = true
                break
            }
        }
        return sameName ? .match : .possible
    }
}

enum PhotoImporter {
    private final class Box: @unchecked Sendable {
        var value: String?
    }

    struct ImportFailed: LocalizedError {
        var errorDescription: String? { "Photos did not accept the file." }
    }

    /// Adds the file to the system photo library (and thus iCloud Photos, if enabled).
    /// The original file is copied, not moved. Returns the new asset's local identifier.
    static func importPhoto(at url: URL) async throws -> String {
        let box = Box()
        return try await withCheckedThrowingContinuation { continuation in
            PHPhotoLibrary.shared().performChanges({
                let request = PHAssetCreationRequest.forAsset()
                let options = PHAssetResourceCreationOptions()
                options.originalFilename = url.lastPathComponent
                options.shouldMoveFile = false
                request.addResource(with: .photo, fileURL: url, options: options)
                box.value = request.placeholderForCreatedAsset?.localIdentifier
            }, completionHandler: { success, error in
                if success, let id = box.value {
                    continuation.resume(returning: id)
                } else {
                    continuation.resume(throwing: error ?? ImportFailed())
                }
            })
        }
    }
}
