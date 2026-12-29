# What has been verified

Checked on December 25, 2026 with a MacBook Air (M4) and macOS 27. Update this file when something changes.

## Verified by automated tests

| What | How |
| --- | --- |
| Gesture recognition, directions, cancellation, conflicts and the room each gesture has | 57 Rust tests with synthetic sequences, including random ones |
| Configuration, migration from version 1, profiles, undo, placing zones, selecting and cancelling in the radial menu, and the C interface | 76 Swift tests |
| Several trackpads: starting each once, connecting, disconnecting, sizes and separate gestures | 19 Swift tests, 11 of them with a stand-in for the private framework |
| Holding and releasing the pointer, rewriting clicks | Swift tests that call the event handler directly, without a real tap |
| All 244 strings are translated | `scripts/strings.py check` |
| Appearance in light, dark, English and Spanish | Views rendered to images |

## Verified by hand

With the signed app, the Accessibility permission and fingers on the built-in trackpad:

- [x] A double tap plays or pauses once, and a swipe changes one track
- [x] Both edge sliders change the volume and the brightness without moving the pointer
- [x] Moving, tapping and scrolling in the center, and scrolling that starts in a zone, do nothing
- [x] Notification Center and Mission Control work as before
- [x] The radial menu opens with a gesture, stays whole in a corner of the screen, and closes with Escape or a click outside without running anything
- [x] Copy and paste from the radial menu reach the application in use, which keeps its focus
- [x] Next track and mute from the menu run once, and an application opens from it
- [x] Pause and resume
- [x] A profile with its own radial menu, and the Global one back after deleting it
- [x] Revoking the permission dims what needs it, and granting it again works without restarting
- [x] Settings and permission survive quitting and opening again, and a rebuild signed with the local certificate
- [x] Gestures keep working after sleep
- [x] Typing with the palms resting does not trigger actions
- [x] Dragging from the tray and editing zones

## Not verified yet

Follow the log while testing:

```sh
log stream --level debug --predicate 'subsystem == "dev.slidewise.Slidewise"'
```

- [ ] Gestures on a Magic Trackpad, also after disconnecting and connecting it
- [ ] A Magic Mouse does not run gestures. None has been tried
- [ ] The radial menu with a mouse button. No mouse has been tried
- [ ] The radial menu with a keyboard shortcut
- [ ] More than one display
- [ ] The brightness notice of macOS, and fine steps without a repeated sound
- [ ] Top edge switches tabs in Safari
- [ ] Bottom zones, once enabled, produce left and right clicks, both pressing and with Tap to Click
- [ ] Tap, long press and swipes up and down
- [ ] Slides with two fingers do not scroll the content
- [ ] Haptic feedback is felt
- [ ] Previous track from the radial menu, shortcuts and window placement
- [ ] Gestures keep working after the app restarts itself on closing the editor
- [ ] Zoom and switching spaces still work
- [ ] Normal use for a day without accidental gestures
- [ ] The editor with VoiceOver

## Measurements

Release builds. CPU is the processor time of the process divided by the elapsed time, where 100 % is one core.

### 0.2.0 against 0.1.0

Both measured on December 25, 2026, each in a separate copy with the same settings and gestures paused, so no touches are included:

| | 0.1.0 | 0.2.0 |
| --- | --- | --- |
| In the background, 30 s | 0.003 %, 12.0 to 12.2 MB | 0.003 %, 12.2 to 12.3 MB |
| In the background with the radial menu ready | No menu | 0.005 %, 19 MB |
| Editor window on screen, median of 10 launches | 338 ms | 372 ms |
| Memory with the editor open | 71 MB | 76 MB |
| Engine, per frame | 20 ns | 22 ns |
| App | 2.1 MB | 2.7 MB |
| Download | 1.3 MB | 1.6 MB |

The radial menu was timed in a test process: building it on every opening took about 35 ms, and 74 ms the first time; showing the one kept takes 4 to 9 ms. Its CPU while open and still went from 0.42 % to 0.005 %.

### While in use, on 0.1.0

| Situation | CPU | Memory footprint |
| --- | --- | --- |
| In the background, 25 s | 0.12 % | 13 MB |
| In the background, 20 s | 0.55 % | 13 MB |
| Synthetic slides at 125 Hz, without performing actions, 25 s | 0.28 % | Not measured |

The Mac was in use during the background measurements, so they include an unknown amount of real touches. The process had no open network connections.

### Editor, on 0.1.0

Before and after the improvements of December 24, 2026, in a separate copy of the app with simulated input every 8 ms. Two runs of 6 s each, except drawing, with one:

| Situation | CPU before | CPU after | Memory before | Memory after |
| --- | --- | --- | --- | --- |
| Whole editor, moving the selected zone | 70 %, 70 % | 29 %, 31 % | 124 MB | 71 MB |
| Whole editor, test mode with one finger | 27 %, 23 % | 15 %, 15 % | 62 MB | 61 MB |
| Canvas only, drawing a zone | 32 % | 23 % | 88 MB | 33 MB |

The model was changed directly to move the zone, so handling the pointer is not included. In the same 6 s, about 176 positions were shown before and 350 after.

macOS does not take back the memory of a closed editor, so the app restarts once it is closed and the Mac has had no input for 3 s, checked every 30 s. In a separate copy without the Accessibility permission and with gestures paused, memory went from 62 MB to 12 MB, and the new process was ready 0.2 s after the old one stopped. With the permission and gestures active, it went from 60 MB to 13 MB.

### Frames

Handling a frame in the app took 35 µs on average. The slowest took 31 ms, in a process that had just started.
