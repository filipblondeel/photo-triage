# Photo Triage

A small macOS app to triage a folder of photos before importing them into your
Photos library (and so into iCloud Photos, if that is enabled on the Mac).

## Build and run

Requirements: macOS 13 or later, Xcode 15 or later installed.

```bash
cd PhotoTriage
./build.sh
open build/PhotoTriage.app
```

On first launch macOS asks for access to Photos: choose **Allow Full Access**
(needed to check what is already in the library).

> Run the built `.app`, not the package from inside Xcode: the Photos permission
> text lives in the app bundle's `Info.plist`, and without it macOS kills the app.

## Opening the project in a JetBrains IDE

JetBrains no longer ships its own Swift support (AppCode and the CLion Swift
plugin are discontinued), so Swift code intelligence comes from Apple's
SourceKit-LSP language server, which is installed with Xcode. This works in any
JetBrains IDE (IntelliJ IDEA, CLion, WebStorm, …). Xcode must still be
installed, because it provides the compiler and the macOS SDK.

### 1. Open the folder

- [ ] **File › Open…** and select the `PhotoTriage` folder (the one containing `Package.swift`).
- [ ] Run `./build.sh` once in the IDE's **Terminal** tool window. SourceKit-LSP needs a first build to resolve symbols.

### 2. Add Swift code intelligence (LSP4IJ + SourceKit-LSP)

- [ ] **Settings › Plugins › Marketplace**: install **LSP4IJ** (free, by Red Hat) and restart.
- [ ] **Settings › Languages & Frameworks › Language Servers**: click **+** to add a server.
- [ ] Fill in the server as in the table below, then click **OK**.
- [ ] Open a `.swift` file: completion, go to definition and error highlighting should start after a few seconds.

| Field | Value |
|---|---|
| Name | `SourceKit-LSP` |
| Command | `xcrun sourcekit-lsp` |
| Mappings › File name patterns | pattern `*.swift`, language id `swift` |

If the server shows no results, check **View › Tool Windows › Language Servers**
for its log, and run `./build.sh` again after changing `Package.swift`.

### 3. Add a run configuration for build and launch

- [ ] **Run › Edit Configurations… › + › Shell Script**.
- [ ] Fill in the configuration as in the table below.
- [ ] Use the **Run** button (`⌃R`) to build and launch the app.

| Field | Value |
|---|---|
| Name | `Build & Run` |
| Execute | Script text |
| Script text | `./build.sh && open build/PhotoTriage.app` |
| Working directory | the `PhotoTriage` project folder |

### Good to know

| Topic | Note |
|---|---|
| Debugging | Not available through this setup. To debug with breakpoints, open `Package.swift` in Xcode, or attach `lldb` to the running app |
| Refactoring | Limited to what SourceKit-LSP offers (rename, some quick fixes) |
| Alternative plugins | Third-party Swift plugins exist on JetBrains Marketplace (search for "Swift"); some are commercial. They replace step 2 only |
| Always launch via `build.sh` | Running the bare executable skips the app bundle's `Info.plist`, and macOS kills the app when it asks for Photos access |

## Checklist: how to use it

- [ ] Click **Choose Folder** and pick your photo collection (subfolders are included).
- [ ] Wait for "Checking against Photos library…" to finish (bottom left).
- [ ] Go through **To triage**: `K` = keep, `X` = skip, `U` = back to undecided, `←` `→` = navigate.
- [ ] To check focus, press `Space` (or double-click the photo) for 100 % and drag to look around. `F` = full screen.
- [ ] Stop whenever you like. Decisions are saved immediately.
- [ ] Click **Import N kept** to copy the kept photos into Photos.
- [ ] Next time, launch the app: it reopens the last folder and continues where you stopped.

## Triage one subfolder at a time

The menu at the top of the sidebar limits the list to one subfolder.

| Entry | Shows |
|---|---|
| All folders | The whole collection |
| Top level only | Photos directly in the chosen folder, not in subfolders |
| `2019/Summer` (12) | Photos in that folder and its subfolders; the number is how many are left to triage |

The status tabs (To triage, Keep, …) count only the selected folder. **Import N
kept** always imports every kept photo in the whole collection. The selected
folder is remembered between sessions.

## Checking focus

| Action | Effect |
|---|---|
| `Space` or **100%** button | Toggle between the whole photo and 100 % (one image pixel per screen pixel) |
| Double-click the photo | Zoom to 100 % at the clicked spot; double-click again to fit |
| Drag, or scroll with trackpad/mouse | Pan around a zoomed photo |
| Pinch | Zoom freely (up to 800 %) |
| `F` or **Full Screen** button | Full screen with only the photo; `F` or `Esc` leaves it |

Under the photo, and under each file name in the sidebar list, is its capture
date and time from EXIF, with seconds, which helps tell burst shots apart. A photo with no EXIF date shows its earliest file date,
labelled "file date" (hover it for details).

The sidebar list is sorted by capture time, oldest first, across all subfolders.
Photos with no date at all go to the end. Capture dates are read from every
file's header when a folder is opened or rescanned.

The full-resolution file is decoded in the background, so 100 % shows the
original pixels (briefly the 2400 px preview first). Every photo you move to
starts fitted again. Triage keys (`K` `X` `U` `←` `→`) keep working while
zoomed and in full screen.

## Views

| View | Contents |
|---|---|
| To triage | Not decided yet and not found in Photos |
| Keep | Marked keep, waiting for import |
| Skipped | Marked skip (never imported) |
| In library | Imported by this app, or detected as already in Photos |
| All | Everything in the folder |

## How "already imported" is detected

| Status | Rule |
|---|---|
| Imported | This app imported the file itself (stored with the Photos asset ID) |
| Already in Photos | A library photo has the same capture time, pixel size and original file name |
| Possible duplicate | Same capture time and pixel size, but a different file name. Stays in "To triage" with a warning so you decide |

The check uses metadata only, so it also works when originals are stored in
iCloud and not downloaded to the Mac.

## Limitations

| Topic | Behaviour |
|---|---|
| File types | Images only (JPEG, HEIC, PNG, TIFF, RAW…). Videos are ignored |
| RAW + JPEG pairs, Live Photos | Treated as separate files, not paired |
| Burst shots | Can show as "Possible duplicate" of each other's library copy (same second, same size) |
| Renamed or moved files | Decisions are stored per relative path inside the folder; moving or renaming a file resets its decision |
| Photos renamed before an earlier import | Shown as "Possible duplicate", not "Already in Photos" |
| Edited/cropped in Photos | A cropped library photo may no longer match its original file |
| Library | Always the System Photo Library |

## Resetting state

Use the **Triage** menu in the menu bar. Both items ask for confirmation and
apply to the currently opened folder only (all its subfolders, regardless of the
folder menu in the sidebar).

| Menu item | Forgets | Keeps |
|---|---|---|
| Reset Import Records for This Folder… | Which photos this app imported | Keep/skip decisions |
| Reset All State for This Folder… | Import records and all keep/skip decisions | Nothing |

Neither item changes your photo files or your Photos library. After a reset the
library is checked again, so photos imported earlier normally reappear as
"Already in Photos". Kept photos that are not found in the library return to
**Keep** and will be imported on the next import.

## Where state is kept

`~/Library/Application Support/PhotoTriage/<hash>.json`, one file per triaged
folder. Delete it to start over for that folder. Your photo files are never
modified or moved.

## Source layout

| File | Purpose |
|---|---|
| `PhotoTriageApp.swift` | App entry point |
| `AppModel.swift` | State, triage logic, import loop |
| `ContentView.swift` | UI (sidebar, preview, toolbar) |
| `PhotoLibrary.swift` | PhotoKit: library index, duplicate matching, import |
| `ImageTools.swift` | Folder scan, EXIF reading, thumbnails, full-resolution decode |
| `ZoomableImage.swift` | Zoomable, pannable detail photo (fit / 100 %) |
| `TriageStore.swift` | JSON persistence of decisions |
| `Models.swift` | Data types |
