# Toolbox

[![CodeQL](https://github.com/caldvs/toolbox/actions/workflows/codeql.yml/badge.svg)](https://github.com/caldvs/toolbox/actions/workflows/codeql.yml)
[![Latest release](https://img.shields.io/github/v/release/caldvs/toolbox)](https://github.com/caldvs/toolbox/releases/latest)
![macOS 14+](https://img.shields.io/badge/macOS-14%2B-blue)

A macOS menu bar app that turns the notch into a home for small features. Hover the notch (or click, if you prefer) to open it. When it's closed, live features show either side of the camera.

| Feature | What it does |
| --- | --- |
| Screenshots | Your latest screenshots, ready to drag or copy, and kept off your Desktop |
| Clipboard | Clipboard history: ⌃⌘V for the panel, hold ⌘⇧ and tap V to cycle |
| Murmur | Hold fn, speak, let go: your words are typed where the cursor is. Speech recognition runs on your Mac (Parakeet) |
| Calendar | The month at a glance, plus work anniversaries |
| Timer | Focus sessions with short breaks |
| Shelf | Park files and links until you need them |
| Sun | Sunrise, sunset and twilight on an arc |
| Work | Clock in and out; keeps a worksheet (CSV) of your hours |

Turn features on or off and reorder them in Settings → Features.

## Install

Download `Toolbox-x.y.z.zip` from the [latest release](https://github.com/caldvs/toolbox/releases/latest), unzip it, and move Toolbox.app to Applications. Updates arrive automatically through [Sparkle](https://sparkle-project.org). You can also use Check for Updates… in the menu bar menu or Settings → General.

## Build from source

Command Line Tools are enough; no Xcode project.

```bash
swift build                        # compile
./scripts/build-app.sh --run       # build, sign and launch build/Toolbox.app
./scripts/build-app.sh --install   # also copy it to /Applications
```

## Testing

```bash
.build/debug/Toolbox --selftest          # logic tests for every feature (19 groups)
.build/debug/Toolbox --snapshot out/     # renders every notch look to PNGs
```

The self-tests use temporary folders and a scratch settings store, so they never touch your data.

## Security

- **Code scanning:** [CodeQL](https://github.com/caldvs/toolbox/security/code-scanning) analyses the Swift code with the `security-extended` queries. It runs on every push and pull request to `main`, and weekly. See [`.github/workflows/codeql.yml`](.github/workflows/codeql.yml).
- **Signed updates:** every release zip is signed with an EdDSA key. The app only installs updates whose signature matches the public key built into it.
- **On-device:** Murmur's speech recognition runs locally; nothing you say leaves your Mac.
