use slidewise_engine::{Gesture, Rect, Room, Surface, Zone, room};

const SURFACE: Surface = Surface { width_mm: 120.0, height_mm: 75.0 };

fn zone(mm: (f32, f32, f32, f32), gesture: Gesture, step: f32) -> Zone {
    let frame = Rect {
        x: mm.0 / SURFACE.width_mm,
        y: mm.1 / SURFACE.height_mm,
        width: mm.2 / SURFACE.width_mm,
        height: mm.3 / SURFACE.height_mm,
    };
    Zone { id: 0, frame, gesture, fingers: 1, modifiers: 0, step }
}

#[test]
fn a_strip_along_the_top_has_room_downwards_only() {
    let strip = (10.0, 0.0, 100.0, 9.0);
    assert_eq!(room(&zone(strip, Gesture::SwipeDown, 0.1), SURFACE), Room::Fits);
    assert_eq!(room(&zone(strip, Gesture::SwipeUp, 0.1), SURFACE), Room::None);
    assert_eq!(room(&zone(strip, Gesture::SlideVertical, 0.0125), SURFACE), Room::OnlyForward);
    assert_eq!(room(&zone(strip, Gesture::SlideHorizontal, 0.0125), SURFACE), Room::Fits);
    assert_eq!(room(&zone(strip, Gesture::DoubleTap, 0.1), SURFACE), Room::Fits);
}

#[test]
fn a_swipe_that_must_start_far_from_an_edge_is_narrow() {
    let by_the_edge = (102.0, 10.0, 18.0, 40.0);
    assert_eq!(room(&zone(by_the_edge, Gesture::SwipeRight, 0.1), SURFACE), Room::Narrow);
    assert_eq!(room(&zone(by_the_edge, Gesture::SwipeLeft, 0.1), SURFACE), Room::Fits);
    // Less travel makes room for it.
    assert_eq!(room(&zone(by_the_edge, Gesture::SwipeRight, 0.05), SURFACE), Room::Fits);
}

#[test]
fn a_long_slider_fits_along_its_edge() {
    let edge = (114.0, 10.0, 6.0, 55.0);
    assert_eq!(room(&zone(edge, Gesture::SlideVertical, 0.0125), SURFACE), Room::Fits);
    assert_eq!(room(&zone(edge, Gesture::SwipeRight, 0.1), SURFACE), Room::None);
    let bottom = (10.0, 66.0, 60.0, 9.0);
    assert_eq!(room(&zone(bottom, Gesture::SlideVertical, 0.0125), SURFACE), Room::OnlyBackward);
}
