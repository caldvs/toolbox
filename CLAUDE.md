# Toolbox

A macOS 14+ menu bar app that turns the notch into a home for small features (Screenshots, Clipboard, Murmur dictation, Calendar, Timer, Shelf, Sun, Work so far). SwiftPM package, AppKit + SwiftUI, no Xcode project. Design canvas: https://claude.ai/artifact/TqNL7sjnom96a1vyrpjKuP (page "App skeleton").

## Build and run

```bash
swift build                          # compile check
./scripts/build-app.sh --run         # → build/Toolbox.app, signed, relaunched
./scripts/build-app.sh --install     # also copies to /Applications (needed for Launch at login)
scripts/release.sh 0.2.0 notes.md     # new version: bump, build, zip, Sparkle-sign, GitHub release, appcast.xml
.build/debug/Toolbox --snapshot DIR # renders each notch look to PNGs offscreen
.build/debug/Toolbox --selftest     # every logic test (21 groups); exits non-zero on a failure
.build/debug/Toolbox --transcribe file.wav [v2|v3]  # Murmur speech recognition without the UI
open build/Toolbox.app --args --settings general  # opens Settings on a page (general, features, or a feature id)
open build/Toolbox.app --args --open calendar   # opens the notch pinned on a tab
open build/Toolbox.app --args --check-updates   # checks the appcast at launch (test a release)
```

Named Notchkit while in development. The bundle id stays `app.notchkit.mac` so settings and the Accessibility/Microphone permissions carried over the rename; don't change it.

Data: every feature's files live under `~/Library/Application Support/Toolbox/` (`Murmur`, `Clipboard`, `Screenshots`, `Work`), defined in `Core/DataFolders.swift`. Older builds used `Murmur`, `Stash` and `Notchkit/Stash` directly under Application Support; `DataFolders.migrate()` moves them across at launch before any feature loads (merging item by item if the new folder exists, never overwriting, removing the old folder once empty). Moving a folder again needs another entry in `DataFolders.moves`.

## Self-tests

No XCTest with Command Line Tools, so tests are `--selftest` groups in `SelfTest.swift` (screenshots moving, tenure, copy kinds, folder watcher, Murmur, sun times, work log) and `SelfTestFeatures.swift` (classifier, ClipStore, pasteboard skip rules, registry + notch looks, timer, shelf, screenshot expiry/pins, SkyNow, voice gate, work edits, updater plist); the data-folder migration and cycle-memory groups are in `SelfTest.swift`. Each group runs on its own and a summary prints at the end. They never touch real data: temp folders, and one scratch defaults suite `toolbox-selftest` wiped around each group, which is why `AppSettings`, `ClipboardSettings`, `ClipStore`, `ShelfFeature` and `SkyNow` take injectable defaults/dirs/calendar. Add a group for any new logic. UI is checked with `--snapshot` (`ui-sheet.png`, `sun-sheet.png`) and by eye in the running app.

## Toolchain gotchas (same as ~/Developer/stash)

- Command Line Tools only, no Xcode: SwiftUI `@State`, `@Entry`, `#Preview` don't compile. Keep view state in an `ObservableObject` (`@ObservedObject` / `@Published`).
- `swift-tools-version:5.9` keeps Swift 5 mode. `ImageRenderer` code needs `@MainActor`.
- `ImageRenderer` can't draw `.onDrop` targets (yellow placeholder), hence `NotchModel.rendering`.

## Architecture (`Sources/Toolbox/`)

| Path | Role |
| --- | --- |
| `Core/Feature.swift` | The plug-in contract: tab, open view, optional live wing / event / drops / settings page |
| `Core/FeatureRegistry.swift` | Order + on/off of features; forwards their changes |
| `Core/AppSettings.swift` | UserDefaults-backed settings |
| `Notch/NotchModel.swift` | Looks (idle / wings / event / open), shape sizes, event timing |
| `Notch/NotchController.swift` | Transparent panel over the notch; polls the mouse every 50 ms for hover, global click monitor for click mode, opens on file drags |
| `Notch/NotchView.swift` | NotchShape and all notch SwiftUI |
| `Features/ScreenshotsFeature.swift` | Recent screenshots, Keep Desktop clean, move screenshots off the Desktop |
| `Features/Clipboard/` | Clipboard history ported from ~/Developer/stash (the standalone Stash app): ClipStore, PasteboardWatcher, Paster, HotKey, QuickPanel (⌃⌘V), CycleHUD (⌘⇧V card) |
| `Features/Murmur/` | Hold-fn dictation ported from ~/Developer/murmur (see its CLAUDE.md for how dictation, the near-voice gate and the sounds work). `DictationState` (was AppState), `MurmurStore`, `DictationOverlay` (its own island under the notch; the notch is suppressed meanwhile), `MurmurFeature` (tab + settings). Parakeet via the FluidAudio package (first build downloads it). Dictations with no text field focused (`TextInserter.focus() == .notText`) go to `unplaced` (1–10, default 5) and show in the tab and as a wing count. The model is prepared every launch (about 0.3 s from CoreML's cache, 15 s or more when it has to recompile, e.g. after an update); fn works meanwhile and the transcription waits for it (`Transcriber.waitUntilLoaded`) |
| `Features/Calendar/` | Month view + work anniversaries from a start date (`WorkTenure`: monthly to 11 months, then every 6 months) |
| `Features/TimerFeature.swift`, `ShelfFeature.swift` | Pomodoro; shelf of files and links (`ShelfItem`, saved as JSON under `shelfItems2`; drop or Paste; no closed-notch wing) |
| `Features/Sun/` | Sunrise, sunset and twilight on an arc (`Solar`: low-precision sun position, crossings at −0.833° and −6°; `SkyNow`: next event, phase, the arc's points tagged with times). Drawn as one smooth cosine wave over the 24 h around solar noon, cut by a horizon line placed so the share above it is the real day length; pale above, deep blue below, the sun a soft dot (the user's reference was a weather-widget sun curve; they rejected real-altitude plots and a fixed arc with labels on it). Text: next event large, then the sky phase and how long ago sunset was. Place: Location Services (asked the first time the tab opens, last fix saved as `sunLastPlace`), else the time zone's city from `/usr/share/zoneinfo/zone.tab`. Closed-notch wing is opt-in (`sunShowWing`) |
| `Features/Work/` | Clock in and out. `WorkLog`: sessions (`WorkSession`, `end` nil while clocked in) in `Toolbox/Work/sessions.json`, mirrored on every change to `Worksheet.csv` beside it (Date, Day, Clock in, Clock out, Hours, Day total); a session past midnight counts towards both days. Tab: today's h:mm, Clock in/out, Monday-first week bars against the daily target (`workDailyHours`, default 7.5). Wing while clocked in. Settings: edit or delete sessions, add a missed day, open the worksheet |
| `Core/Updater.swift` | Sparkle auto-updates (`SPUStandardUpdaterController`; off outside a built .app). Feed `appcast.xml` on main (raw.githubusercontent.com), zips on GitHub releases, EdDSA key in the login keychain (public half `SUPublicEDKey` in Info.plist; losing the private key means installed copies can't take updates). `build-app.sh` embeds Sparkle.framework in Contents/Frameworks. Check for Updates… in the menu bar menu and Settings → General |
| `Core/LinkExtractor.swift` | Finds the real URL behind a titled link (Teams/SharePoint copy "Document" as HTML/RTF). Used by the clipboard (keeps the URL as a `.link` clip with `linkTitle`, plus rich text that pastes the titled link) and the Shelf |
| `Settings/SettingsWindow.swift` | Settings window: General, Features (reorder/toggle), a page per feature |

Adding a feature: subclass `Feature`, add it to the array in `AppDelegate`. Stop watchers and global shortcuts in `enabledDidChange(false)`.

## Scope the user has chosen

- **To-dos stay in Jot** (~/Developer/jot). Don't add a to-do feature here.
- Clipboard keeps the exact behaviour of the standalone Stash app (see ~/Developer/stash/CLAUDE.md, "Behaviour the user has chosen"): instant ⌘⇧V card with no animation, no wrap stepping back, ⌃⌘V panel. One change from Stash, asked for by the user: a ⌘⇧V cycle started within 10 s of the last one starts on the clip it stopped on (`CycleMemory`), so after releasing in the wrong window you can switch and paste it again with one tap; stopping on the newest clip, or copying something new, forgets it. Its data is in `Toolbox/Clipboard` (moved from the Stash app's `Stash` folder) and its settings were imported once from the `app.stash.mac` defaults. Don't run both apps at once: they fight over ⌘⇧V.
- Murmur (dictation) is in, on by default, replacing the standalone Murmur app. Its history and dictionary are in `Toolbox/Murmur` (moved from the Murmur app's folder, so the standalone app no longer sees them); its settings were imported once from `dev.callum.murmur`. Don't run both apps: they'd both answer fn. Murmur's design choices (the small waveform island, Tap sound, defaults) carry over.

Open notch (700 pt; the user wants it compact, never wider). It is one fixed size on every tab, 700 × (tab row + `NotchModel.contentHeight` 170 pt): the content gets a fixed frame, so a tab must fit, never push it (Clips is one scrolling column of the newest 50; Shots cards fill 624 pt exactly). Tabs are icons (the feature's `symbol` at 13 pt in a 36×26 capsule; the user prefers them small, name in the tooltip). Tabs then pin and settings (26 pt circles, far right) are split as evenly as possible either side of the camera and spread edge to edge on each side with equal gaps (the user wants them using the row's whole width, not bunched). The user asked for icons over words so the row never shifts. Appearance (Settings → General): Dark (default, blends with the camera), Light (white), Frosted (the menu bar's material, `FrostedGlass`, an NSVisualEffectView `.popover` (`FrostedEffectView`) with its 60% white "fill" layer thinned, its grey "tone" layer hidden and the blur saturated, as the stock materials read flat grey; snapshots draw it white since ImageRenderer can't), or Match macOS. Colours use `.primary` and `Color.notchSurface`; text on the accent or on black circles is explicitly white. The idle shape is hidden in Light.

Closed-notch rules: one live feature splits across both wings (`splitWing`); two live features get a wing each (`compact`), in Settings order; an event takes the whole pill for its duration.

Screenshots: a screenshot is any image with the `kMDItemIsScreenCapture` xattr in the macOS screenshot folder, or any image in `Toolbox/Screenshots` (the stash). A screenshot location set by an old build to the stash or to the legacy `Notchkit/Stash` is moved to ~/Pictures/Screenshots at launch. "Keep Desktop clean" points `com.apple.screencapture location` at ~/Pictures/Screenshots (not the stash: with the capture preview on, macOS saves through a sandboxed helper that can't write in ~/Library and falls back to the Desktop) (and restores it when turned off). New captures are spotted by folder watchers (`FolderWatcher`, kqueue); expired stash files move to `~/Pictures/Screenshots` on a 5-minute check (`expiryCheckInterval`); nothing is deleted except by the trash button.

## Not done yet

Floating pill on non-notch screens (it currently hangs from the top edge), hiding in full screen, "all displays", app icon.

## Git

`main` on GitHub at caldvs/toolbox (public). Commit when a change is done; push only when the user asks. No Claude attribution anywhere: no `Co-Authored-By` trailer, no "Generated with Claude Code" line in commits, PRs or release notes (the history was rewritten to remove them).

CI: `.github/workflows/codeql.yml` runs CodeQL security scanning (Swift, `security-extended` queries, manual `swift build` on macos-15) on pushes and PRs to main and weekly. Alerts are under the repo's Security → Code scanning.
