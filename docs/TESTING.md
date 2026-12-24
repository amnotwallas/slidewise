# What has been verified

Checked on December 24, 2026 with a MacBook Air (M4) and macOS 27.0.1. Update this file when something changes.

## Verified

| What | How |
| --- | --- |
| Gesture recognition, cancellation and conflicts | 46 Rust tests with synthetic sequences, including random ones |
| Configuration, profiles, undo and the C interface | Swift tests |
| Holding and releasing the pointer, rewriting clicks | Swift tests that call the event handler directly, without a real tap |
| Real contacts reach the packaged app | Log of the running app |
| Volume and brightness change and return to the exact value | Direct calls on the Mac |
| Drawing, selecting, moving, resizing, aligning and undoing in the editor, in whole millimeters | Mouse events sent to the view inside a test process |
| Appearance in light, dark, English and Spanish | Views rendered to images |
| All 181 strings are translated | `scripts/strings.py check` |

## Not verified yet

These need fingers on the trackpad, and most of them the Accessibility permission. Follow the log while testing:

```sh
log stream --level debug --predicate 'subsystem == "dev.slidewise.Slidewise"'
```

- [x] Left edge changes the brightness and right edge the volume (without the permission)
- [x] With the permission, the volume shows the notice of macOS
- [ ] The brightness does too, and both move in fine steps without a repeated sound
- [ ] The cursor stays still during a slide and moves normally right after it
- [ ] Top edge switches tabs in Safari
- [ ] Bottom zones, once enabled, produce left and right clicks, both pressing and with Tap to Click
- [x] Double tap
- [ ] Tap, long press and swipes
- [ ] Slides with two fingers do not scroll the content
- [ ] Haptic feedback is felt
- [x] Next track, with Spotify
- [ ] The other media keys, shortcuts and window placement
- [ ] The permission survives a rebuild signed with the local certificate
- [ ] Two-finger scroll, zoom, Mission Control, spaces and Notification Center still work
- [ ] Normal use for a day without accidental gestures
- [ ] Gestures keep working after sleep
- [ ] Revoking the permission while the app runs leaves the pointer and keyboard working
- [ ] The editor with VoiceOver

## Measurements

Release build. CPU is the processor time of the process divided by the elapsed time, where 100 % is one core.

| Situation | CPU | Memory footprint |
| --- | --- | --- |
| Editor open, not in use, 20 s | 0.05 % | 50 MB |
| In the background, 25 s | 0.12 % | 13 MB |
| In the background, 20 s | 0.55 % | 13 MB |
| Synthetic slides at 125 Hz, without performing actions, 25 s | 0.28 % | Not measured |

The Mac was in use during the background measurements, so they include an unknown amount of real touches. The process had no open network connections.

Handling a frame took 35 µs on average. The slowest took 31 ms: in a separate process that had just started.
