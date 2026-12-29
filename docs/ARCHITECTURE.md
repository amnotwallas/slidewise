# Architecture

```
MultitouchSupport ─ contacts ─▶ InputPipeline ─▶ Rust engine
                                   ▲    │
event tap ◀─ pointer and buttons ──┘    └─ recognized gestures ─▶ ActionPerformer
```

| Path | Contents |
| --- | --- |
| `engine/` | Gesture recognition, zone resolution, conflict checks and the room each gesture has, in Rust without dependencies |
| `Sources/CSlidewiseEngine` | The C interface between Swift and Rust |
| `Sources/CMultitouch` | Data layouts of the private framework |
| `Sources/SlidewiseCore` | Configuration, versioned JSON files and alignment |
| `Sources/Slidewise` | The application: input, actions and editor |
| `Resources/Icon` | Drawings of the app icon, packed by `scripts/make-icon.swift` |
| `prototypes/contact-probe` | The program used to check the feasibility of contact capture |

Every connected trackpad is read, including those that connect later, and each has its own engine, with its size and the gesture in progress on it. A multitouch device that macOS treats as a mouse is left out.

A zone holds one or more gestures. It says where the fingers start, so a movement can leave it, and only the edge of the trackpad limits it. The engine reports whether each gesture fits, and the editor uses that to warn and to draw its path.

## Radial menu

```
gesture ─┐
hot key ─┼─▶ RadialMenuController ─▶ RadialMenuPanel ─▶ ActionPerformer
button ──┘
```

- The keyboard shortcut is a system hot key, so no other key is ever seen. The mouse button needs an event tap for that button, which only middle and side buttons can be.
- The panel never takes the keyboard. While it is open, Escape is taken as a hot key and clicks elsewhere close it.
- Its window is made ahead, when something can open it, and kept hidden until the items change. The pointer is followed by its events only while the menu is open.
- Gestures are suspended while it is open.

## Safety

Input always wins over features:

- The event tap is enabled only while a touch may need it, and runs on its own thread.
- The pointer is withheld only after a slide has been recognized. It is released when the fingers lift or change in number, or 0.3 seconds after contacts stop arriving.
- If the engine fails, the failure is contained and every event is delivered unchanged.
- Private functions are looked up at runtime and frames are validated. If something does not match, contact capture turns itself off.
- Touches while typing and large contacts, such as a palm, are ignored.
- **Pause Gestures** in the menu bar stops contact capture completely.

## Private APIs

macOS has no public API for trackpad contacts outside of an application's own windows. Slidewise uses `MultitouchSupport`, and `DisplayServices` for brightness. Both are private: a macOS update can break them, and they rule out the Mac App Store. See [Feasibility](FEASIBILITY.md).

## Configuration

The configuration is stored in `~/Library/Application Support/Slidewise/configuration.json`, in version 2 of its format. A file from version 1 is migrated when it is read, after keeping a copy named `configuration.v1-backup.json`. Coordinates go from 0 to 1 with the origin at the top left, so profiles do not depend on the size of the trackpad. A file that is damaged or comes from a newer version is kept as a backup and never overwritten silently.

Two click zones along the bottom edge are part of the default profile but turned off, because they change how native clicks behave.

## Memory

macOS does not take back the memory SwiftUI uses until the process ends. After its last window closes, the app waits until the Mac has had no input for 3 seconds, checked every 30, saves, stops its gestures and opens a new copy of itself. If that fails, it resumes and keeps running.

## Adding a language

Add the translations to `Resources/Localizable.xcstrings`, with Xcode or a text editor, and build. `scripts/strings.py check` reports missing entries. English is the fallback.

## Known limitations

- The zones apply to every trackpad, in proportion to its size. The editor draws the built-in one if there is one, and measures and warns for that size.
- macOS does not say which trackpad was clicked. With fingers on two, a click belongs to the one touched last.
- Gestures with three or four fingers cannot replace those of macOS; both respond. The editor warns about it.
- With Tap to Click on, a tap in a double-tap zone still produces its first native click.
- Volume and brightness of some external outputs and displays can only be changed in larger steps, or not at all.

## Signing

`scripts/build-app.sh` signs with `SIGN_IDENTITY` if it is set, else with the certificate made by `scripts/create-signing-identity.sh`, else ad hoc. macOS ties the Accessibility permission to the signature: if the certificate changes, or with ad hoc builds, remove Slidewise from the list in System Settings and allow it again.
