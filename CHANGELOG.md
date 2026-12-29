# Changelog

## Unreleased

### Fixed

- Gestures work on every connected trackpad, such as a Magic Trackpad next to the built-in one, and on those that connect after Slidewise starts.

## 0.2.0 - December 25, 2026

### Added

- A zone can hold several gestures, each with its own action, fingers, modifiers and sensitivity.
- **Media Controls**, an optional set for one zone: slide vertically for the volume, swipe for the next or previous track, and double tap to play or pause.
- A **radial menu** around the pointer with 4 to 8 shortcuts: applications, copy and paste, media, keyboard shortcuts, windows and clicks. It opens with a gesture, a keyboard shortcut or a mouse button, and can differ per application.
- **Copy** and **Paste** actions.
- A tray under the trackpad with the shapes of a zone and every action, to drag or to click. Dropping or drawing a shape asks what it does next to it.
- The editor draws the movement of the selected gesture, lists apart the gestures that are tight or do not fit where the zone is, and warns about them.
- A warning before using an imported profile, which can run actions from any part of it.

### Changed

- Settings move to a new format when 0.2.0 first opens them. The previous file is kept as `configuration.v1-backup.json`. Version 0.1.0 cannot read the new one.
- Zones that are off are marked as such.

### Fixed

- Swipes are told apart from pointer movement and from slides nearby.

### Known limits

- The radial menu has not been tried with a mouse or on more than one display.
- Compared with 0.1.0, the editor takes about 35 ms longer to open and uses about 5 MB more while open.
- With something that can open it, the radial menu is prepared in advance, which takes about 7 MB of memory in the background.

## 0.1.0

First release.
