# Slidewise

![A pencil drawing of a trackpad on grid paper. A finger slides up a yellow zone on its right edge, next to notes that read draw, choose, slide and a card showing the volume at 75%.](assets/banner.jpg)

Turn the edges of your Mac trackpad into controls.
Slide along an edge to change the volume or the brightness, double-tap a corner to skip a song, open a ring of shortcuts around the pointer, or draw your own zones and decide what they do.

**Draw or drag a zone → Choose an action → Slide**

<p align="center">
  <a href="https://github.com/amnotwallas/slidewise/actions/workflows/tests.yml"><img src="https://github.com/amnotwallas/slidewise/actions/workflows/tests.yml/badge.svg" alt="Automated tests" /></a>
  <img src="https://img.shields.io/badge/Swift-6-F05138?style=flat-square&logo=swift&logoColor=white" alt="Swift 6" />
  <img src="https://img.shields.io/badge/SwiftUI_+_AppKit-native-0A84FF?style=flat-square&logo=apple&logoColor=white" alt="Native SwiftUI and AppKit" />
  <img src="https://img.shields.io/badge/Rust-engine-2F3140?style=flat-square&logo=rust&logoColor=white" alt="Rust engine" />
  <img src="https://img.shields.io/badge/macOS-14+-2F3140?style=flat-square&logo=apple&logoColor=white" alt="macOS 14 or later" />
  <img src="https://img.shields.io/badge/License-MIT-F2AE0C?style=flat-square" alt="MIT license" />
</p>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="assets/editor-dark.png">
  <img src="assets/editor-light.png" alt="The Slidewise editor: profiles on the left; in the center, a trackpad drawn to scale with zones for music, tabs, brightness, the radial menu, a screenshot and window placement, above a tray of components to drag; on the right, the gestures of the selected Media Controls zone.">
</picture>

<p align="center"><sub>An example layout. Every zone can be moved, resized and given another gesture or action.</sub></p>

## The project in one minute

| | |
| --- | --- |
| **What it is** | A native macOS menu bar app with a visual editor for trackpad gestures |
| **The problem** | macOS does not let you assign your own actions to areas of the trackpad, and offers no public API to read touches outside an app's own windows |
| **The solution** | A gesture engine in Rust connected to a Swift app, designed so that normal pointer and keyboard use always comes first |
| **Footprint** | A 3 MB app that uses about 12 MB of memory in the background, or 19 MB with the radial menu ready, with no third-party dependencies |
| **Privacy** | No account, no telemetry and no network access |
| **Quality** | 133 automated tests that run on every change, English and Spanish, light and dark appearance |

## Radial menu

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="assets/radial-dark.png">
  <img src="assets/radial-light.png" alt="The radial menu editor: a ring of eight round buttons for copy, paste, play, Safari, Terminal, Notes, window and mute, with every action below to drag onto it, and the selected item on the right.">
</picture>

A ring of 4 to 8 shortcuts that opens around the pointer. Choose one by pointing and clicking; Escape or a click outside closes it. The application you were using keeps the keyboard, so copy and paste reach it.

Open it with a gesture on the trackpad, a keyboard shortcut of your choice or a middle or side button of a mouse, which also works without a trackpad. Each application can have its own ring.

## Gestures that fit

A zone says where the fingers start, not where they may go. The editor draws the path of each gesture from the selected zone, and when the edge of the trackpad leaves no room for it, says so and marks it in the menus.

## Engineering highlights

- **Two languages, one small boundary.** Rust recognizes the gestures and Swift handles the system and the interface. They meet in a minimal C interface, so the engine can be tested without a trackpad, including with random touch sequences.
- **It stays out of the way.** Slidewise listens to pointer events only while a touch may need it. If the engine fails, the failure is contained and every event passes through unchanged.
- **Careful use of undocumented APIs.** Touches come from a private framework, so it was [studied with a prototype](docs/FEASIBILITY.md) first. Its functions are looked up at runtime, its data is validated, and the feature turns itself off if anything does not match.
- **An editor measured in millimeters.** The trackpad is drawn to scale, with an exact grid, alignment guides, keyboard control, undo and warnings about conflicts with macOS gestures.
- **Measured before it was optimized.** The radial menu took about 35 ms to build each time it opened. Its window is now made ahead and kept hidden, so opening takes a few milliseconds, and it follows the pointer by events instead of reading it 60 times a second.
- **A bug worth explaining.** Double taps failed only once the Accessibility permission was given. Slidewise was turning its own event listener off between the two taps, and mistook the notice from macOS for a failure that cancels the gesture. The fix tells both cases apart.

## Metrics

Measured on a MacBook Air (M4). CPU is a share of one core, not of the whole processor.

| | |
| --- | --- |
| **App size** | 2.7 MB, or 1.6 MB to download |
| **In the background** | About 12 MB of memory, or 19 MB with the radial menu ready, and 0.003 % CPU while the trackpad is not touched |
| **While touching** | 0.1 % to 0.6 % CPU, measured on 0.1.0 |
| **Opening the radial menu** | 4 to 9 ms, or about 7 ms the first time |
| **With the editor open** | About 76 MB of memory |
| **Network** | No connections |

While developing 0.1.0, the editor was profiled and improved, using the same simulated input before and after:

| | Before | After |
| --- | --- | --- |
| **CPU while moving a zone** | 70 % | 30 % |
| **Positions drawn per second** | 29 | 58 |
| **CPU in test mode, one finger** | 25 % | 15 % |
| **Memory after closing the editor** | 50 to 75 MB | About 13 MB |

Most of the time went to views that did not need to change: moving a zone also listed every open application again. The memory comes back because Slidewise quietly restarts, in about 0.2 seconds, once the editor is closed and nobody is using the Mac.

[How it was measured](docs/TESTING.md#measurements). Battery use has not been measured.

## Built with

What each technology does while the app runs. Orange is Swift, dark gray is Rust, blue is macOS and yellow is data:

```mermaid
flowchart TB
    touches["<b>MultitouchSupport</b><br/>finger positions"]
    pointer["<b>CoreGraphics</b><br/>pointer and clicks"]
    ui["<b>SwiftUI + AppKit</b><br/>editor and menu bar"]
    config["<b>JSON</b><br/>profiles and zones"]
    input["<b>Swift</b><br/>input pipeline"]
    engine["<b>Rust</b><br/>gesture engine"]
    actions["<b>Swift</b><br/>actions"]
    levels["<b>CoreAudio + DisplayServices</b><br/>volume and brightness"]
    keys["<b>CoreGraphics</b><br/>media keys and shortcuts"]
    windows["<b>Accessibility + AppKit</b><br/>windows and applications"]

    touches -->|touches| input
    pointer <-->|events| input
    ui --> config
    config -->|zones| input
    engine <-->|C interface| input
    input -->|recognized gestures| actions
    actions --> levels
    actions --> keys
    actions --> windows

    classDef swift fill:#F05138,stroke:#B93A25,color:#FFFFFF
    classDef rust fill:#2F3140,stroke:#8A8FA8,color:#FFFFFF
    classDef data fill:#F2AE0C,stroke:#B07D00,color:#1F2028
    classDef system fill:#0A66C2,stroke:#07498B,color:#FFFFFF
    class ui,input,actions swift
    class engine rust
    class config data
    class touches,pointer,levels,keys,windows system
```

And how the tools turn the code into an app:

```mermaid
flowchart LR
    cargo["<b>Cargo</b><br/>builds and tests<br/>the Rust engine"]
    swiftpm["<b>Swift Package Manager</b><br/>builds the app"]
    tests["<b>Swift Testing</b><br/>checks the app"]
    strings["<b>String Catalog</b><br/>English and Spanish"]
    bundle["<b>Shell + Python scripts</b><br/>pack and sign"]
    app(["Slidewise.app"])

    cargo -->|static library| swiftpm
    swiftpm --> tests
    swiftpm -->|executable| bundle
    strings -->|translations| bundle
    bundle --> app

    classDef swift fill:#F05138,stroke:#B93A25,color:#FFFFFF
    classDef rust fill:#2F3140,stroke:#8A8FA8,color:#FFFFFF
    classDef data fill:#F2AE0C,stroke:#B07D00,color:#1F2028
    class swiftpm,tests swift
    class cargo rust
    class strings,bundle,app data
```

Read more in [Architecture](docs/ARCHITECTURE.md).

## How it compares

Other apps do more in many ways. This is what their own pages said in December 2026:

| | Slidewise | [BetterTouchTool](https://folivora.ai) | [Edgy](https://github.com/garavitgabriel/edgy) | [Brink](https://zerowing.in/brink) | [Swish](https://highlyopinionated.co/swish/) |
| --- | --- | --- | --- | --- | --- |
| **Made for** | Your own zones | Customizing every input | Edges and corners | Edges and corners | Windows |
| **Where gestures start** | Zones of any size, drawn anywhere | Whole trackpad, edges and corners | 4 edges, in up to 4 parts, and 4 corners | 4 edges and 4 corners | Title bars, Dock and menu bar |
| **Different per app** | Yes | Yes | Yes | Not mentioned | Not mentioned |
| **Magic Mouse** | No | Yes | Not mentioned | Yes | Yes |
| **Price** | Free | From $15, with a trial | Free to build, $5 version announced | Free | Paid, with a trial |
| **Open source** | MIT | Not mentioned | MIT | Not mentioned | Not mentioned |

**What others have and Slidewise does not**

- BetterTouchTool recognizes five fingers, pinches, rotations, force clicks and drawn shapes, and also customizes keyboards, mice and Stream Decks.
- Edgy adjusts the brightness of external displays, runs Shortcuts and explains why it ignored a touch.
- Brink is notarized by Apple, so it opens without warnings, and it updates itself.
- Swish has a complete set of gestures for windows, displays and spaces.

**Where Slidewise stands out**

- A zone can be anywhere and any size, not only along an edge. It is drawn on a trackpad to scale and adjusted in millimeters.
- The editor warns when a zone overlaps another or clashes with a macOS gesture.
- It is free and open source, has no third-party dependencies and never connects to the internet.

## Try it

### Download

1. Get `Slidewise-0.2.0.zip` from [Releases](https://github.com/amnotwallas/slidewise/releases), open it and move Slidewise to Applications. It needs an Apple silicon Mac with macOS 14 or later.
2. Open it. macOS will block it, because it is not notarized by Apple, which requires a paid account.
3. If you trust it, go to **System Settings → Privacy & Security** and choose **Open Anyway**.

Each release includes a SHA-256 checksum to confirm that the download is intact. If you would rather not trust a download, build it yourself.

### Build it

You need an Apple silicon Mac with macOS 14 or later, the Xcode Command Line Tools (Swift 6) and Rust 1.85 or later:

```sh
scripts/build-app.sh
open dist/Slidewise.app
```

The left edge changes the brightness, the right edge the volume and the top edge switches tabs. The center is left to macOS.

<details>
<summary>What can a zone do?</summary>

- **Gestures:** slides, swipes, taps, double taps, long presses and clicks, with one to four fingers and optional modifier keys. One zone can hold several.
- **Actions:** volume, brightness, media keys, tabs, keyboard shortcuts, copy and paste, clicks, opening applications, placing windows and opening the radial menu.
- **Profiles:** a Global one, plus others that replace it while an application is active. They can be exported and imported.
- **Test mode:** shows your fingers and the recognized gestures without performing any action.

In the editor, drag a component or an action from the tray onto the trackpad, or drag on an empty area to draw a zone. Arrow keys move the selected zone 1 mm, or 5 mm with Shift, and resize it with Option. While dragging, Command ignores the grid and Shift keeps one direction.

</details>

<details>
<summary>Why does it ask for the Accessibility permission?</summary>

Volume, brightness, opening applications and the radial menu work without it. It is needed to press media keys and shortcuts, copy and paste, click, arrange windows, use a mouse button for the menu, hold the pointer still during a slide, and let macOS show its own volume and brightness notice.

macOS treats each unsigned build as a different application and forgets the permission. To keep it across builds, create a local certificate once. It is stored in your login keychain:

```sh
scripts/create-signing-identity.sh
```

</details>

<details>
<summary>How do I run the tests?</summary>

```sh
(cd engine && cargo test)
scripts/build-engine.sh && swift test
scripts/extract-strings.sh | scripts/strings.py check
```

</details>

> [!NOTE]
> Slidewise is in early development and has only been tested on a MacBook Air (M4) with macOS 27. No mouse has been tried with it. [What has been verified](docs/TESTING.md) lists what works and what is still unchecked. Because it relies on private macOS frameworks, a system update can break it and it cannot be distributed on the Mac App Store.

## Credits

Slidewise includes no third-party code. [Brink](https://zerowing.in/brink/), [Subsurface](https://github.com/mrkai77/Subsurface), [Loop](https://github.com/mrkai77/Loop) and [BetterTouchTool](https://folivora.ai) were studied as references for the concept and the interface. The layout of contact data builds on what the macOS community has documented about `MultitouchSupport` over the years.

Released under the [MIT License](LICENSE).
