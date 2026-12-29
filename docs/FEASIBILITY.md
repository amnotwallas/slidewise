# Feasibility of the system APIs

Checked on December 24, 2026 with a MacBook Air (M4, `Mac16,12`) and macOS 27.0.1 (26A434).

## Contacts: `MultitouchSupport` (private)

`prototypes/contact-probe` loads the framework at runtime, prints what it finds and records contacts for a few seconds.

```sh
clang -O2 -Wall -framework CoreFoundation prototypes/contact-probe/probe.c -o probe && ./probe 10
```

| Question | Result |
| --- | --- |
| Are the functions available? | All nine that were looked up |
| Is the trackpad found? | Yes: built-in, family 110, 121.94 × 74.08 mm, 26 × 18 sensors |
| Do real contacts arrive? | Yes: 81 frames from one finger |
| Is the 96-byte contact layout right? | Position, state, size and axes had plausible values |
| How often do frames arrive? | Every 8 ms (125 Hz) while touching |
| Are there frames at rest? | No, so polling is not needed |
| Is a permission needed? | No. The packaged app also received contacts without any |

The observed states of a touch were 1, 3, 4, 5, 6 and 7. The app treats 3 and 4 as touching. Positions have their origin at the bottom left.

Only one finger was observed. Several fingers at once, other Macs and other versions of macOS have not been checked.

On December 28, 2026, with a Magic Trackpad connected by Bluetooth, the framework listed both trackpads and started both, the external one with 156 × 110.4 mm. It makes a new object for each device every time they are listed, so the app tells them apart by their IOKit service. Contacts from it have not been checked.

## Pointer and clicks: `CGEventTap` (public)

An active tap needs the Accessibility permission. The documentation does not say whether withholding `mouseMoved` also stops the cursor, so the app moves it back to where the slide started as well. The brief suppression that follows such a move ends by itself, which means that the cursor is released even if the app quits. **This has not been checked with a finger yet.**

System gestures with three or more fingers are handled before a session event tap and cannot be replaced.

## Volume and brightness

- Volume uses CoreAudio (public). Changing it one step and back gave the exact values expected.
- Brightness uses `DisplayServices` (private, looked up at runtime). Same result. Media keys are the fallback.
- Neither needs a permission.
- macOS shows its notice only for its own keys. The private `OSDManager` can request one, but the service that draws it, `com.apple.SystemBanner`, appears to be reserved for processes with an Apple entitlement: requests for volume and brightness opened no window. With the Accessibility permission the app therefore presses the volume and brightness keys with Shift and Option, a quarter of a normal step. **This has not been checked in the running app yet.**

## Tools

Everything builds with the Command Line Tools. They do not include `xcstringstool`, so `scripts/strings.py` compiles the String Catalog.
