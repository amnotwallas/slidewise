//! Static checks that warn about zones competing with each other or with macOS.

use crate::geometry::Surface;
use crate::zone::{Gesture, Zone};

/// Native gestures the user has enabled, as reported by the host.
pub mod native {
    pub const SCROLL: u32 = 1 << 0;
    pub const NOTIFICATION_CENTER: u32 = 1 << 1;
    pub const THREE_FINGER_SWIPE: u32 = 1 << 2;
    pub const FOUR_FINGER_SWIPE: u32 = 1 << 3;
    pub const SECONDARY_CLICK: u32 = 1 << 4;
    pub const SMART_ZOOM: u32 = 1 << 5;
    pub const LOOK_UP: u32 = 1 << 6;
    pub const TAP_TO_CLICK: u32 = 1 << 7;
}

#[repr(u8)]
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum IssueKind {
    /// Two zones answer to the same gesture in the same place.
    Overlap = 0,
    /// A tap waits for a possible double tap in an overlapping zone.
    DelayedTap = 1,
    /// Tap and click zones overlap while tap-to-click is on.
    TapHidesClick = 2,
    /// The zone is too small to hit reliably.
    TooSmall = 3,
    /// A one-finger slide covers space normally used to move the pointer.
    CoversPointerArea = 4,
    /// The gesture competes with an enabled native gesture.
    NativeScroll = 5,
    NativeNotificationCenter = 6,
    NativeSwipe = 7,
    NativeSecondaryClick = 8,
    NativeSmartZoom = 9,
    NativeLookUp = 10,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Issue {
    pub kind: IssueKind,
    pub zone: u32,
    /// The other zone involved, if any.
    pub other: Option<u32>,
}

pub const MIN_SIZE_MM: f32 = 5.0;
/// One-finger slides narrower than this fraction are considered edge strips.
pub const EDGE_FRACTION: f32 = 0.2;

pub fn validate(zones: &[Zone], native_gestures: u32, surface: Surface) -> Vec<Issue> {
    let mut issues = Vec::new();
    for (index, zone) in zones.iter().enumerate() {
        check_alone(zone, native_gestures, surface, &mut issues);
        for other in &zones[index + 1..] {
            if let Some(kind) = pair_issue(zone, other, native_gestures) {
                issues.push(Issue {
                    kind,
                    zone: zone.id,
                    other: Some(other.id),
                });
            }
        }
    }
    issues
}

fn pair_issue(a: &Zone, b: &Zone, native_gestures: u32) -> Option<IssueKind> {
    let comparable =
        a.fingers == b.fingers && a.modifiers == b.modifiers && a.frame.overlaps(&b.frame);
    if !comparable {
        return None;
    }
    if same_trigger(a.gesture, b.gesture) {
        return Some(IssueKind::Overlap);
    }
    match (a.gesture, b.gesture) {
        (Gesture::Tap, Gesture::DoubleTap) | (Gesture::DoubleTap, Gesture::Tap) => {
            Some(IssueKind::DelayedTap)
        }
        (Gesture::Tap, Gesture::Click) | (Gesture::Click, Gesture::Tap)
            if native_gestures & native::TAP_TO_CLICK != 0 =>
        {
            Some(IssueKind::TapHidesClick)
        }
        _ => None,
    }
}

fn same_trigger(a: Gesture, b: Gesture) -> bool {
    a == b
        || (a.moves()
            && b.moves()
            && a.is_vertical() == b.is_vertical()
            && (a.is_slide() || b.is_slide()))
}

fn check_alone(zone: &Zone, native_gestures: u32, surface: Surface, issues: &mut Vec<Issue>) {
    let mut report = |kind| {
        issues.push(Issue {
            kind,
            zone: zone.id,
            other: None,
        })
    };
    let has = |flag| native_gestures & flag != 0;
    let frame = zone.frame;

    if frame.width * surface.width_mm < MIN_SIZE_MM || frame.height * surface.height_mm < MIN_SIZE_MM
    {
        report(IssueKind::TooSmall);
    }
    // Modifiers make a gesture deliberate, so it no longer competes.
    if zone.modifiers != 0 {
        return;
    }
    let horizontal = zone.gesture.moves() && !zone.gesture.is_vertical();
    match (zone.fingers, zone.gesture) {
        (1, g) if g.moves() && frame.width > EDGE_FRACTION && frame.height > EDGE_FRACTION => {
            report(IssueKind::CoversPointerArea)
        }
        (2, g) if g.moves() => {
            if has(native::SCROLL) {
                report(IssueKind::NativeScroll);
            }
            let at_right_edge = frame.x + frame.width > 0.95;
            if horizontal && at_right_edge && has(native::NOTIFICATION_CENTER) {
                report(IssueKind::NativeNotificationCenter);
            }
        }
        (3, g) if g.moves() && has(native::THREE_FINGER_SWIPE) => report(IssueKind::NativeSwipe),
        (4, g) if g.moves() && has(native::FOUR_FINGER_SWIPE) => report(IssueKind::NativeSwipe),
        (2, Gesture::Tap | Gesture::Click) if has(native::SECONDARY_CLICK) => {
            report(IssueKind::NativeSecondaryClick)
        }
        (2, Gesture::DoubleTap) if has(native::SMART_ZOOM) => report(IssueKind::NativeSmartZoom),
        (3, Gesture::Tap) if has(native::LOOK_UP) => report(IssueKind::NativeLookUp),
        _ => {}
    }
}
