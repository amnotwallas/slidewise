# Slidewise

![A pencil drawing of a trackpad on grid paper. A finger slides up a yellow zone on its right edge, next to notes that read draw, choose, slide and a card showing the volume at 75%.](assets/banner.jpg)

Turn the edges of your Mac trackpad into controls.
Slide along an edge to change the volume or the brightness, double-tap a corner to skip a song, or draw your own zones and decide what they do.

**Draw a zone → Choose an action → Slide**

<p align="center">
  <img src="https://img.shields.io/badge/Swift-6-F05138?style=flat-square&logo=swift&logoColor=white" alt="Swift 6" />
  <img src="https://img.shields.io/badge/SwiftUI_+_AppKit-native-0A84FF?style=flat-square&logo=apple&logoColor=white" alt="Native SwiftUI and AppKit" />
  <img src="https://img.shields.io/badge/Rust-engine-2F3140?style=flat-square&logo=rust&logoColor=white" alt="Rust engine" />
  <img src="https://img.shields.io/badge/macOS-14+-2F3140?style=flat-square&logo=apple&logoColor=white" alt="macOS 14 or later" />
  <img src="https://img.shields.io/badge/License-MIT-F2AE0C?style=flat-square" alt="MIT license" />
</p>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="assets/editor-dark.png">
  <img src="assets/editor-light.png" alt="The Slidewise editor: profiles on the left, a trackpad drawn to scale in the center, with zones for brightness, volume, music, tabs, an application, a screenshot and window placement, and the settings of the selected zone on the right.">
</picture>

<p align="center"><sub>An example layout. Every zone can be moved, resized and given another gesture or action.</sub></p>

## The project in one minute

| | |
| --- | --- |
| **What it is** | A native macOS menu bar app with a visual editor for trackpad gestures |
| **The problem** | macOS does not let you assign your own actions to areas of the trackpad, and offers no public API to read touches outside an app's own windows |
| **The solution** | A gesture engine in Rust connected to a Swift app, designed so that normal pointer and keyboard use always comes first |
| **Footprint** | A 2 MB app that used 13 MB of memory in the background, with no third-party dependencies |
| **Privacy** | No account, no telemetry and no network access |
| **Quality** | 83 automated tests, English and Spanish, light and dark appearance |

## Engineering highlights

- **Two languages, one small boundary.** Rust recognizes the gestures and Swift handles the system and the interface. They meet in a minimal C interface, so the engine can be tested without a trackpad, including with random touch sequences.
- **It stays out of the way.** Slidewise listens to pointer events only while a touch may need it. If the engine fails, the failure is contained and every event passes through unchanged.
- **Careful use of undocumented APIs.** Touches come from a private framework, so it was [studied with a prototype](docs/FEASIBILITY.md) first. Its functions are looked up at runtime, its data is validated, and the feature turns itself off if anything does not match.
- **An editor measured in millimeters.** The trackpad is drawn to scale, with an exact grid, alignment guides, keyboard control, undo and warnings about conflicts with macOS gestures.
- **A bug worth explaining.** Double taps failed only once the Accessibility permission was given. Slidewise was turning its own event listener off between the two taps, and mistook the notice from macOS for a failure that cancels the gesture. The fix tells both cases apart.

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

## Try it

There is no download yet. To build it you need an Apple silicon Mac with macOS 14 or later, the Xcode Command Line Tools (Swift 6) and Rust 1.85 or later:

```sh
scripts/build-app.sh
open dist/Slidewise.app
```

The left edge changes the brightness, the right edge the volume and the top edge switches tabs. The center is left to macOS.

<details>
<summary>What can a zone do?</summary>

- **Gestures:** slides, swipes, taps, double taps, long presses and clicks, with one to four fingers and optional modifier keys.
- **Actions:** volume, brightness, media keys, tabs, keyboard shortcuts, clicks, opening applications and placing windows.
- **Profiles:** a Global one, plus others that replace it while an application is active. They can be exported and imported.
- **Test mode:** shows your fingers and the recognized gestures without performing any action.

In the editor, drag on an empty area to draw a zone. Arrow keys move the selected zone 1 mm, or 5 mm with Shift, and resize it with Option. While dragging, Command ignores the grid and Shift keeps one direction.

</details>

<details>
<summary>Why does it ask for the Accessibility permission?</summary>

Volume, brightness and opening applications work without it. It is needed to press media keys and shortcuts, click, arrange windows, hold the pointer still during a slide, and let macOS show its own volume and brightness notice.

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
> Slidewise is in early development and has only been tested on a MacBook Air (M4) with macOS 27. [What has been verified](docs/TESTING.md) lists what works and what is still unchecked. Because it relies on private macOS frameworks, a system update can break it and it cannot be distributed on the Mac App Store.

## Credits

Slidewise includes no third-party code. [Brink](https://zerowing.in/brink/), [Subsurface](https://github.com/mrkai77/Subsurface), [Loop](https://github.com/mrkai77/Loop) and [BetterTouchTool](https://folivora.ai) were studied as references for the concept and the interface. The layout of contact data builds on what the macOS community has documented about `MultitouchSupport` over the years.

Released under the [MIT License](LICENSE).
