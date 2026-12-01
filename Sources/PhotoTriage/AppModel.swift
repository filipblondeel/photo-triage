import SwiftUI
import AppKit
import Photos

@MainActor
final class AppModel: ObservableObject {
    @Published var folder: URL?
    @Published var items: [PhotoItem] = []
    @Published var selection: String? {
        didSet { if selection != oldValue { zoom = .fit } }
    }
    /// Zoom of the detail photo; every newly selected photo starts fitted.
    @Published var zoom: ZoomMode = .fit
    /// Mirrors the window's full-screen state (ContentView keeps it in sync).
    @Published var isFullScreen = false
    @Published var filter: Filter = .triage {
        didSet { fixSelection() }
    }
    /// Subfolder to limit the list to: nil = whole collection, "." = files directly in
    /// the chosen folder, otherwise a relative folder path (includes its subfolders).
    @Published var folderScope: String? {
        didSet {
            UserDefaults.standard.set(folderScope, forKey: Self.lastScopeKey)
            fixSelection()
        }
    }
    /// All subfolders (relative paths) that contain images, directly or nested.
    @Published private(set) var subfolders: [String] = []
    @Published var status: String = ""
    /// Set by the Triage menu; ContentView shows a confirmation before resetting.
    @Published var pendingReset: ResetKind?
    @Published var isImporting = false
    /// nil until the user has answered the Photos permission prompt.
    @Published var photosAccess: Bool?

    private var indexByID: [String: Int] = [:]
    private var store: TriageStore?
    private var checkTask: Task<Void, Never>?
    private var started = false

    private static let lastFolderKey = "lastFolder"
    private static let lastScopeKey = "lastScope"

    // MARK: Viewing

    /// Space: switch between the whole photo and 100 % (actual pixels).
    func toggleZoom() {
        zoom = zoom == .fit ? .actual : .fit
    }

    /// F / Esc: full screen shows only the photo (ContentView hides the sidebar).
    func toggleFullScreen() {
        guard let window = NSApp.keyWindow ?? NSApp.mainWindow else { return }
        window.collectionBehavior.insert(.fullScreenPrimary)
        window.toggleFullScreen(nil)
    }

    // MARK: Derived state

    private func inScope(_ item: PhotoItem) -> Bool {
        guard let scope = folderScope else { return true }
        if scope == "." { return !item.id.contains("/") }
        return item.id.hasPrefix(scope + "/")
    }

    /// True when the item passes both the folder scope and the status filter.
    func isVisible(_ item: PhotoItem) -> Bool {
        inScope(item) && filter.includes(item)
    }

    var visibleItems: [PhotoItem] { items.filter { isVisible($0) } }

    /// Number of photos still to triage per subfolder (nested photos count for every ancestor).
    var triageCountByFolder: [String: Int] {
        var result: [String: Int] = [:]
        for item in items where Filter.triage.includes(item) {
            let parts = item.id.split(separator: "/").dropLast()
            if parts.isEmpty {
                result[".", default: 0] += 1
                continue
            }
            var path = ""
            for part in parts {
                path = path.isEmpty ? String(part) : path + "/" + String(part)
                result[path, default: 0] += 1
            }
        }
        return result
    }

    var selectedItem: PhotoItem? {
        guard let selection, let index = indexByID[selection] else { return nil }
        return items[index]
    }

    var counts: [Filter: Int] {
        var result: [Filter: Int] = [:]
        for item in items where inScope(item) {
            for filter in Filter.allCases where filter.includes(item) {
                result[filter, default: 0] += 1
            }
        }
        return result
    }

    /// Kept photos waiting for import, across the whole collection (ignores the folder scope).
    var pendingImportCount: Int {
        items.reduce(0) { $0 + (Filter.keep.includes($1) ? 1 : 0) }
    }

    // MARK: Startup and folder handling

    func start() async {
        guard !started else { return }
        started = true
        let authorization = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        photosAccess = (authorization == .authorized || authorization == .limited)
        if let path = UserDefaults.standard.string(forKey: Self.lastFolderKey),
           FileManager.default.fileExists(atPath: path) {
            await open(URL(fileURLWithPath: path, isDirectory: true))
        }
    }

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        panel.message = "Choose the folder with photos to triage"
        if panel.runModal() == .OK, let url = panel.url {
            Task { await open(url) }
        }
    }

    func open(_ url: URL) async {
        checkTask?.cancel()
        folder = url
        UserDefaults.standard.set(url.path, forKey: Self.lastFolderKey)
        status = "Scanning folder…"

        let scanned = await Task.detached { FolderScanner.scan(url) }.value
        status = "Reading capture dates of \(scanned.count) photos…"
        let found = await Task.detached { Self.sortedByCaptureDate(scanned) }.value
        let store = TriageStore(folder: url)
        self.store = store

        var newItems: [PhotoItem] = []
        var map: [String: Int] = [:]
        newItems.reserveCapacity(found.count)
        for (relativePath, fileURL, captureDate) in found {
            var item = PhotoItem(id: relativePath, url: fileURL, captureDate: captureDate)
            if let record = store.records[relativePath] {
                item.decision = record.decision
                item.importedAssetID = record.importedAssetID
            }
            map[relativePath] = newItems.count
            newItems.append(item)
        }
        var folderSet = Set<String>()
        var hasTopLevelFiles = false
        for item in newItems {
            let parts = item.id.split(separator: "/").dropLast()
            if parts.isEmpty { hasTopLevelFiles = true }
            var path = ""
            for part in parts {
                path = path.isEmpty ? String(part) : path + "/" + String(part)
                folderSet.insert(path)
            }
        }
        var folderList = folderSet.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        if hasTopLevelFiles && !folderList.isEmpty { folderList.insert(".", at: 0) }
        let savedScope = UserDefaults.standard.string(forKey: Self.lastScopeKey)

        items = newItems
        indexByID = map
        subfolders = folderList
        folderScope = savedScope.flatMap { folderList.contains($0) ? $0 : nil }
        selection = nil
        fixSelection()
        status = ""
        checkLibrary()
    }

    /// Oldest first; photos without any date go last; ties keep path order.
    nonisolated private static func sortedByCaptureDate(_ files: [(String, URL)]) -> [(String, URL, Date?)] {
        let dates = ImageTools.captureDates(for: files.map { $0.1 })
        let combined = zip(files, dates).map { ($0.0, $0.1, $1.date) }
        return combined.enumerated().sorted { a, b in
            switch (a.element.2, b.element.2) {
            case let (x?, y?) where x != y: return x < y
            case (_?, nil): return true
            case (nil, _?): return false
            default: return a.offset < b.offset
            }
        }.map { $0.element }
    }

    func rescan() {
        guard let folder else { return }
        Task { await open(folder) }
    }

    // MARK: Library check

    /// Compares every not-yet-imported file against the Photos library, in the background.
    func checkLibrary() {
        checkTask?.cancel()
        guard photosAccess == true, !items.isEmpty else { return }

        var reset = items
        for i in reset.indices where !reset[i].isImported {
            reset[i].libraryMatch = .unchecked
        }
        items = reset

        checkTask = Task { [weak self] in
            guard let self else { return }
            self.status = "Reading Photos library…"
            let index = await Task.detached { LibraryIndex.build() }.value
            if Task.isCancelled { return }

            let pending = self.items.filter { !$0.isImported }.map { ($0.id, $0.url) }
            let chunkSize = 100
            var done = 0
            while done < pending.count {
                let slice = Array(pending[done..<min(done + chunkSize, pending.count)])
                let results = await Task.detached { () -> [(String, LibraryMatch)] in
                    slice.map { entry in
                        let (id, url) = entry
                        guard let meta = ImageTools.metadata(for: url) else {
                            return (id, LibraryMatch.none)
                        }
                        return (id, index.match(filename: url.lastPathComponent, meta: meta))
                    }
                }.value
                if Task.isCancelled { return }

                var updated = self.items
                for (id, match) in results {
                    if let i = self.indexByID[id] { updated[i].libraryMatch = match }
                }
                self.items = updated
                done += slice.count
                self.status = "Checking against Photos library… \(done)/\(pending.count)"
                self.fixSelection()
            }
            self.status = ""
        }
    }

    // MARK: Triage

    func decide(_ decision: Decision) {
        guard let selection, let i = indexByID[selection], !items[i].isInLibrary else { return }
        items[i].decision = decision
        persist(i)
        if isVisible(items[i]) {
            move(by: 1)
        } else {
            selectNearest(from: i)
        }
    }

    func move(by delta: Int) {
        let visible = visibleItems
        guard !visible.isEmpty else {
            selection = nil
            return
        }
        guard let selection, let position = visible.firstIndex(where: { $0.id == selection }) else {
            self.selection = visible.first?.id
            return
        }
        let target = min(max(position + delta, 0), visible.count - 1)
        self.selection = visible[target].id
    }

    /// Keeps the selection valid for the current filter.
    func fixSelection() {
        if let selection, let i = indexByID[selection] {
            if !isVisible(items[i]) { selectNearest(from: i) }
        } else {
            selection = items.first(where: { isVisible($0) })?.id
        }
    }

    private func selectNearest(from index: Int) {
        if let next = items[index...].first(where: { isVisible($0) }) {
            selection = next.id
        } else if let previous = items[..<index].last(where: { isVisible($0) }) {
            selection = previous.id
        } else {
            selection = nil
        }
    }

    private func persist(_ i: Int) {
        let item = items[i]
        if item.decision == .undecided && item.importedAssetID == nil {
            store?.set(item.id, nil)
        } else {
            let previous = store?.records[item.id]
            let importedAt = item.importedAssetID == nil ? nil : (previous?.importedAt ?? Date())
            store?.set(item.id, StoredRecord(
                decision: item.decision,
                importedAssetID: item.importedAssetID,
                importedAt: importedAt
            ))
        }
    }

    // MARK: Reset

    /// Clears saved state for the current folder. Photos and the Photos library are not touched.
    func reset(_ kind: ResetKind) {
        guard folder != nil, !isImporting else { return }
        checkTask?.cancel()
        switch kind {
        case .importRecords: store?.clearImportRecords()
        case .everything: store?.removeAll()
        }

        var updated = items
        for i in updated.indices {
            updated[i].importedAssetID = nil
            updated[i].importError = nil
            if kind == .everything { updated[i].decision = .undecided }
        }
        items = updated
        fixSelection()
        status = ""
        // Re-check so photos imported earlier show up as "Already in Photos" again.
        checkLibrary()
    }

    // MARK: Import

    func importKept() async {
        guard !isImporting, photosAccess == true else { return }
        let targets = items.filter { $0.decision == .keep && !$0.isInLibrary }
        guard !targets.isEmpty else { return }

        isImporting = true
        var failures = 0
        for (n, target) in targets.enumerated() {
            status = "Importing \(n + 1)/\(targets.count)…"
            do {
                let assetID = try await PhotoImporter.importPhoto(at: target.url)
                if let i = indexByID[target.id] {
                    items[i].importedAssetID = assetID
                    items[i].importError = nil
                    persist(i)
                }
            } catch {
                failures += 1
                if let i = indexByID[target.id] {
                    items[i].importError = error.localizedDescription
                }
            }
        }
        isImporting = false
        let imported = targets.count - failures
        status = failures == 0
            ? "Imported \(imported) photo(s)."
            : "Imported \(imported) photo(s), \(failures) failed (still listed under Keep)."
        fixSelection()
    }
}
