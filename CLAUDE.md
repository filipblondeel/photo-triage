# Photo Triage: project context for Claude Code

macOS SwiftUI app to triage a folder of photos before importing them into the
system Photos library (and so iCloud Photos). Decisions persist between
sessions, and the app detects photos that are already in the library.

## Status

- All source was written in a Linux sandbox and **has never been compiled**.
  First job: run `./build.sh`, fix any compiler errors, then launch and test.
- The owner's Mac was building with a broken Command Line Tools install
  (`PackageDescription` link error on the manifest). Fix is to use full Xcode:
  `sudo xcode-select -s /Applications/Xcode.app/Contents/Developer`.

## Build and run

```bash
./build.sh                       # swift build -c release, assembles and ad-hoc signs build/PhotoTriage.app
open build/PhotoTriage.app
```

Always run the `.app` bundle. The bare executable has no `Info.plist`, so macOS
kills it when it requests Photos access (`NSPhotoLibraryUsageDescription`).
Ad-hoc signing means macOS may ask for Photos permission again after a rebuild.

## Constraints

| Constraint | Reason |
|---|---|
| Swift Package, no `.xcodeproj` | Buildable from the command line and JetBrains IDEs |
| macOS 13 minimum | `NavigationSplitView`, `Window` scene |
| No Swift macros (`@Observable`, `#Preview`) | Keep it building without macro plugins; uses `ObservableObject` |
| No `onKeyPress` (macOS 14+) | Shortcuts use `.keyboardShortcut(_, modifiers: [])` on buttons |
| No third-party dependencies | Only SwiftUI, AppKit, Photos, ImageIO, CryptoKit |
| Not sandboxed | Reads arbitrary folders chosen via `NSOpenPanel` |

## Source layout (`Sources/PhotoTriage/`)

| File | Purpose |
|---|---|
| `PhotoTriageApp.swift` | `@main` app, single window, **Triage** menu (reset items) |
| `AppModel.swift` | `@MainActor ObservableObject`: items, selection, status filter, folder scope, library check, import loop, reset |
| `ContentView.swift` | Sidebar (folder picker + thumbnail list), detail preview, toolbar, dialogs |
| `PhotoLibrary.swift` | `LibraryIndex` (duplicate matching) and `PhotoImporter` (PhotoKit import) |
| `ImageTools.swift` | Recursive folder scan, EXIF reading, thumbnail loading/cache, full-res decode (2-item cache), `AsyncThumbnail` view |
| `ZoomableImage.swift` | Detail photo: `NSScrollView` magnification wrapped in `NSViewRepresentable`; fit / 100 % / pinch, drag to pan |
| `TriageStore.swift` | JSON persistence per folder |
| `Models.swift` | `Decision`, `LibraryMatch`, `PhotoItem`, `Filter`, `ResetKind` |

## Key design decisions

- **Item identity:** `PhotoItem.id` is the path relative to the chosen root
  folder. State is keyed by it, so renaming or moving a file resets its decision.
- **State file:** `~/Library/Application Support/PhotoTriage/<first 16 hex of SHA256(root path)>.json`,
  containing `{ folder, records: { relPath: { decision, importedAssetID, importedAt } } }`.
  Only non-default records are stored. Saved on every change.
- **Already-imported detection** (metadata only, so it works when originals are
  in iCloud and not downloaded):
  - `LibraryIndex.build()` enumerates all image `PHAsset`s into buckets keyed by
    (min pixel dimension, max pixel dimension, capture timestamp mod 900 s).
    The mod-900 slot makes EXIF dates without a time zone match across zone
    offsets; `datesAgree` then requires a difference under 14 h that is a
    multiple of 15 min (±1.5 s).
  - Only for bucket candidates is `PHAssetResource.originalFilename` fetched
    (too slow for the whole library).
  - Same name → `.match` ("Already in Photos"). Different name → `.possible`
    ("Possible duplicate", stays in the triage queue).
  - Files without EXIF dates fall back to file creation/modification dates.
- **Import:** `PHAssetCreationRequest` with `shouldMoveFile = false`, one
  `performChanges` per file so failures are isolated; the placeholder's
  `localIdentifier` is stored as `importedAssetID`.
- **Visibility:** `AppModel.isVisible` = folder scope AND status filter.
  `folderScope`: `nil` = everything, `"."` = files directly in the root,
  otherwise a relative folder prefix (includes nested folders). Status tab
  counts follow the scope; `pendingImportCount` and import are global.
- **Order:** `items` (and so the sidebar) is sorted by `PhotoItem.captureDate`
  (EXIF, else file date; same value the detail label shows), oldest first, undated
  last, ties by path. Dates for all files are read in parallel in `open()`
  (`ImageTools.captureDates`), which also fills the per-path date cache.
- **Selection:** after a decision the selection advances to the next visible
  item (`selectNearest`), so triage is keyboard-driven: `K` keep, `X` skip,
  `U` undecided, arrow keys to navigate.
- **Zoom / full screen:** `AppModel.zoom` (`ZoomMode` fit/actual/custom) resets to
  fit on selection change. 100 % = magnification `1 / backingScaleFactor` on a
  document sized to the oriented pixel size; the 2400 px preview shows first,
  then the full decode replaces it. `Space` toggles zoom, `F`/`Esc` toggle window
  full screen; ContentView hides the sidebar on `willEnterFullScreen`.
- **Reset** (Triage menu): `importRecords` clears import IDs only;
  `everything` also clears decisions. Both re-run the library check.

## Known limitations / ideas not built

- Images only; videos are ignored.
- RAW+JPEG pairs and Live Photos are not paired.
- Burst shots can flag each other as "Possible duplicate".
- No "import anyway" override for a photo detected as already in Photos.
- Import is always for the whole collection, not the selected folder scope.
- Imported asset IDs are not verified against the library (a photo deleted in
  Photos still shows as "Imported" until import records are reset).
- No breakpoint-debug setup; README documents JetBrains + LSP4IJ/SourceKit-LSP.

## Conventions

- Keep `README.md` in sync with behaviour changes (it uses tables and checklists).
- Never modify, move or delete the user's photo files.
