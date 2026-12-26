//! Whether a gesture has room to be made where its zone is.
//!
//! A zone only says where the fingers start: they may leave it while moving.
//! What ends a movement is the edge of the trackpad.

use crate::geometry::Surface;
use crate::recognizer::ACTIVATION_MM;
use crate::zone::Zone;

/// Travel a slide needs in a direction to be of use there.
pub const SLIDE_ROOM_MM: f32 = 10.0;
/// Narrowest strip of a zone that a finger can be asked to start in.
pub const START_BAND_MM: f32 = 3.0;

#[repr(u8)]
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Room {
    /// Movement in every direction of the gesture can start anywhere or in
    /// most of the zone.
    Fits = 0,
    /// A swipe that only works from less than half of the zone.
    Narrow = 1,
    /// A slide with no room to go up or left.
    OnlyForward = 2,
    /// A slide with no room to go down or right.
    OnlyBackward = 3,
    None = 4,
}

/// The travel a movement needs, in millimeters. Zero for gestures that do not move.
pub fn travel_mm(zone: &Zone, surface: Surface) -> f32 {
    if !zone.gesture.moves() {
        return 0.0;
    }
    let step = zone.step * extent(zone, surface);
    if zone.gesture.is_slide() {
        (ACTIVATION_MM + step).max(SLIDE_ROOM_MM)
    } else {
        step.max(ACTIVATION_MM)
    }
}

pub fn room(zone: &Zone, surface: Surface) -> Room {
    use crate::zone::Gesture::*;

    let travel = travel_mm(zone, surface);
    if travel == 0.0 {
        return Room::Fits;
    }
    let total = extent(zone, surface);
    let (near, length) = if zone.gesture.is_vertical() {
        (zone.frame.y * total, zone.frame.height * total)
    } else {
        (zone.frame.x * total, zone.frame.width * total)
    };
    // How much of the zone a movement can start in, towards each end.
    let forward = (total - travel - near).min(length);
    let backward = (near + length - travel).min(length);
    let usable = |band: f32| band >= START_BAND_MM.min(length) && band > 0.0;

    match zone.gesture {
        SlideVertical | SlideHorizontal => match (usable(forward), usable(backward)) {
            (true, true) => Room::Fits,
            (true, false) => Room::OnlyForward,
            (false, true) => Room::OnlyBackward,
            (false, false) => Room::None,
        },
        SwipeDown | SwipeRight => swipe(forward, usable(forward), length),
        _ => swipe(backward, usable(backward), length),
    }
}

fn swipe(band: f32, is_usable: bool, length: f32) -> Room {
    if !is_usable {
        Room::None
    } else if band < length / 2.0 {
        Room::Narrow
    } else {
        Room::Fits
    }
}

fn extent(zone: &Zone, surface: Surface) -> f32 {
    if zone.gesture.is_vertical() {
        surface.height_mm
    } else {
        surface.width_mm
    }
}
