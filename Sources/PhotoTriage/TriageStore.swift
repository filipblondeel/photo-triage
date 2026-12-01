import Foundation
import CryptoKit

struct StoredRecord: Codable {
    var decision: Decision
    var importedAssetID: String?
    var importedAt: Date?
}

private struct StoredFile: Codable {
    var folder: String
    var records: [String: StoredRecord]
}

/// Persists triage decisions for one folder as JSON in
/// ~/Library/Application Support/PhotoTriage/, so triage can be resumed later.
final class TriageStore {
    private let fileURL: URL
    private let folderPath: String
    private(set) var records: [String: StoredRecord] = [:]

    init(folder: URL) {
        folderPath = folder.standardizedFileURL.path
        let dir = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PhotoTriage", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let digest = SHA256.hash(data: Data(folderPath.utf8))
        let name = String(digest.map { String(format: "%02x", $0) }.joined().prefix(16))
        fileURL = dir.appendingPathComponent(name + ".json")

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let data = try? Data(contentsOf: fileURL),
           let file = try? decoder.decode(StoredFile.self, from: data) {
            records = file.records
        }
    }

    /// Stores the record, or removes it when `record` is nil.
    func set(_ id: String, _ record: StoredRecord?) {
        records[id] = record
        save()
    }

    /// Forgets all decisions and import records for this folder.
    func removeAll() {
        records = [:]
        save()
    }

    /// Forgets which photos were imported, keeping keep/skip decisions.
    func clearImportRecords() {
        var cleaned: [String: StoredRecord] = [:]
        for (id, record) in records where record.decision != .undecided {
            cleaned[id] = StoredRecord(decision: record.decision, importedAssetID: nil, importedAt: nil)
        }
        records = cleaned
        save()
    }

    private func save() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let file = StoredFile(folder: folderPath, records: records)
        if let data = try? encoder.encode(file) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }
}
