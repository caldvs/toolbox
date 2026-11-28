# Notchkit (working name)

A macOS 14+ menu bar app that turns the notch into a home for small features (Stash, Timer, Shelf so far). SwiftPM package, AppKit + SwiftUI, no Xcode project. Design canvas: https://claude.ai/artifact/TqNL7sjnom96a1vyrpjKuP (page "App skeleton").

## Build and run

```bash
swift build                          # compile check
./scripts/build-app.sh --run         # → build/Notchkit.app, signed, relaunched
./scripts/build-app.sh --install     # also copies to /Applications (needed for Launch at login)
.build/debug/Notchkit --snapshot DIR # renders each notch look to PNGs offscreen
.build/debug/Notchkit --selftest     # checks the screenshot-moving logic in temp folders
```

## Toolchain gotchas (same as ~/Developer/stash)

- Command Line Tools only, no Xcode: SwiftUI `@State`, `@Entry`, `#Preview` don't compile. Keep view state in an `ObservableObject` (`@ObservedObject` / `@Published`).
- `swift-tools-version:5.9` keeps Swift 5 mode. `ImageRenderer` code needs `@MainActor`.
- `ImageRenderer` can't draw `.onDrop` targets (yellow placeholder), hence `NotchModel.rendering`.

## Architecture (`Sources/Notchkit/`)

| Path | Role |
| --- | --- |
| `Core/Feature.swift` | The plug-in contract: tab, open view, optional live wing / event / drops / settings page |
| `Core/FeatureRegistry.swift` | Order + on/off of features; forwards their changes |
| `Core/AppSettings.swift` | UserDefaults-backed settings |
| `Notch/NotchModel.swift` | Looks (idle / wings / event / open), shape sizes, event timing |
| `Notch/NotchController.swift` | Transparent panel over the notch; polls the mouse every 50 ms for hover, global click monitor for click mode, opens on file drags |
| `Notch/NotchView.swift` | NotchShape and all notch SwiftUI |
| `Features/*.swift` | Stash (screenshots), Timer (pomodoro), Shelf (file drop) |
| `Settings/SettingsWindow.swift` | Settings window: General, Features (reorder/toggle), a page per feature |

Adding a feature: subclass `Feature`, add it to the array in `AppDelegate`.

Closed-notch rules: one live feature splits across both wings (`splitWing`); two live features get a wing each (`compact`), in Settings order; an event takes the whole pill for its duration.

Stash: a screenshot is any image with the `kMDItemIsScreenCapture` xattr in the macOS screenshot folder, or any image in `~/Library/Application Support/Notchkit/Stash`. "Keep Desktop clean" rewrites `com.apple.screencapture location` (and restores it when turned off). Expired stash files move to `~/Pictures/Screenshots`; nothing is deleted except by the trash button.

## Not done yet

Floating pill on non-notch screens (it currently hangs from the top edge), hiding in full screen, "all displays", app icon, tests, a GitHub remote.

## Git

Local repo on `main`, no remote yet. Commit when a change is done; push only when the user asks.
