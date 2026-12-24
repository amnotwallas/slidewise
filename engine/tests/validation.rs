use slidewise_engine::{Gesture, IssueKind, Rect, Surface, Zone, native, validate};

const SURFACE: Surface = Surface { width_mm: 121.94, height_mm: 74.08 };
const ALL: u32 = u32::MAX;

fn rect(x: f32, y: f32, width: f32, height: f32) -> Rect {
    Rect { x, y, width, height }
}

fn zone(id: u32, frame: Rect, gesture: Gesture, fingers: u8) -> Zone {
    Zone { id, frame, gesture, fingers, modifiers: 0, step: 0.1 }
}

fn kinds(zones: &[Zone], native: u32) -> Vec<IssueKind> {
    validate(zones, native, SURFACE).iter().map(|i| i.kind).collect()
}

#[test]
fn the_default_layout_has_no_issues() {
    let zones = [
        zone(1, rect(0.0, 0.12, 0.08, 0.7), Gesture::SlideVertical, 1),
        zone(2, rect(0.92, 0.12, 0.08, 0.7), Gesture::SlideVertical, 1),
        zone(3, rect(0.1, 0.0, 0.8, 0.1), Gesture::SlideHorizontal, 1),
        zone(4, rect(0.0, 0.84, 0.5, 0.16), Gesture::Click, 1),
        zone(5, rect(0.5, 0.84, 0.5, 0.16), Gesture::Click, 1),
    ];
    assert!(validate(&zones, ALL, SURFACE).is_empty());
}

#[test]
fn overlapping_equal_gestures_are_reported_with_both_zones() {
    let zones = [
        zone(1, rect(0.0, 0.0, 0.3, 0.3), Gesture::Tap, 1),
        zone(2, rect(0.2, 0.2, 0.3, 0.3), Gesture::Tap, 1),
    ];
    let issues = validate(&zones, 0, SURFACE);
    assert_eq!(issues.len(), 1);
    assert_eq!(issues[0].kind, IssueKind::Overlap);
    assert_eq!((issues[0].zone, issues[0].other), (1, Some(2)));
}

#[test]
fn zones_that_can_be_told_apart_do_not_conflict() {
    let area = rect(0.0, 0.0, 0.15, 0.5);
    let base = zone(1, area, Gesture::SlideVertical, 1);
    let mut with_modifier = base;
    with_modifier.modifiers = 8;
    for other in [
        zone(2, area, Gesture::SlideHorizontal, 1),
        zone(2, area, Gesture::LongPress, 1),
        zone(2, rect(0.15, 0.0, 0.15, 0.5), Gesture::SlideVertical, 1),
        with_modifier,
    ] {
        assert!(kinds(&[base, other], 0).is_empty(), "{other:?}");
    }
}

#[test]
fn slides_conflict_with_swipes_on_the_same_axis_only() {
    let area = rect(0.0, 0.0, 0.15, 0.5);
    let slide = zone(1, area, Gesture::SlideVertical, 1);
    let up = zone(2, area, Gesture::SwipeUp, 1);
    let down = zone(3, area, Gesture::SwipeDown, 1);
    assert_eq!(kinds(&[slide, up], 0), [IssueKind::Overlap]);
    assert!(kinds(&[up, down], 0).is_empty());
    assert!(kinds(&[slide, zone(4, area, Gesture::SwipeLeft, 1)], 0).is_empty());
}

#[test]
fn tap_interactions_are_explained() {
    let area = rect(0.4, 0.4, 0.2, 0.2);
    let tap = zone(1, area, Gesture::Tap, 1);
    let double = zone(2, area, Gesture::DoubleTap, 1);
    let click = zone(3, area, Gesture::Click, 1);
    assert_eq!(kinds(&[tap, double], 0), [IssueKind::DelayedTap]);
    assert_eq!(kinds(&[tap, click], native::TAP_TO_CLICK), [IssueKind::TapHidesClick]);
    assert!(kinds(&[tap, click], 0).is_empty());
}

#[test]
fn native_conflicts_depend_on_enabled_gestures() {
    let area = rect(0.6, 0.0, 0.4, 0.4);
    let cases = [
        (2, Gesture::SlideVertical, native::SCROLL, IssueKind::NativeScroll),
        (2, Gesture::SwipeLeft, native::NOTIFICATION_CENTER, IssueKind::NativeNotificationCenter),
        (3, Gesture::SwipeUp, native::THREE_FINGER_SWIPE, IssueKind::NativeSwipe),
        (4, Gesture::SlideHorizontal, native::FOUR_FINGER_SWIPE, IssueKind::NativeSwipe),
        (2, Gesture::Tap, native::SECONDARY_CLICK, IssueKind::NativeSecondaryClick),
        (2, Gesture::DoubleTap, native::SMART_ZOOM, IssueKind::NativeSmartZoom),
        (3, Gesture::Tap, native::LOOK_UP, IssueKind::NativeLookUp),
    ];
    for (fingers, gesture, flag, expected) in cases {
        let mut z = zone(1, area, gesture, fingers);
        assert_eq!(kinds(&[z], flag), [expected]);
        assert!(kinds(&[z], 0).is_empty());
        z.modifiers = 1;
        assert!(kinds(&[z], ALL).is_empty(), "modifiers avoid the conflict");
    }
}

#[test]
fn risky_sizes_are_reported() {
    let tiny = zone(1, rect(0.5, 0.5, 0.02, 0.5), Gesture::Tap, 1);
    assert_eq!(kinds(&[tiny], 0), [IssueKind::TooSmall]);
    let center = zone(1, rect(0.2, 0.2, 0.6, 0.6), Gesture::SlideVertical, 1);
    assert_eq!(kinds(&[center], 0), [IssueKind::CoversPointerArea]);
}
