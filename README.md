# Slidewise

Slidewise adds configurable zones to the Mac trackpad. Slide along an edge to change the brightness or the volume, or place virtual buttons that press shortcuts, open applications and arrange windows. It complements the gestures of macOS and never changes system preferences.

> **Status: early development.** Read [what has been verified](docs/TESTING.md) before relying on it.

## Features

- Slides, one-shot swipes, taps, double taps, long presses and clicks, with one to four fingers and optional modifier keys.
- Actions: volume, brightness, media keys, tabs, keyboard shortcuts, clicks, opening applications and placing windows.
- A visual editor drawn to scale, with a grid of 1, 2 or 5 millimeters, alignment guides, conflict warnings, undo and a test mode that shows your fingers without performing actions.
- A Global profile, plus profiles that replace it while an application is active. Profiles can be exported and imported.
- English and Spanish, light and dark appearance.
- No account, telemetry or network access.

In the editor, drag on an empty area to draw a zone. Arrow keys move the selected zone 1 mm, or 5 mm with Shift, and resize it with Option. While dragging, Command ignores the grid and Shift keeps one direction.

The default profile uses the left edge for brightness, the right edge for volume and the top edge to switch tabs. Two click zones along the bottom are included but turned off, because they change how native clicks behave. The center is left to macOS.

## Requirements

- An Apple silicon Mac with macOS 14 or later. Only a MacBook Air (M4) with macOS 27.0 has been tested.
- To build: the Xcode Command Line Tools (Swift 6) and Rust 1.85 or later. Xcode is not needed.

## Build

```sh
scripts/build-app.sh
open dist/Slidewise.app
```

Run the tests with:

```sh
(cd engine && cargo test)
scripts/build-engine.sh && swift test
scripts/extract-strings.sh | scripts/strings.py check
```

### Accessibility permission

Volume, brightness and opening applications work without any permission, but only with it does macOS show its volume and brightness notice; until then the level changes without one. Shortcuts, clicks, media keys, windows and holding the pointer still during a slide need **System Settings › Privacy & Security › Accessibility**.

Without a certificate, macOS treats each build as a different application: after rebuilding, remove Slidewise from that list and add it again. To avoid this, create a certificate for local builds once. It is stored in your login keychain, and `scripts/build-app.sh` uses it from then on:

```sh
scripts/create-signing-identity.sh
```

To use another certificate, set `SIGN_IDENTITY`. If the certificate changes, the permission has to be given again.

## How it works

```
MultitouchSupport ─ contacts ─▶ InputPipeline ─▶ Rust engine
                                   ▲    │
event tap ◀─ pointer and buttons ──┘    └─ recognized gestures ─▶ ActionPerformer
```

| Path | Contents |
| --- | --- |
| `engine/` | Gesture recognition, zone resolution and conflict checks in Rust, without dependencies |
| `Sources/CSlidewiseEngine` | The C interface between Swift and Rust |
| `Sources/CMultitouch` | Data layouts of the private framework |
| `Sources/SlidewiseCore` | Configuration, versioned JSON files and alignment |
| `Sources/Slidewise` | The application: input, actions and editor |
| `Resources/Icon` | Drawings of the app icon, packed by `scripts/make-icon.swift` |
| `prototypes/contact-probe` | The program used to check the feasibility of contact capture |

### Safety

Input always wins over features:

- The event tap is enabled only while a touch may need it, and runs on its own thread.
- The pointer is withheld only after a slide has been recognized. It is released when the fingers lift or change in number, or 0.3 seconds after contacts stop arriving.
- If the engine fails, the failure is contained and every event is delivered unchanged.
- Private functions are looked up at runtime and frames are validated. If something does not match, contact capture turns itself off.
- Touches while typing and large contacts, such as a palm, are ignored.
- **Pause Gestures** in the menu bar stops contact capture completely.

### Private APIs

macOS has no public API for trackpad contacts outside of an application's own windows. Slidewise uses `MultitouchSupport`, and `DisplayServices` for brightness. Both are private: a macOS update can break them, and they rule out the Mac App Store. See [docs/FEASIBILITY.md](docs/FEASIBILITY.md).

## Configuration

The configuration is stored in `~/Library/Application Support/Slidewise/configuration.json`. Coordinates go from 0 to 1 with the origin at the top left, so profiles do not depend on the size of the trackpad. A file that is damaged or comes from a newer version is kept as a backup and never overwritten silently.

## Adding a language

Add the translations to `Resources/Localizable.xcstrings`, with Xcode or a text editor, and build. `scripts/strings.py check` reports missing entries. English is the fallback.

## Known limitations

- One trackpad at a time. The built-in one is preferred.
- Gestures with three or four fingers cannot replace those of macOS; both respond. The editor warns about it.
- With Tap to Click on, a tap in a double-tap zone still produces its first native click.
- Volume and brightness of some external outputs and displays can only be changed in larger steps, or not at all.

## Credits

Slidewise has no third-party dependencies and includes no third-party code. These projects were studied as references for the concept and the interface: [Brink](https://zerowing.in/brink/), [Subsurface](https://github.com/mrkai77/Subsurface), [Loop](https://github.com/mrkai77/Loop) and [BetterTouchTool](https://folivora.ai). The layout of contact data builds on what the macOS community has documented about `MultitouchSupport` over the years.

## License

[MIT](LICENSE)
