//! The gesture state machine.
//!
//! A *session* starts when the first finger lands and ends when the last one
//! lifts. A session produces at most one kind of gesture. Anything that does
//! not clearly match a zone moves the session to `Ignored`, which leaves the
//! input to macOS.

use crate::geometry::{Point, Surface};
use crate::zone::{Gesture, Zone};

/// Travel before a slide can be recognized.
pub const ACTIVATION_MM: f32 = 3.0;
/// Travel at which a session without a matching slide is given up.
pub const GIVE_UP_MM: f32 = ACTIVATION_MM * 2.0;
/// The main axis must exceed the cross axis by this factor.
pub const AXIS_DOMINANCE: f32 = 1.5;
/// Movement tolerated by taps and long presses.
pub const TAP_SLOP_MM: f32 = 2.0;
pub const TAP_MAX_S: f64 = 0.25;
pub const DOUBLE_TAP_GAP_S: f64 = 0.30;
pub const LONG_PRESS_S: f64 = 0.50;
/// Window in which the fingers of one gesture may land or lift.
pub const SETTLE_S: f64 = 0.12;
/// A swipe is a flick: its travel must be covered this soon after the fingers
/// start to move. Slower movements are left to the pointer.
pub const SWIPE_MAX_S: f64 = 0.50;
/// Stricter limits for a slide that shares its place with a gesture along the
/// other axis, so the curved start of a swipe does not begin the slide.
pub const CONTESTED_ACTIVATION_MM: f32 = 4.5;
pub const CONTESTED_DOMINANCE: f32 = 2.0;
/// A slide is never recognized earlier, so a second finger can still land.
pub const MIN_SLIDE_S: f64 = 0.03;
/// Contacts with a longer major axis are treated as a palm.
pub const PALM_MM: f32 = 18.0;
/// How long after a lift a tap-to-click button event is attributed to it.
pub const CLICK_AFTER_LIFT_S: f64 = 0.35;
/// Longest touch macOS could still turn into a tap-to-click.
const LIFT_CLICK_MAX_S: f64 = 0.50;
/// Without frames for this long, a session is considered lost.
pub const STALE_S: f64 = 1.0;

const MAX_FINGERS: usize = 5;

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Contact {
    pub id: i32,
    pub position: Point,
    /// Major axis of the contact ellipse.
    pub size_mm: f32,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Event {
    SlideBegan { zone: u32 },
    /// Positive steps point up or right.
    SlideStepped { zone: u32, steps: i32 },
    SlideEnded { zone: u32 },
    Triggered { zone: u32 },
}

#[derive(Clone, Debug, Default, PartialEq)]
pub struct Output {
    pub events: Vec<Event>,
    /// Button or pointer events may need a decision; the host should listen.
    pub armed: bool,
    /// A recognized slide owns the pointer; movement should be withheld.
    pub capturing: bool,
    /// When `tick` must be called if no frame arrives earlier.
    pub deadline: Option<f64>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ButtonDecision {
    /// Not ours. Deliver the original event.
    Pass,
    /// Duplicate of an already recognized tap. Drop it.
    Swallow,
    /// A click zone matched.
    Trigger { zone: u32 },
}

#[derive(Clone, Copy, Debug)]
struct Finger {
    id: i32,
    start: Point,
    last: Point,
}

#[derive(Debug)]
enum State {
    Idle,
    Tracking {
        started: f64,
        fingers: Vec<Finger>,
        first_lift: Option<f64>,
        /// When the fingers first left the tap slop.
        moved_at: Option<f64>,
    },
    Sliding {
        zone: Zone,
        fingers: Vec<i32>,
        origin: Point,
        emitted: i32,
    },
    /// A swipe fired; keep the pointer still until the fingers lift.
    Held { fingers: usize },
    Ignored,
}

#[derive(Clone, Copy, Debug)]
struct PendingTap {
    tap: Option<u32>,
    double: u32,
    deadline: f64,
}

#[derive(Debug)]
struct Lift {
    time: f64,
    positions: Vec<Point>,
    modifiers: u32,
    consumed: bool,
}

#[derive(Debug)]
pub struct Recognizer {
    surface: Surface,
    zones: Vec<Zone>,
    state: State,
    touching: Vec<Point>,
    modifiers: u32,
    pending: Option<PendingTap>,
    lift: Option<Lift>,
    last_time: f64,
}

impl Recognizer {
    pub fn new(surface: Surface) -> Self {
        Self {
            surface,
            zones: Vec::new(),
            state: State::Idle,
            touching: Vec::with_capacity(MAX_FINGERS),
            modifiers: 0,
            pending: None,
            lift: None,
            last_time: f64::NEG_INFINITY,
        }
    }

    /// Replaces the zones and cancels whatever was in progress.
    pub fn set_zones(&mut self, zones: Vec<Zone>) -> Output {
        let output = self.reset();
        self.zones = zones;
        output
    }

    /// Cancels the current session. Fingers still down are ignored.
    pub fn reset(&mut self) -> Output {
        let mut events = Vec::new();
        self.abandon(&mut events);
        self.pending = None;
        self.lift = None;
        if self.touching.is_empty() {
            self.state = State::Idle;
        }
        self.output(events)
    }

    /// Feeds one frame containing every finger currently on the surface.
    ///
    /// `suppressed` rejects a session that starts now, for example while the
    /// user is typing.
    pub fn frame(
        &mut self,
        time: f64,
        contacts: &[Contact],
        modifiers: u32,
        suppressed: bool,
    ) -> Output {
        let mut events = Vec::new();
        // Duplicated or reordered frames carry no new information.
        if !time.is_finite() || time <= self.last_time {
            return self.output(events);
        }
        let stale = time - self.last_time > STALE_S && !matches!(self.state, State::Idle);
        self.last_time = time;
        self.modifiers = modifiers;

        let valid = |c: &&Contact| c.position.x.is_finite() && c.position.y.is_finite();
        self.touching.clear();
        self.touching
            .extend(contacts.iter().filter(valid).map(|c| c.position));

        if stale {
            self.abandon(&mut events);
            self.pending = None;
        }
        self.expire_pending(time, &mut events);

        if self.touching.is_empty() {
            self.finish(time, &mut events);
            return self.output(events);
        }

        let palm = contacts.iter().any(|c| c.size_mm > PALM_MM);
        if matches!(self.state, State::Idle) {
            self.lift = None;
            if suppressed || palm || self.touching.len() > MAX_FINGERS {
                self.state = State::Ignored;
                self.flush_pending(&mut events);
            } else {
                self.state = State::Tracking {
                    started: time,
                    fingers: contacts.iter().filter(valid).map(new_finger).collect(),
                    first_lift: None,
                    moved_at: None,
                };
            }
            return self.output(events);
        }

        match self.state {
            State::Tracking { .. } if palm => self.ignore(&mut events),
            State::Tracking { .. } => self.track(time, contacts, &mut events),
            State::Sliding { .. } => self.slide(contacts, &mut events),
            State::Held { fingers } if fingers != self.touching.len() => {
                self.state = State::Ignored;
            }
            _ => {}
        }
        self.output(events)
    }

    /// Resolves gestures that depend on time passing rather than on movement.
    pub fn tick(&mut self, time: f64) -> Output {
        let mut events = Vec::new();
        self.expire_pending(time, &mut events);
        if self.lift.as_ref().is_some_and(|l| time >= l.time + CLICK_AFTER_LIFT_S) {
            self.lift = None;
        }
        self.try_long_press(time, &mut events);
        self.output(events)
    }

    /// Decides what to do with a native mouse-down.
    pub fn button_down(&mut self, time: f64, modifiers: u32) -> (ButtonDecision, Output) {
        let mut events = Vec::new();
        let decision = if self.touching.is_empty() {
            // Tap-to-click: macOS reports the button after the finger lifted.
            match self.lift.take() {
                Some(l) if time - l.time <= CLICK_AFTER_LIFT_S => {
                    if l.consumed {
                        ButtonDecision::Swallow
                    } else {
                        self.click_zone(&l.positions, l.modifiers | modifiers)
                    }
                }
                _ => ButtonDecision::Pass,
            }
        } else {
            // Physical press: the zone is where the fingers are right now.
            let decision = if matches!(self.state, State::Sliding { .. } | State::Held { .. }) {
                ButtonDecision::Pass
            } else {
                self.click_zone(&self.touching, modifiers)
            };
            self.abandon(&mut events);
            decision
        };
        (decision, self.output(events))
    }

    // MARK: State transitions

    fn track(&mut self, time: f64, contacts: &[Contact], events: &mut Vec<Event>) {
        let surface = self.surface;
        let State::Tracking {
            started,
            fingers,
            first_lift,
            moved_at,
        } = &mut self.state
        else {
            return;
        };
        let started = *started;

        let mut known = 0;
        for contact in contacts {
            if let Some(f) = fingers.iter_mut().find(|f| f.id == contact.id) {
                f.last = contact.position;
                known += 1;
            }
        }
        let added = self.touching.len() - known.min(self.touching.len());

        if added > 0 {
            let late = time - started > SETTLE_S;
            if late || first_lift.is_some() || fingers.len() + added > MAX_FINGERS {
                return self.ignore(events);
            }
            for contact in contacts {
                if !fingers.iter().any(|f| f.id == contact.id) {
                    fingers.push(new_finger(contact));
                }
            }
        } else if known < fingers.len() {
            // Fingers of a multi-finger tap rarely lift in the same frame.
            let since = *first_lift.get_or_insert(time);
            if time - since > SETTLE_S {
                self.ignore(events);
            }
            return;
        }

        let fingers = fingers.clone();
        let origin = centroid(fingers.iter().map(|f| f.start));
        let current = centroid(fingers.iter().map(|f| f.last));
        let (dx, dy) = surface.delta_mm(origin, current);
        let travel = dx.hypot(dy);
        if travel > TAP_SLOP_MM {
            moved_at.get_or_insert(time);
        }
        let is_quick = moved_at.is_none_or(|since| time - since <= SWIPE_MAX_S);

        // Fast slides cover a lot in few frames: decide nothing before that time.
        let is_settled = time - started >= MIN_SLIDE_S;
        if travel >= ACTIVATION_MM && is_settled {
            if let Some(zone) = self.best(&fingers, |z| {
                if z.gesture.is_slide() {
                    self.slide_starts(z, &fingers, dx, dy)
                } else {
                    is_quick
                        && follows(z.gesture, dx, dy, AXIS_DOMINANCE)
                        && self.travelled_enough(z, dx, dy)
                }
            }) {
                self.flush_pending(events);
                if zone.gesture.is_slide() {
                    events.push(Event::SlideBegan { zone: zone.id });
                    self.state = State::Sliding {
                        zone,
                        fingers: fingers.iter().map(|f| f.id).collect(),
                        origin: current,
                        emitted: 0,
                    };
                } else {
                    events.push(Event::Triggered { zone: zone.id });
                    self.state = State::Held {
                        fingers: fingers.len(),
                    };
                }
                return;
            }
        }
        if travel >= GIVE_UP_MM && is_settled {
            let still_possible = self
                .best(&fingers, |z| match z.gesture.is_swipe() {
                    true => is_quick && follows(z.gesture, dx, dy, AXIS_DOMINANCE),
                    // A contested slide needs longer than the others.
                    false => {
                        travel < CONTESTED_ACTIVATION_MM
                            && follows(z.gesture, dx, dy, AXIS_DOMINANCE)
                    }
                })
                .is_some();
            if !still_possible {
                return self.ignore(events);
            }
        }
        self.try_long_press(time, events);
    }

    fn slide(&mut self, contacts: &[Contact], events: &mut Vec<Event>) {
        let State::Sliding {
            zone,
            fingers,
            origin,
            emitted,
        } = &mut self.state
        else {
            return;
        };
        let same_fingers =
            contacts.len() == fingers.len() && contacts.iter().all(|c| fingers.contains(&c.id));
        if !same_fingers {
            events.push(Event::SlideEnded { zone: zone.id });
            self.state = State::Ignored;
            return;
        }
        let current = centroid(contacts.iter().map(|c| c.position));
        let travel = if zone.gesture.is_vertical() {
            origin.y - current.y
        } else {
            current.x - origin.x
        };
        // Truncation leaves one step of slack when reversing, so a finger
        // resting on a boundary cannot flutter between two values.
        let steps = (travel / zone.step.max(0.001) - *emitted as f32).trunc() as i32;
        if steps != 0 {
            *emitted += steps;
            events.push(Event::SlideStepped {
                zone: zone.id,
                steps,
            });
        }
    }

    /// All fingers lifted.
    fn finish(&mut self, time: f64, events: &mut Vec<Event>) {
        match std::mem::replace(&mut self.state, State::Idle) {
            State::Sliding { zone, .. } => events.push(Event::SlideEnded { zone: zone.id }),
            State::Tracking {
                started, fingers, ..
            } => {
                let duration = time - started;
                let still = self.is_still(&fingers);
                if still && duration <= TAP_MAX_S {
                    self.tap(time, &fingers, events);
                } else {
                    self.flush_pending(events);
                    if still && duration <= LIFT_CLICK_MAX_S {
                        self.record_lift(time, &fingers, false);
                    }
                }
            }
            _ => {}
        }
    }

    fn tap(&mut self, time: f64, fingers: &[Finger], events: &mut Vec<Event>) {
        let single = self.best(fingers, |z| z.gesture == Gesture::Tap).map(|z| z.id);
        let double = self
            .best(fingers, |z| z.gesture == Gesture::DoubleTap)
            .map(|z| z.id);

        if let (Some(pending), Some(zone)) = (self.pending, double) {
            if pending.double == zone {
                self.pending = None;
                events.push(Event::Triggered { zone });
                self.record_lift(time, fingers, true);
                return;
            }
        }
        self.flush_pending(events);
        self.record_lift(time, fingers, single.is_some());
        match (single, double) {
            (tap, Some(double)) => {
                self.pending = Some(PendingTap {
                    tap,
                    double,
                    deadline: time + DOUBLE_TAP_GAP_S,
                });
            }
            (Some(zone), None) => events.push(Event::Triggered { zone }),
            (None, None) => {}
        }
    }

    fn try_long_press(&mut self, time: f64, events: &mut Vec<Event>) {
        let State::Tracking {
            started,
            fingers,
            first_lift: None,
            ..
        } = &self.state
        else {
            return;
        };
        if time < started + LONG_PRESS_S || !self.is_still(fingers) {
            return;
        }
        if let Some(zone) = self.best(fingers, |z| z.gesture == Gesture::LongPress) {
            self.ignore(events);
            events.push(Event::Triggered { zone: zone.id });
        }
    }

    fn ignore(&mut self, events: &mut Vec<Event>) {
        self.flush_pending(events);
        self.state = State::Ignored;
    }

    /// Ends the session early, closing an active slide.
    fn abandon(&mut self, events: &mut Vec<Event>) {
        if let State::Sliding { zone, .. } = &self.state {
            events.push(Event::SlideEnded { zone: zone.id });
        }
        if !matches!(self.state, State::Idle) {
            self.ignore(events);
        }
    }

    fn expire_pending(&mut self, time: f64, events: &mut Vec<Event>) {
        // While a second touch is being tracked, its outcome decides.
        if matches!(self.state, State::Idle) && self.pending.is_some_and(|p| time >= p.deadline) {
            self.flush_pending(events);
        }
    }

    fn flush_pending(&mut self, events: &mut Vec<Event>) {
        if let Some(PendingTap { tap: Some(zone), .. }) = self.pending.take() {
            events.push(Event::Triggered { zone });
        }
    }

    /// Remembers a touch that a following tap-to-click may refer to.
    fn record_lift(&mut self, time: f64, fingers: &[Finger], consumed: bool) {
        let positions: Vec<Point> = fingers.iter().map(|f| f.start).collect();
        if !consumed && self.click_zone(&positions, self.modifiers) == ButtonDecision::Pass {
            return;
        }
        self.lift = Some(Lift {
            time,
            positions,
            modifiers: self.modifiers,
            consumed,
        });
    }

    // MARK: Zone resolution

    /// The most specific (smallest) zone in which every finger started.
    /// Ties are resolved by list order.
    fn best(&self, fingers: &[Finger], accepts: impl Fn(&Zone) -> bool) -> Option<Zone> {
        self.zones
            .iter()
            .filter(|z| {
                z.fingers as usize == fingers.len()
                    && z.modifiers == self.modifiers
                    && accepts(z)
                    && fingers.iter().all(|f| z.frame.contains(f.start))
            })
            .min_by(|a, b| a.frame.area().total_cmp(&b.frame.area()))
            .copied()
    }

    fn click_zone(&self, positions: &[Point], modifiers: u32) -> ButtonDecision {
        self.zones
            .iter()
            .filter(|z| {
                z.gesture == Gesture::Click
                    && z.fingers as usize == positions.len()
                    && z.modifiers == modifiers
                    && positions.iter().all(|p| z.frame.contains(*p))
            })
            .min_by(|a, b| a.frame.area().total_cmp(&b.frame.area()))
            .map_or(ButtonDecision::Pass, |z| ButtonDecision::Trigger {
                zone: z.id,
            })
    }

    fn slide_starts(&self, zone: &Zone, fingers: &[Finger], dx: f32, dy: f32) -> bool {
        if !follows(zone.gesture, dx, dy, AXIS_DOMINANCE) {
            return false;
        }
        // The zones are only searched when the movement is not clear enough on its own.
        let clear = dx.hypot(dy) >= CONTESTED_ACTIVATION_MM
            && follows(zone.gesture, dx, dy, CONTESTED_DOMINANCE);
        clear
            || self
                .best(fingers, |other| {
                    other.gesture.moves()
                        && other.gesture.is_vertical() != zone.gesture.is_vertical()
                })
                .is_none()
    }

    fn travelled_enough(&self, zone: &Zone, dx: f32, dy: f32) -> bool {
        if zone.gesture.is_slide() {
            return true;
        }
        let (travel, extent) = if zone.gesture.is_vertical() {
            (dy.abs(), self.surface.height_mm)
        } else {
            (dx.abs(), self.surface.width_mm)
        };
        travel >= (zone.step * extent).max(ACTIVATION_MM)
    }

    fn is_still(&self, fingers: &[Finger]) -> bool {
        fingers
            .iter()
            .all(|f| self.surface.distance_mm(f.start, f.last) <= TAP_SLOP_MM)
    }

    // MARK: Output

    fn output(&self, events: Vec<Event>) -> Output {
        let capturing = matches!(self.state, State::Sliding { .. } | State::Held { .. });
        Output {
            events,
            armed: capturing || self.may_need_buttons(),
            capturing,
            deadline: self.next_deadline(),
        }
    }

    fn may_need_buttons(&self) -> bool {
        if self.touching.is_empty() {
            return self.lift.is_some();
        }
        let count = self.touching.len();
        let click_here = self.zones.iter().any(|z| {
            z.gesture == Gesture::Click
                && z.fingers as usize >= count
                && self.touching.iter().all(|p| z.frame.contains(*p))
        });
        if click_here {
            return true;
        }
        let State::Tracking { fingers, .. } = &self.state else {
            return false;
        };
        self.zones.iter().any(|z| {
            z.fingers as usize >= count && fingers.iter().all(|f| z.frame.contains(f.start))
        })
    }

    fn next_deadline(&self) -> Option<f64> {
        match &self.state {
            State::Idle => {
                let click = self.lift.as_ref().map(|l| l.time + CLICK_AFTER_LIFT_S);
                let tap = self.pending.map(|p| p.deadline);
                tap.into_iter().chain(click).reduce(f64::min)
            }
            State::Tracking {
                started,
                fingers,
                first_lift: None,
                ..
            } if self.is_still(fingers) => self
                .best(fingers, |z| z.gesture == Gesture::LongPress)
                .map(|_| started + LONG_PRESS_S),
            _ => None,
        }
    }
}

fn new_finger(contact: &Contact) -> Finger {
    Finger {
        id: contact.id,
        start: contact.position,
        last: contact.position,
    }
}

fn centroid(points: impl Iterator<Item = Point>) -> Point {
    let (mut sum, mut count) = (Point::default(), 0.0f32);
    for p in points {
        sum.x += p.x;
        sum.y += p.y;
        count += 1.0;
    }
    Point {
        x: sum.x / count.max(1.0),
        y: sum.y / count.max(1.0),
    }
}

/// Whether a displacement clearly runs along the gesture's direction.
fn follows(gesture: Gesture, dx: f32, dy: f32, dominance: f32) -> bool {
    let vertical = dy.abs() >= dx.abs() * dominance;
    let horizontal = dx.abs() >= dy.abs() * dominance;
    match gesture {
        Gesture::SlideVertical => vertical,
        Gesture::SlideHorizontal => horizontal,
        Gesture::SwipeUp => vertical && dy < 0.0,
        Gesture::SwipeDown => vertical && dy > 0.0,
        Gesture::SwipeLeft => horizontal && dx < 0.0,
        Gesture::SwipeRight => horizontal && dx > 0.0,
        _ => false,
    }
}
