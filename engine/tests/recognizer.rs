//! Synthetic contact sequences at the 125 Hz rate measured on real hardware.

use slidewise_engine::{
    ButtonDecision, Contact, Event, Gesture, Output, Point, Recognizer, Rect, Surface, Zone,
};

const SURFACE: Surface = Surface { width_mm: 121.94, height_mm: 74.08 };
const FRAME: f64 = 0.008;
const COMMAND: u32 = 8;

const LEFT: Rect = Rect { x: 0.0, y: 0.1, width: 0.08, height: 0.75 };
const TOP: Rect = Rect { x: 0.1, y: 0.0, width: 0.8, height: 0.1 };
const PAD: Rect = Rect { x: 0.4, y: 0.4, width: 0.2, height: 0.2 };

fn zone(id: u32, frame: Rect, gesture: Gesture) -> Zone {
    Zone { id, frame, gesture, fingers: 1, modifiers: 0, step: 0.05 }
}

/// Drives a recognizer with simulated fingers and collects its events.
struct Sim {
    engine: Recognizer,
    time: f64,
    fingers: Vec<Contact>,
    modifiers: u32,
    suppressed: bool,
    events: Vec<Event>,
    last: Output,
}

impl Sim {
    fn new(zones: &[Zone]) -> Self {
        let mut engine = Recognizer::new(SURFACE);
        engine.set_zones(zones.to_vec());
        Self {
            engine,
            time: 100.0,
            fingers: vec![],
            modifiers: 0,
            suppressed: false,
            events: vec![],
            last: Output::default(),
        }
    }

    fn send(&mut self) {
        self.time += FRAME;
        let out = self
            .engine
            .frame(self.time, &self.fingers, self.modifiers, self.suppressed);
        self.keep(out);
    }

    fn keep(&mut self, out: Output) {
        self.events.extend(&out.events);
        self.last = out;
    }

    fn down(&mut self, id: i32, x: f32, y: f32) {
        self.fingers.push(Contact { id, position: Point { x, y }, size_mm: 8.0 });
        self.send();
    }

    fn up(&mut self, id: i32) {
        self.fingers.retain(|f| f.id != id);
        self.send();
    }

    fn hold(&mut self, seconds: f64) {
        for _ in 0..(seconds / FRAME).round() as usize {
            self.send();
        }
    }

    /// Moves every finger by the same amount over `frames` frames.
    fn drag(&mut self, dx: f32, dy: f32, frames: usize) {
        for _ in 0..frames {
            for f in &mut self.fingers {
                f.position.x += dx / frames as f32;
                f.position.y += dy / frames as f32;
            }
            self.send();
        }
    }

    fn tap(&mut self, x: f32, y: f32) {
        self.down(1, x, y);
        self.hold(0.05);
        self.up(1);
    }

    /// Lets time pass without frames, honoring requested deadlines.
    fn wait(&mut self, seconds: f64) {
        let end = self.time + seconds;
        while let Some(deadline) = self.last.deadline.filter(|d| *d <= end) {
            self.time = self.time.max(deadline);
            let out = self.engine.tick(self.time);
            self.keep(out);
            assert_ne!(self.last.deadline, Some(deadline), "tick must consume its deadline");
        }
        self.time = end;
    }

    fn press(&mut self) -> ButtonDecision {
        self.time += 0.001;
        let (decision, out) = self.engine.button_down(self.time, self.modifiers);
        self.keep(out);
        decision
    }

    fn steps(&self) -> i32 {
        self.events
            .iter()
            .map(|e| if let Event::SlideStepped { steps, .. } = e { *steps } else { 0 })
            .sum()
    }

    fn triggered(&self) -> Vec<u32> {
        self.events
            .iter()
            .filter_map(|e| if let Event::Triggered { zone } = e { Some(*zone) } else { None })
            .collect()
    }
}

// MARK: Slides

#[test]
fn slide_up_steps_forward_and_captures_until_lift() {
    let mut s = Sim::new(&[zone(1, LEFT, Gesture::SlideVertical)]);
    s.down(1, 0.03, 0.8);
    assert!(s.last.armed && !s.last.capturing);
    s.drag(0.0, -0.5, 40);
    assert!(s.last.capturing);
    assert_eq!(s.events[0], Event::SlideBegan { zone: 1 });
    // 0.5 of travel minus activation, at 0.05 per step.
    assert!((8..=9).contains(&s.steps()), "{}", s.steps());
    s.up(1);
    assert_eq!(s.events.last(), Some(&Event::SlideEnded { zone: 1 }));
    assert!(!s.last.capturing && !s.last.armed);
}

#[test]
fn fast_slides_are_recognized() {
    // 0.5 of the height in 48 ms, about 770 mm/s.
    let mut s = Sim::new(&[zone(1, LEFT, Gesture::SlideVertical)]);
    s.down(1, 0.03, 0.8);
    s.drag(0.0, -0.5, 6);
    assert_eq!(s.events.first(), Some(&Event::SlideBegan { zone: 1 }));
    assert!(s.last.capturing);
}

#[test]
fn slide_down_steps_backward_and_right_steps_forward() {
    let mut s = Sim::new(&[
        zone(1, LEFT, Gesture::SlideVertical),
        zone(2, TOP, Gesture::SlideHorizontal),
    ]);
    s.down(1, 0.03, 0.2);
    s.drag(0.0, 0.5, 40);
    s.up(1);
    assert!(s.steps() < -7);
    s.events.clear();
    s.down(2, 0.2, 0.05);
    s.drag(0.5, 0.0, 40);
    assert!(s.steps() > 7);
}

#[test]
fn returning_to_the_origin_cancels_out() {
    let mut s = Sim::new(&[zone(1, LEFT, Gesture::SlideVertical)]);
    s.down(1, 0.03, 0.8);
    s.drag(0.0, -0.08, 10);
    s.events.clear();
    s.drag(0.0, -0.40, 40);
    s.drag(0.0, 0.40, 40);
    assert!(s.steps().abs() <= 1, "{}", s.steps());
}

#[test]
fn jitter_on_a_step_boundary_does_not_flutter() {
    let mut s = Sim::new(&[zone(1, LEFT, Gesture::SlideVertical)]);
    s.down(1, 0.03, 0.8);
    s.drag(0.0, -0.3, 30);
    s.events.clear();
    for _ in 0..50 {
        s.drag(0.0, 0.004, 1);
        s.drag(0.0, -0.004, 1);
    }
    let changes = s.events.len();
    assert!(changes <= 1, "{changes} changes");
}

#[test]
fn slide_must_start_inside_the_zone() {
    let mut s = Sim::new(&[zone(1, LEFT, Gesture::SlideVertical)]);
    s.down(1, 0.5, 0.8);
    s.drag(-0.47, 0.0, 30);
    s.drag(0.0, -0.5, 30);
    s.up(1);
    assert!(s.events.is_empty());
}

#[test]
fn the_center_is_never_armed_or_captured() {
    let mut s = Sim::new(&[
        zone(1, LEFT, Gesture::SlideVertical),
        zone(2, TOP, Gesture::SlideHorizontal),
    ]);
    s.down(1, 0.5, 0.5);
    assert!(!s.last.armed);
    s.drag(0.2, 0.2, 30);
    assert!(!s.last.armed && !s.last.capturing);
    assert_eq!(s.press(), ButtonDecision::Pass);
}

#[test]
fn movement_across_the_axis_or_diagonal_is_left_to_macos() {
    for (dx, dy) in [(0.4, 0.0), (0.2, -0.33)] {
        let mut s = Sim::new(&[zone(1, LEFT, Gesture::SlideVertical)]);
        s.down(1, 0.03, 0.8);
        s.drag(dx, dy, 30);
        s.drag(0.0, -0.3, 30);
        assert!(s.events.is_empty(), "{dx} {dy}");
        assert!(!s.last.capturing);
    }
}

#[test]
fn small_movement_does_not_activate() {
    let mut s = Sim::new(&[zone(1, LEFT, Gesture::SlideVertical)]);
    s.down(1, 0.03, 0.5);
    s.drag(0.0, -0.03, 60); // 2.2 mm
    s.up(1);
    assert!(s.events.is_empty());
}

#[test]
fn an_extra_finger_ends_the_slide_and_releases_the_pointer() {
    let mut s = Sim::new(&[zone(1, LEFT, Gesture::SlideVertical)]);
    s.down(1, 0.03, 0.8);
    s.drag(0.0, -0.3, 30);
    s.down(2, 0.5, 0.5);
    assert!(!s.last.capturing);
    assert_eq!(s.events.last(), Some(&Event::SlideEnded { zone: 1 }));
    s.events.clear();
    s.up(2);
    s.drag(0.0, -0.2, 30);
    assert!(s.events.is_empty(), "must stay ignored until every finger lifts");
}

#[test]
fn a_replaced_finger_ends_the_slide() {
    let mut s = Sim::new(&[zone(1, LEFT, Gesture::SlideVertical)]);
    s.down(1, 0.03, 0.8);
    s.drag(0.0, -0.3, 30);
    s.fingers[0].id = 9;
    s.send();
    assert_eq!(s.events.last(), Some(&Event::SlideEnded { zone: 1 }));
}

#[test]
fn two_finger_slides_need_both_fingers_in_the_zone() {
    let mut z = zone(1, TOP, Gesture::SlideHorizontal);
    z.fingers = 2;
    let mut s = Sim::new(&[z]);
    s.down(1, 0.3, 0.05);
    s.down(2, 0.4, 0.05);
    s.drag(0.4, 0.0, 30);
    assert!(s.steps() > 5);

    let mut s = Sim::new(&[z]);
    s.down(1, 0.3, 0.05);
    s.down(2, 0.4, 0.5);
    s.drag(0.4, 0.0, 30);
    assert!(s.events.is_empty());
}

#[test]
fn a_late_second_finger_rejects_the_session() {
    let mut z = zone(1, TOP, Gesture::SlideHorizontal);
    z.fingers = 2;
    let mut s = Sim::new(&[z]);
    s.down(1, 0.3, 0.05);
    s.hold(0.3);
    s.down(2, 0.4, 0.05);
    s.drag(0.4, 0.0, 30);
    assert!(s.events.is_empty());
}

#[test]
fn swipes_fire_once_in_their_direction() {
    let mut z = zone(1, TOP, Gesture::SwipeRight);
    z.step = 0.15;
    let mut s = Sim::new(&[z]);
    s.down(1, 0.2, 0.05);
    s.drag(0.1, 0.0, 10);
    assert!(s.triggered().is_empty(), "not far enough yet");
    s.drag(0.5, 0.0, 40);
    assert_eq!(s.triggered(), [1]);
    assert!(s.last.capturing);
    s.up(1);
    assert!(!s.last.capturing);

    let mut s = Sim::new(&[z]);
    s.down(1, 0.8, 0.05);
    s.drag(-0.5, 0.0, 40);
    assert!(s.events.is_empty());
}

// MARK: Taps and presses

#[test]
fn tap_fires_on_lift() {
    let mut s = Sim::new(&[zone(1, PAD, Gesture::Tap)]);
    s.down(1, 0.5, 0.5);
    s.hold(0.05);
    assert!(s.events.is_empty());
    s.up(1);
    assert_eq!(s.triggered(), [1]);
}

#[test]
fn long_or_moving_touches_are_not_taps() {
    let mut s = Sim::new(&[zone(1, PAD, Gesture::Tap)]);
    s.down(1, 0.5, 0.5);
    s.hold(0.4);
    s.up(1);
    s.down(2, 0.5, 0.5);
    s.drag(0.05, 0.0, 6);
    s.up(2);
    assert!(s.events.is_empty());
}

#[test]
fn double_tap_replaces_the_single_tap() {
    let zones = [zone(1, PAD, Gesture::Tap), zone(2, PAD, Gesture::DoubleTap)];
    let mut s = Sim::new(&zones);
    s.tap(0.5, 0.5);
    s.wait(0.1);
    s.tap(0.5, 0.5);
    s.wait(1.0);
    assert_eq!(s.triggered(), [2]);
}

#[test]
fn single_tap_fires_after_the_double_tap_window() {
    let zones = [zone(1, PAD, Gesture::Tap), zone(2, PAD, Gesture::DoubleTap)];
    let mut s = Sim::new(&zones);
    s.tap(0.5, 0.5);
    assert!(s.events.is_empty());
    s.wait(0.2);
    assert!(s.events.is_empty());
    s.wait(0.2);
    assert_eq!(s.triggered(), [1]);
}

#[test]
fn a_pending_tap_survives_an_unrelated_second_touch() {
    let zones = [zone(1, PAD, Gesture::Tap), zone(2, PAD, Gesture::DoubleTap)];
    let mut s = Sim::new(&zones);
    s.tap(0.5, 0.5);
    s.wait(0.1);
    s.down(2, 0.8, 0.8);
    s.drag(-0.3, 0.0, 30);
    s.up(2);
    assert_eq!(s.triggered(), [1]);
}

#[test]
fn two_finger_tap_tolerates_uneven_lift() {
    let mut z = zone(1, PAD, Gesture::Tap);
    z.fingers = 2;
    let mut s = Sim::new(&[z]);
    s.down(1, 0.45, 0.5);
    s.down(2, 0.55, 0.5);
    s.hold(0.05);
    s.up(1);
    s.hold(0.02);
    s.up(2);
    assert_eq!(s.triggered(), [1]);
}

#[test]
fn long_press_fires_once_and_suppresses_the_tap() {
    let zones = [zone(1, PAD, Gesture::Tap), zone(2, PAD, Gesture::LongPress)];
    let mut s = Sim::new(&zones);
    s.down(1, 0.5, 0.5);
    s.hold(0.8);
    s.up(1);
    assert_eq!(s.triggered(), [2]);
}

#[test]
fn long_press_does_not_depend_on_new_frames() {
    let mut s = Sim::new(&[zone(1, PAD, Gesture::LongPress)]);
    s.down(1, 0.5, 0.5);
    assert!(s.last.deadline.is_some());
    s.wait(0.6);
    assert_eq!(s.triggered(), [1]);
}

#[test]
fn moving_cancels_a_long_press() {
    let mut s = Sim::new(&[zone(1, PAD, Gesture::LongPress)]);
    s.down(1, 0.5, 0.5);
    s.drag(0.04, 0.0, 10);
    s.hold(0.8);
    assert!(s.events.is_empty());
}

// MARK: Buttons

#[test]
fn physical_click_uses_the_current_position() {
    let mut s = Sim::new(&[zone(1, PAD, Gesture::Click)]);
    s.down(1, 0.1, 0.5);
    assert!(!s.last.armed);
    s.drag(0.4, 0.0, 40);
    assert!(s.last.armed, "must arm after moving into a click zone");
    assert_eq!(s.press(), ButtonDecision::Trigger { zone: 1 });
    s.up(1);
    assert!(s.events.is_empty());
}

#[test]
fn click_outside_or_with_other_finger_count_passes() {
    let mut s = Sim::new(&[zone(1, PAD, Gesture::Click)]);
    s.down(1, 0.1, 0.9);
    assert_eq!(s.press(), ButtonDecision::Pass);
    s.up(1);
    s.down(2, 0.45, 0.5);
    s.down(3, 0.55, 0.5);
    assert_eq!(s.press(), ButtonDecision::Pass);
}

#[test]
fn tap_to_click_is_attributed_to_the_lifted_finger_once() {
    let mut s = Sim::new(&[zone(1, PAD, Gesture::Click)]);
    s.tap(0.5, 0.5);
    assert!(s.last.armed);
    assert_eq!(s.press(), ButtonDecision::Trigger { zone: 1 });
    assert_eq!(s.press(), ButtonDecision::Pass);

    s.tap(0.5, 0.5);
    s.wait(1.0);
    assert!(!s.last.armed);
    assert_eq!(s.press(), ButtonDecision::Pass);
}

#[test]
fn the_native_click_of_a_recognized_tap_is_swallowed_once() {
    let mut s = Sim::new(&[zone(1, PAD, Gesture::Tap)]);
    s.tap(0.5, 0.5);
    assert_eq!(s.press(), ButtonDecision::Swallow);
    assert_eq!(s.press(), ButtonDecision::Pass);
}

#[test]
fn pressing_cancels_taps_and_long_presses() {
    let zones = [zone(1, PAD, Gesture::Tap), zone(2, PAD, Gesture::LongPress)];
    let mut s = Sim::new(&zones);
    s.down(1, 0.5, 0.5);
    assert_eq!(s.press(), ButtonDecision::Pass);
    s.hold(0.1);
    s.up(1);
    s.down(1, 0.5, 0.5);
    s.press();
    s.hold(0.8);
    s.up(1);
    assert!(s.events.is_empty());
}

#[test]
fn pressing_during_a_slide_ends_it_and_passes() {
    let mut s = Sim::new(&[zone(1, LEFT, Gesture::SlideVertical)]);
    s.down(1, 0.03, 0.8);
    s.drag(0.0, -0.3, 30);
    assert_eq!(s.press(), ButtonDecision::Pass);
    assert!(!s.last.capturing);
    assert_eq!(s.events.last(), Some(&Event::SlideEnded { zone: 1 }));
}

// MARK: Resolution, rejection and robustness

#[test]
fn the_smallest_zone_wins() {
    let whole = Rect { x: 0.0, y: 0.0, width: 1.0, height: 1.0 };
    let mut s = Sim::new(&[zone(1, whole, Gesture::Tap), zone(2, PAD, Gesture::Tap)]);
    s.tap(0.5, 0.5);
    s.tap(0.1, 0.1);
    assert_eq!(s.triggered(), [2, 1]);
}

#[test]
fn modifiers_must_match_exactly() {
    let mut z = zone(1, PAD, Gesture::Tap);
    z.modifiers = COMMAND;
    let mut s = Sim::new(&[z]);
    s.tap(0.5, 0.5);
    assert!(s.events.is_empty());
    s.modifiers = COMMAND | 1;
    s.tap(0.5, 0.5);
    assert!(s.events.is_empty());
    s.modifiers = COMMAND;
    s.tap(0.5, 0.5);
    assert_eq!(s.triggered(), [1]);
}

#[test]
fn palms_and_typing_are_rejected() {
    let mut s = Sim::new(&[zone(1, LEFT, Gesture::SlideVertical)]);
    s.suppressed = true;
    s.down(1, 0.03, 0.8);
    s.suppressed = false;
    s.drag(0.0, -0.4, 30);
    s.up(1);
    s.fingers.push(Contact { id: 2, position: Point { x: 0.03, y: 0.8 }, size_mm: 30.0 });
    s.send();
    s.drag(0.0, -0.4, 30);
    s.up(2);
    assert!(s.events.is_empty());
}

#[test]
fn duplicated_and_reordered_frames_are_ignored() {
    let mut s = Sim::new(&[zone(1, LEFT, Gesture::SlideVertical)]);
    s.down(1, 0.03, 0.8);
    s.drag(0.0, -0.3, 30);
    let steps = s.steps();
    let old = [Contact { id: 1, position: Point { x: 0.03, y: 0.1 }, size_mm: 8.0 }];
    for time in [s.time, s.time - 0.01, f64::NAN] {
        assert!(s.engine.frame(time, &old, 0, false).events.is_empty());
    }
    s.send();
    assert_eq!(s.steps(), steps);
}

#[test]
fn a_lost_lift_does_not_leave_the_pointer_captured() {
    let mut s = Sim::new(&[zone(1, LEFT, Gesture::SlideVertical)]);
    s.down(1, 0.03, 0.8);
    s.drag(0.0, -0.3, 30);
    s.time += 5.0;
    s.fingers.clear();
    s.down(7, 0.5, 0.5);
    assert!(!s.last.capturing);
    assert_eq!(s.events.last(), Some(&Event::SlideEnded { zone: 1 }));
}

#[test]
fn changing_zones_cancels_and_waits_for_a_new_touch() {
    let zones = [zone(1, LEFT, Gesture::SlideVertical)];
    let mut s = Sim::new(&zones);
    s.down(1, 0.03, 0.8);
    s.drag(0.0, -0.3, 30);
    let out = s.engine.set_zones(zones.to_vec());
    assert_eq!(out.events, [Event::SlideEnded { zone: 1 }]);
    assert!(!out.capturing);
    s.events.clear();
    s.drag(0.0, -0.3, 30);
    assert!(s.events.is_empty());
}

/// Random input must never panic, leave the pointer captured without fingers,
/// or produce unbalanced slides.
#[test]
fn random_sequences_keep_the_invariants() {
    let gestures: Vec<Gesture> = (0..10).filter_map(Gesture::from_raw).collect();
    let mut seed = 0x9E37_79B9_7F4A_7C15u64;
    let mut next = |limit: u64| {
        seed ^= seed << 13;
        seed ^= seed >> 7;
        seed ^= seed << 17;
        seed % limit
    };
    for _ in 0..300 {
        let zones: Vec<Zone> = (0..6)
            .map(|id| Zone {
                id,
                frame: Rect {
                    x: next(80) as f32 / 100.0,
                    y: next(80) as f32 / 100.0,
                    width: next(60) as f32 / 100.0,
                    height: next(60) as f32 / 100.0,
                },
                gesture: gestures[next(10) as usize],
                fingers: 1 + next(3) as u8,
                modifiers: 0,
                step: next(20) as f32 / 100.0,
            })
            .collect();
        let mut s = Sim::new(&zones);
        for _ in 0..400 {
            match next(12) {
                0 if s.fingers.len() < 7 => {
                    let id = next(1000) as i32;
                    s.down(id, next(100) as f32 / 100.0, next(100) as f32 / 100.0)
                }
                1 if !s.fingers.is_empty() => {
                    let id = s.fingers[0].id;
                    s.up(id)
                }
                2 => {
                    s.press();
                }
                3 => s.wait(next(100) as f64 / 100.0),
                _ => {
                    let (dx, dy) = (next(9) as f32 - 4.0, next(9) as f32 - 4.0);
                    s.drag(dx / 100.0, dy / 100.0, 1)
                }
            }
            assert!(s.last.events.len() <= slidewise_engine::ffi::MAX_EVENTS);
        }
        s.fingers.clear();
        s.send();
        s.wait(2.0);
        assert!(!s.last.capturing && !s.last.armed && s.last.deadline.is_none());
        let count = |f: fn(&Event) -> bool| s.events.iter().filter(|e| f(e)).count();
        assert_eq!(
            count(|e| matches!(e, Event::SlideBegan { .. })),
            count(|e| matches!(e, Event::SlideEnded { .. })),
        );
    }
}

// MARK: Several gestures in one place

const SIDE: Rect = Rect { x: 0.8, y: 0.2, width: 0.2, height: 0.6 };

/// The multimedia set: swipes, a double tap and a slide sharing one zone.
fn media() -> Vec<Zone> {
    vec![
        zone(1, SIDE, Gesture::SlideVertical),
        // The travel the app asks for by default, a tenth of the width.
        Zone { step: 0.1, ..zone(2, SIDE, Gesture::SwipeLeft) },
        Zone { step: 0.1, ..zone(3, SIDE, Gesture::SwipeRight) },
        zone(4, SIDE, Gesture::DoubleTap),
    ]
}

#[test]
fn each_direction_in_a_shared_zone_runs_only_its_own_gesture() {
    for (dx, expected) in [(-0.3, 2), (0.12, 3)] {
        let mut s = Sim::new(&media());
        s.down(1, 0.85, 0.5);
        s.drag(dx, 0.0, 20);
        s.up(1);
        s.wait(1.0);
        assert_eq!(s.events, [Event::Triggered { zone: expected }]);
    }
    for dy in [-0.3, 0.3] {
        let mut s = Sim::new(&media());
        s.down(1, 0.9, 0.5);
        s.drag(0.0, dy, 30);
        s.up(1);
        s.wait(1.0);
        assert_eq!(s.events.first(), Some(&Event::SlideBegan { zone: 1 }));
        assert!(s.triggered().is_empty());
        assert_eq!(s.steps() > 0, dy < 0.0);
    }
    let mut s = Sim::new(&media());
    s.tap(0.9, 0.5);
    s.wait(0.08);
    s.tap(0.9, 0.5);
    s.wait(1.0);
    assert_eq!(s.events, [Event::Triggered { zone: 4 }]);
}

#[test]
fn a_single_tap_in_a_shared_zone_does_nothing() {
    let mut s = Sim::new(&media());
    s.tap(0.9, 0.5);
    s.wait(1.0);
    assert!(s.events.is_empty());
}

/// A finger does not move in a straight line from its first millimeter.
#[test]
fn a_swipe_with_a_curved_start_does_not_begin_the_slide() {
    let mut s = Sim::new(&media());
    s.down(1, 0.95, 0.5);
    // 2.2 mm mostly upward, then clearly to the left.
    s.drag(-0.010, -0.030, 6);
    s.drag(-0.20, -0.005, 20);
    s.up(1);
    assert_eq!(s.events, [Event::Triggered { zone: 2 }]);
}

#[test]
fn a_diagonal_in_a_shared_zone_does_nothing() {
    let mut s = Sim::new(&media());
    s.down(1, 0.9, 0.6);
    s.drag(-0.15, -0.25, 30);
    s.drag(-0.2, 0.0, 30);
    s.up(1);
    assert!(s.events.is_empty(), "{:?}", s.events);
}

#[test]
fn a_slow_movement_is_the_pointer_not_a_swipe() {
    let mut s = Sim::new(&media());
    s.down(1, 0.95, 0.5);
    // 24 mm at 10 mm/s: far enough for a swipe, much too slow for one.
    s.drag(-0.10, 0.0, 150);
    s.drag(-0.10, 0.0, 10);
    s.up(1);
    assert!(s.events.is_empty(), "{:?}", s.events);
}

#[test]
fn a_finger_may_rest_before_swiping() {
    let mut s = Sim::new(&media());
    s.down(1, 0.95, 0.5);
    s.hold(1.0);
    s.drag(-0.2, 0.0, 20);
    assert_eq!(s.triggered(), [2]);
}

#[test]
fn a_swipe_fires_once_however_far_the_finger_goes() {
    let mut s = Sim::new(&media());
    s.down(1, 0.95, 0.5);
    s.drag(-0.6, 0.0, 30);
    s.drag(0.6, 0.0, 30);
    s.drag(0.0, -0.3, 30);
    s.up(1);
    s.wait(1.0);
    assert_eq!(s.events, [Event::Triggered { zone: 2 }]);
}

#[test]
fn gestures_with_another_number_of_fingers_stay_separate() {
    let mut zones = media();
    zones.push(Zone { fingers: 2, ..zone(5, SIDE, Gesture::SwipeLeft) });
    let mut s = Sim::new(&zones);
    s.down(1, 0.95, 0.4);
    s.down(2, 0.95, 0.6);
    s.drag(-0.2, 0.0, 20);
    s.up(1);
    s.up(2);
    assert_eq!(s.events, [Event::Triggered { zone: 5 }]);
}
