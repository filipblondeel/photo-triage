import SwiftUI

// MARK: Status badge

struct Badge {
    let text: String
    let icon: String
    let color: Color
}

extension PhotoItem {
    var badge: Badge {
        if isImported {
            return Badge(text: "Imported", icon: "checkmark.circle.fill", color: .green)
        }
        if libraryMatch == .match {
            return Badge(text: "Already in Photos", icon: "photo.on.rectangle", color: .blue)
        }
        switch decision {
        case .keep:
            return Badge(text: "Keep", icon: "hand.thumbsup.fill", color: .green)
        case .skip:
            return Badge(text: "Skip", icon: "xmark.circle.fill", color: .red)
        case .undecided:
            switch libraryMatch {
            case .possible:
                return Badge(text: "Possible duplicate", icon: "exclamationmark.triangle.fill", color: .orange)
            case .unchecked:
                return Badge(text: "Checking…", icon: "hourglass", color: .gray)
            default:
                return Badge(text: "Undecided", icon: "circle", color: .gray)
            }
        }
    }
}

// MARK: Root

struct ContentView: View {
    @EnvironmentObject var model: AppModel
    @State private var confirmImport = false
    @State private var columnVisibility: NavigationSplitViewVisibility = .all

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 220, ideal: 270, max: 420)
        } detail: {
            DetailView()
                .confirmationDialog(
                    model.pendingReset == .everything
                        ? "Reset all state for this folder?"
                        : "Reset import records for this folder?",
                    isPresented: Binding(
                        get: { model.pendingReset != nil },
                        set: { if !$0 { model.pendingReset = nil } }
                    ),
                    presenting: model.pendingReset
                ) { kind in
                    Button("Reset", role: .destructive) {
                        model.reset(kind)
                    }
                    Button("Cancel", role: .cancel) {}
                } message: { kind in
                    Text(kind == .everything
                         ? "All keep/skip decisions and import records for this folder are forgotten. Your photo files and your Photos library are not changed."
                         : "The app forgets which photos it imported. Keep/skip decisions stay. Your photo files and your Photos library are not changed.")
                }
        }
        .navigationTitle(model.folder?.lastPathComponent ?? "Photo Triage")
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button {
                    model.chooseFolder()
                } label: {
                    Label("Choose Folder", systemImage: "folder")
                }
                .help("Choose the folder to triage")
            }
            ToolbarItem(placement: .principal) {
                Picker("Filter", selection: $model.filter) {
                    ForEach(Filter.allCases) { filter in
                        Text("\(filter.rawValue) (\(model.counts[filter] ?? 0))").tag(filter)
                    }
                }
                .pickerStyle(.segmented)
            }
            ToolbarItem(placement: .primaryAction) {
                Button {
                    model.rescan()
                } label: {
                    Label("Rescan", systemImage: "arrow.clockwise")
                }
                .help("Rescan the folder and the Photos library")
                .disabled(model.folder == nil || model.isImporting)
            }
            ToolbarItem(placement: .primaryAction) {
                Button {
                    confirmImport = true
                } label: {
                    Label("Import \(model.pendingImportCount) kept", systemImage: "square.and.arrow.down")
                        .labelStyle(.titleAndIcon)
                }
                .help("Import all photos marked Keep into Photos")
                .disabled(model.pendingImportCount == 0 || model.isImporting || model.photosAccess != true)
            }
        }
        .confirmationDialog(
            "Import \(model.pendingImportCount) photo(s) into Photos?",
            isPresented: $confirmImport
        ) {
            Button("Import") {
                Task { await model.importKept() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The files are copied into your photo library. The originals stay in the folder.")
        }
        .task {
            await model.start()
        }
        // Full screen is a photo-only view; the sidebar comes back on exit.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willEnterFullScreenNotification)) { _ in
            model.isFullScreen = true
            columnVisibility = .detailOnly
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willExitFullScreenNotification)) { _ in
            model.isFullScreen = false
            columnVisibility = .all
        }
    }
}

// MARK: Sidebar

struct SidebarView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            if !model.subfolders.isEmpty {
                FolderPicker()
                    .padding(8)
                Divider()
            }
            photoList
        }
    }

    private var photoList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(model.visibleItems) { item in
                        SidebarRow(item: item, isSelected: item.id == model.selection)
                            .id(item.id)
                            .onTapGesture {
                                model.selection = item.id
                            }
                    }
                }
                .padding(6)
            }
            .onChange(of: model.selection) { newValue in
                if let newValue {
                    proxy.scrollTo(newValue)
                }
            }
        }
    }
}

/// Limits the list to one subfolder; each entry shows how many photos are left to triage.
struct FolderPicker: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        let remaining = model.triageCountByFolder
        Picker("Folder", selection: $model.folderScope) {
            Text("All folders").tag(String?.none)
            Divider()
            ForEach(model.subfolders, id: \.self) { path in
                Text("\(path == "." ? "Top level only" : path) (\(remaining[path] ?? 0))")
                    .tag(String?.some(path))
            }
        }
        .labelsHidden()
        .help("Show only photos in this folder and its subfolders. The number is how many are left to triage.")
    }
}

struct SidebarRow: View {
    let item: PhotoItem
    let isSelected: Bool

    var body: some View {
        let badge = item.badge
        HStack(spacing: 10) {
            AsyncThumbnail(url: item.url, maxPixel: 160)
                .frame(width: 56, height: 56)
                .clipShape(RoundedRectangle(cornerRadius: 4))
            VStack(alignment: .leading, spacing: 3) {
                Text(item.url.lastPathComponent)
                    .lineLimit(1)
                    .truncationMode(.middle)
                CaptureDateLabel(url: item.url, style: .short)
                    .font(.caption)
                    .lineLimit(1)
                Label(badge.text, systemImage: badge.icon)
                    .font(.caption)
                    .foregroundColor(badge.color)
            }
            Spacer(minLength: 0)
        }
        .padding(6)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(isSelected ? Color.accentColor.opacity(0.25) : Color.clear)
        )
        .contentShape(Rectangle())
    }
}

// MARK: Capture date

/// Capture time from EXIF; when the file has none, its earliest file date, marked as such.
struct CaptureDateLabel: View {
    enum Style { case short, long }

    let url: URL
    let style: Style
    @State private var value: CaptureDate?
    @State private var loadedURL: URL?

    private static let shortFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .short
        formatter.timeStyle = .medium
        return formatter
    }()

    private static let longFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .full
        formatter.timeStyle = .medium
        return formatter
    }()

    private var text: String? {
        guard loadedURL == url, let value, let date = value.date else { return nil }
        let formatter = style == .short ? Self.shortFormatter : Self.longFormatter
        let formatted = formatter.string(from: date)
        guard value.fromFile else { return formatted }
        return style == .short
            ? "\(formatted) (file date)"
            : "\(formatted) (file date, no EXIF capture time)"
    }

    var body: some View {
        Group {
            if style == .long {
                Label(text ?? "No date", systemImage: "calendar")
            } else {
                Text(text ?? "No date")
            }
        }
        .monospacedDigit()
        .foregroundColor(text == nil || style == .short || value?.fromFile == true ? .secondary : .primary)
        .opacity(loadedURL == url ? 1 : 0)
        .help(value?.fromFile == true
              ? "No capture time in the file's EXIF data; this is the file's creation or modification date."
              : "Capture time from EXIF, as recorded by the camera")
        .task(id: url) {
            value = await ImageTools.captureDate(for: url)
            loadedURL = url
        }
    }
}

// MARK: Detail

struct DetailView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            if model.photosAccess == false {
                Text("No access to Photos. Allow it in System Settings › Privacy & Security › Photos, then relaunch.")
                    .font(.callout)
                    .padding(8)
                    .frame(maxWidth: .infinity)
                    .background(Color.orange.opacity(0.25))
            }
            Group {
                if model.folder == nil {
                    VStack(spacing: 12) {
                        Text("Choose a folder with photos to start triaging.")
                            .foregroundColor(.secondary)
                        Button("Choose Folder…") {
                            model.chooseFolder()
                        }
                    }
                } else if let item = model.selectedItem {
                    PhotoDetail(item: item)
                } else {
                    Text(model.items.isEmpty
                         ? "No images found in this folder."
                         : "Nothing in “\(model.filter.rawValue)”.")
                        .foregroundColor(.secondary)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            HStack {
                Text(model.status)
                Spacer()
                Text("\(model.items.count) photos in folder")
            }
            .font(.callout)
            .foregroundColor(.secondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
        }
    }
}

struct PhotoDetail: View {
    @EnvironmentObject var model: AppModel
    let item: PhotoItem
    var body: some View {
        let badge = item.badge
        VStack(spacing: 10) {
            ZoomableImage(url: item.url, zoom: $model.zoom)
                .padding(model.isFullScreen ? 0 : 16)
                .help("Double-click or press Space to switch between fit and 100 %. Drag or scroll to pan, pinch to zoom.")

            CaptureDateLabel(url: item.url, style: .long)
                .font(.title3)

            HStack(spacing: 12) {
                Label(badge.text, systemImage: badge.icon)
                    .foregroundColor(badge.color)
                Text(item.id)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundColor(.secondary)
            }

            if item.libraryMatch == .possible && !item.isImported {
                Text("A photo with the same capture time and size, but a different file name, is already in Photos.")
                    .font(.callout)
                    .foregroundColor(.orange)
            }
            if let error = item.importError {
                Text("Import failed: \(error)")
                    .font(.callout)
                    .foregroundColor(.red)
            }

            HStack(spacing: 12) {
                Button {
                    model.move(by: -1)
                } label: {
                    Label("Previous", systemImage: "chevron.left")
                }
                .keyboardShortcut(.leftArrow, modifiers: [])

                Button {
                    model.decide(.skip)
                } label: {
                    Label("Skip (X)", systemImage: "xmark")
                }
                .keyboardShortcut("x", modifiers: [])
                .disabled(item.isInLibrary)

                Button {
                    model.decide(.keep)
                } label: {
                    Label("Keep (K)", systemImage: "checkmark")
                }
                .keyboardShortcut("k", modifiers: [])
                .buttonStyle(.borderedProminent)
                .disabled(item.isInLibrary)

                Button {
                    model.decide(.undecided)
                } label: {
                    Label("Undecided (U)", systemImage: "arrow.uturn.backward")
                }
                .keyboardShortcut("u", modifiers: [])
                .disabled(item.isInLibrary)

                Button {
                    model.move(by: 1)
                } label: {
                    Label("Next", systemImage: "chevron.right")
                }
                .keyboardShortcut(.rightArrow, modifiers: [])

                Divider()
                    .frame(height: 20)

                Button {
                    model.toggleZoom()
                } label: {
                    if model.zoom == .fit {
                        Label("100% (Space)", systemImage: "plus.magnifyingglass")
                    } else {
                        Label("Fit (Space)", systemImage: "arrow.down.right.and.arrow.up.left")
                    }
                }
                .keyboardShortcut(.space, modifiers: [])
                .help("Show the photo at actual pixels to check focus")

                Button {
                    model.toggleFullScreen()
                } label: {
                    if model.isFullScreen {
                        Label("Exit (F)", systemImage: "arrow.down.right.and.arrow.up.left.rectangle")
                    } else {
                        Label("Full Screen (F)", systemImage: "arrow.up.left.and.arrow.down.right.rectangle")
                    }
                }
                .keyboardShortcut("f", modifiers: [])

                // Esc also leaves full screen; invisible because F is the visible control.
                Button("Exit Full Screen") {
                    model.toggleFullScreen()
                }
                .keyboardShortcut(.escape, modifiers: [])
                .disabled(!model.isFullScreen)
                .opacity(0)
                .frame(width: 0, height: 0)
                .accessibilityHidden(true)
            }
            .controlSize(.large)
            .padding(.bottom, 14)
        }
    }
}
