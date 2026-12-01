import Foundation

/// The user's triage decision for one file.
enum Decision: String, Codable {
    case undecided, keep, skip
}

/// Result of comparing a file against the Photos library.
enum LibraryMatch: Equatable {
    case unchecked   // not compared yet
    case none        // nothing similar in the library
    case possible    // same capture time + pixel size, different file name
    case match       // same capture time + pixel size + file name
}

struct PhotoItem: Identifiable, Equatable {
    /// Path relative to the chosen folder; also the key in the saved state.
    let id: String
    let url: URL
    /// EXIF capture time (file date as fallback); the list is sorted by it.
    var captureDate: Date?
    var decision: Decision = .undecided
    /// Photos local identifier, set once this app has imported the file.
    var importedAssetID: String?
    var libraryMatch: LibraryMatch = .unchecked
    var importError: String?

    var isImported: Bool { importedAssetID != nil }
    var isInLibrary: Bool { isImported || libraryMatch == .match }
}

/// What the "Reset" menu items clear for the current folder.
enum ResetKind: String, Identifiable {
    /// Forget which photos this app imported; keep/skip decisions stay.
    case importRecords
    /// Forget import records and all keep/skip decisions.
    case everything

    var id: String { rawValue }
}

enum Filter: String, CaseIterable, Identifiable {
    case triage = "To triage"
    case keep = "Keep"
    case skipped = "Skipped"
    case inLibrary = "In library"
    case all = "All"

    var id: String { rawValue }

    func includes(_ item: PhotoItem) -> Bool {
        switch self {
        case .triage: return !item.isInLibrary && item.decision == .undecided
        case .keep: return !item.isInLibrary && item.decision == .keep
        case .skipped: return !item.isInLibrary && item.decision == .skip
        case .inLibrary: return item.isInLibrary
        case .all: return true
        }
    }
}
