//! C interface. Mirrors `Sources/CSlidewiseEngine/include/slidewise_engine.h`.
//!
//! Every entry point contains panics. After one, the engine is marked as failed
//! and answers "let everything through" until it is recreated.

use std::panic::{AssertUnwindSafe, catch_unwind};
use std::slice;

use crate::geometry::{Point, Rect, Surface};
use crate::recognizer::{ButtonDecision, Contact, Event, Output, Recognizer};
use crate::room::{room, travel_mm};
use crate::validation::validate;
use crate::zone::{Gesture, Zone};

pub const MAX_EVENTS: usize = 4;

#[repr(C)]
#[derive(Clone, Copy)]
pub struct SWZone {
    pub id: u32,
    pub x: f32,
    pub y: f32,
    pub width: f32,
    pub height: f32,
    pub step: f32,
    pub modifiers: u32,
    pub gesture: u8,
    pub fingers: u8,
}

#[repr(C)]
#[derive(Clone, Copy)]
pub struct SWContact {
    pub id: i32,
    pub x: f32,
    pub y: f32,
    pub size_mm: f32,
}

#[repr(C)]
#[derive(Clone, Copy, Default)]
pub struct SWEvent {
    /// 0 slide began, 1 slide stepped, 2 slide ended, 3 triggered.
    pub kind: u8,
    pub zone: u32,
    pub steps: i32,
}

#[repr(C)]
#[derive(Clone, Copy, Default)]
pub struct SWOutput {
    pub events: [SWEvent; MAX_EVENTS],
    pub event_count: u32,
    pub armed: bool,
    pub capturing: bool,
    pub failed: bool,
    /// Zero when no call to `sw_engine_tick` is needed.
    pub deadline: f64,
}

#[repr(C)]
#[derive(Clone, Copy, Default)]
pub struct SWButtonResult {
    /// 0 pass, 1 swallow, 2 trigger.
    pub decision: u8,
    pub zone: u32,
    pub output: SWOutput,
}

#[repr(C)]
#[derive(Clone, Copy)]
pub struct SWIssue {
    pub kind: u8,
    pub zone: u32,
    pub other: u32,
    pub has_other: bool,
}

pub struct SWEngine {
    recognizer: Recognizer,
    failed: bool,
}

impl From<Output> for SWOutput {
    fn from(output: Output) -> Self {
        let mut raw = SWOutput {
            armed: output.armed,
            capturing: output.capturing,
            deadline: output.deadline.unwrap_or(0.0),
            ..Default::default()
        };
        for (slot, event) in raw.events.iter_mut().zip(&output.events) {
            *slot = match *event {
                Event::SlideBegan { zone } => SWEvent { kind: 0, zone, steps: 0 },
                Event::SlideStepped { zone, steps } => SWEvent { kind: 1, zone, steps },
                Event::SlideEnded { zone } => SWEvent { kind: 2, zone, steps: 0 },
                Event::Triggered { zone } => SWEvent { kind: 3, zone, steps: 0 },
            };
        }
        raw.event_count = output.events.len().min(MAX_EVENTS) as u32;
        raw
    }
}

/// Runs `body` unless the engine is missing or has failed before.
///
/// # Safety
/// `engine` must be null or a live pointer from `sw_engine_new`.
unsafe fn guarded<T: Default>(
    engine: *mut SWEngine,
    body: impl FnOnce(&mut Recognizer) -> T,
) -> Option<T> {
    let engine = unsafe { engine.as_mut() }?;
    if engine.failed {
        return None;
    }
    match catch_unwind(AssertUnwindSafe(|| body(&mut engine.recognizer))) {
        Ok(value) => Some(value),
        Err(_) => {
            engine.failed = true;
            None
        }
    }
}

fn failed_output() -> SWOutput {
    SWOutput {
        failed: true,
        ..Default::default()
    }
}

/// # Safety
/// `items` must be null or point to `count` initialized values.
unsafe fn view<'a, T>(items: *const T, count: usize) -> &'a [T] {
    if items.is_null() || count == 0 {
        &[]
    } else {
        unsafe { slice::from_raw_parts(items, count) }
    }
}

fn convert_zones(raw: &[SWZone]) -> Vec<Zone> {
    raw.iter()
        .filter_map(|z| {
            Some(Zone {
                id: z.id,
                frame: Rect { x: z.x, y: z.y, width: z.width, height: z.height },
                gesture: Gesture::from_raw(z.gesture)?,
                fingers: z.fingers,
                modifiers: z.modifiers,
                step: z.step,
            })
        })
        .collect()
}

#[unsafe(no_mangle)]
pub extern "C" fn sw_engine_new(width_mm: f32, height_mm: f32) -> *mut SWEngine {
    Box::into_raw(Box::new(SWEngine {
        recognizer: Recognizer::new(Surface { width_mm, height_mm }),
        failed: false,
    }))
}

/// # Safety
/// `engine` must be null or a pointer from `sw_engine_new` not freed before.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn sw_engine_free(engine: *mut SWEngine) {
    if !engine.is_null() {
        drop(unsafe { Box::from_raw(engine) });
    }
}

/// # Safety
/// `engine` must be live and `zones` must point to `count` values.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn sw_engine_set_zones(
    engine: *mut SWEngine,
    zones: *const SWZone,
    count: usize,
) -> SWOutput {
    let zones = unsafe { view(zones, count) };
    unsafe { guarded(engine, |r| r.set_zones(convert_zones(zones)).into()) }
        .unwrap_or_else(failed_output)
}

/// # Safety
/// `engine` must be live and `contacts` must point to `count` values.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn sw_engine_frame(
    engine: *mut SWEngine,
    time: f64,
    contacts: *const SWContact,
    count: usize,
    modifiers: u32,
    suppressed: bool,
) -> SWOutput {
    let raw = unsafe { view(contacts, count) };
    let body = |r: &mut Recognizer| {
        let contacts: Vec<Contact> = raw
            .iter()
            .map(|c| Contact {
                id: c.id,
                position: Point { x: c.x, y: c.y },
                size_mm: c.size_mm,
            })
            .collect();
        r.frame(time, &contacts, modifiers, suppressed).into()
    };
    unsafe { guarded(engine, body) }.unwrap_or_else(failed_output)
}

/// # Safety
/// `engine` must be null or live.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn sw_engine_tick(engine: *mut SWEngine, time: f64) -> SWOutput {
    unsafe { guarded(engine, |r| r.tick(time).into()) }.unwrap_or_else(failed_output)
}

/// # Safety
/// `engine` must be null or live.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn sw_engine_reset(engine: *mut SWEngine) -> SWOutput {
    unsafe { guarded(engine, |r| r.reset().into()) }.unwrap_or_else(failed_output)
}

/// # Safety
/// `engine` must be null or live.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn sw_engine_button_down(
    engine: *mut SWEngine,
    time: f64,
    modifiers: u32,
) -> SWButtonResult {
    let body = |r: &mut Recognizer| {
        let (decision, output) = r.button_down(time, modifiers);
        let (decision, zone) = match decision {
            ButtonDecision::Pass => (0, 0),
            ButtonDecision::Swallow => (1, 0),
            ButtonDecision::Trigger { zone } => (2, zone),
        };
        SWButtonResult { decision, zone, output: output.into() }
    };
    unsafe { guarded(engine, body) }.unwrap_or_else(|| SWButtonResult {
        output: failed_output(),
        ..Default::default()
    })
}

/// Writes up to `capacity` issues and returns how many were written.
///
/// # Safety
/// `zones` must point to `count` values and `issues` to `capacity` slots.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn sw_validate(
    zones: *const SWZone,
    count: usize,
    native_gestures: u32,
    width_mm: f32,
    height_mm: f32,
    issues: *mut SWIssue,
    capacity: usize,
) -> usize {
    let raw = unsafe { view(zones, count) };
    let found = catch_unwind(|| {
        validate(&convert_zones(raw), native_gestures, Surface { width_mm, height_mm })
    })
    .unwrap_or_default();
    if issues.is_null() {
        return 0;
    }
    let written = found.len().min(capacity);
    for (index, issue) in found.iter().take(written).enumerate() {
        let raw = SWIssue {
            kind: issue.kind as u8,
            zone: issue.zone,
            other: issue.other.unwrap_or(0),
            has_other: issue.other.is_some(),
        };
        unsafe { issues.add(index).write(raw) };
    }
    written
}

/// The room a gesture has, and the travel it needs.
///
/// # Safety
/// `zone` must point to a value and `travel` to a slot, or either be null.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn sw_room(
    zone: *const SWZone,
    width_mm: f32,
    height_mm: f32,
    travel: *mut f32,
) -> u8 {
    let raw = unsafe { view(zone, 1) };
    let surface = Surface { width_mm, height_mm };
    let (found, needed) = catch_unwind(|| {
        convert_zones(raw)
            .first()
            .map(|zone| (room(zone, surface) as u8, travel_mm(zone, surface)))
    })
    .ok()
    .flatten()
    .unwrap_or_default();
    if !travel.is_null() {
        unsafe { travel.write(needed) };
    }
    found
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_panic_is_contained_and_leaves_the_engine_passive() {
        let engine = sw_engine_new(120.0, 74.0);
        let result = unsafe { guarded::<()>(engine, |_| panic!("expected by this test")) };
        assert!(result.is_none());

        let contact = SWContact { id: 1, x: 0.01, y: 0.5, size_mm: 8.0 };
        let output = unsafe { sw_engine_frame(engine, 1.0, &contact, 1, 0, false) };
        assert!(output.failed);
        assert!(!output.armed && !output.capturing);
        assert_eq!(output.event_count, 0);
        let button = unsafe { sw_engine_button_down(engine, 1.0, 0) };
        assert_eq!(button.decision, 0);
        unsafe { sw_engine_free(engine) };
    }

    #[test]
    fn null_arguments_are_safe() {
        unsafe {
            let null = std::ptr::null_mut();
            assert!(sw_engine_frame(null, 1.0, std::ptr::null(), 3, 0, false).failed);
            assert!(sw_engine_tick(null, 1.0).failed);
            sw_engine_free(null);
            assert_eq!(
                sw_validate(std::ptr::null(), 0, 0, 120.0, 74.0, std::ptr::null_mut(), 0),
                0
            );
        }
    }

    #[test]
    fn unknown_gestures_are_dropped() {
        let raw = SWZone {
            id: 1, x: 0.0, y: 0.0, width: 1.0, height: 1.0,
            step: 0.1, modifiers: 0, gesture: 200, fingers: 1,
        };
        assert!(convert_zones(&[raw]).is_empty());
    }
}
