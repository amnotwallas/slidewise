//! C interface. Mirrors `Sources/CLinderoEngine/include/lindero_engine.h`.
//!
//! Every entry point contains panics. After one, the engine is marked as failed
//! and answers "let everything through" until it is recreated.

use std::panic::{AssertUnwindSafe, catch_unwind};
use std::slice;

use crate::geometry::{Point, Rect, Surface};
use crate::recognizer::{ButtonDecision, Contact, Event, Output, Recognizer};
use crate::validation::validate;
use crate::zone::{Gesture, Zone};

pub const MAX_EVENTS: usize = 4;

#[repr(C)]
#[derive(Clone, Copy)]
pub struct LNZone {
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
pub struct LNContact {
    pub id: i32,
    pub x: f32,
    pub y: f32,
    pub size_mm: f32,
}

#[repr(C)]
#[derive(Clone, Copy, Default)]
pub struct LNEvent {
    /// 0 slide began, 1 slide stepped, 2 slide ended, 3 triggered.
    pub kind: u8,
    pub zone: u32,
    pub steps: i32,
}

#[repr(C)]
#[derive(Clone, Copy, Default)]
pub struct LNOutput {
    pub events: [LNEvent; MAX_EVENTS],
    pub event_count: u32,
    pub armed: bool,
    pub capturing: bool,
    pub failed: bool,
    /// Zero when no call to `ln_engine_tick` is needed.
    pub deadline: f64,
}

#[repr(C)]
#[derive(Clone, Copy, Default)]
pub struct LNButtonResult {
    /// 0 pass, 1 swallow, 2 trigger.
    pub decision: u8,
    pub zone: u32,
    pub output: LNOutput,
}

#[repr(C)]
#[derive(Clone, Copy)]
pub struct LNIssue {
    pub kind: u8,
    pub zone: u32,
    pub other: u32,
    pub has_other: bool,
}

pub struct LNEngine {
    recognizer: Recognizer,
    failed: bool,
}

impl From<Output> for LNOutput {
    fn from(output: Output) -> Self {
        let mut raw = LNOutput {
            armed: output.armed,
            capturing: output.capturing,
            deadline: output.deadline.unwrap_or(0.0),
            ..Default::default()
        };
        for (slot, event) in raw.events.iter_mut().zip(&output.events) {
            *slot = match *event {
                Event::SlideBegan { zone } => LNEvent { kind: 0, zone, steps: 0 },
                Event::SlideStepped { zone, steps } => LNEvent { kind: 1, zone, steps },
                Event::SlideEnded { zone } => LNEvent { kind: 2, zone, steps: 0 },
                Event::Triggered { zone } => LNEvent { kind: 3, zone, steps: 0 },
            };
        }
        raw.event_count = output.events.len().min(MAX_EVENTS) as u32;
        raw
    }
}

/// Runs `body` unless the engine is missing or has failed before.
///
/// # Safety
/// `engine` must be null or a live pointer from `ln_engine_new`.
unsafe fn guarded<T: Default>(
    engine: *mut LNEngine,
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

fn failed_output() -> LNOutput {
    LNOutput {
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

fn convert_zones(raw: &[LNZone]) -> Vec<Zone> {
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
pub extern "C" fn ln_engine_new(width_mm: f32, height_mm: f32) -> *mut LNEngine {
    Box::into_raw(Box::new(LNEngine {
        recognizer: Recognizer::new(Surface { width_mm, height_mm }),
        failed: false,
    }))
}

/// # Safety
/// `engine` must be null or a pointer from `ln_engine_new` not freed before.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ln_engine_free(engine: *mut LNEngine) {
    if !engine.is_null() {
        drop(unsafe { Box::from_raw(engine) });
    }
}

/// # Safety
/// `engine` must be live and `zones` must point to `count` values.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ln_engine_set_zones(
    engine: *mut LNEngine,
    zones: *const LNZone,
    count: usize,
) -> LNOutput {
    let zones = unsafe { view(zones, count) };
    unsafe { guarded(engine, |r| r.set_zones(convert_zones(zones)).into()) }
        .unwrap_or_else(failed_output)
}

/// # Safety
/// `engine` must be live and `contacts` must point to `count` values.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ln_engine_frame(
    engine: *mut LNEngine,
    time: f64,
    contacts: *const LNContact,
    count: usize,
    modifiers: u32,
    suppressed: bool,
) -> LNOutput {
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
pub unsafe extern "C" fn ln_engine_tick(engine: *mut LNEngine, time: f64) -> LNOutput {
    unsafe { guarded(engine, |r| r.tick(time).into()) }.unwrap_or_else(failed_output)
}

/// # Safety
/// `engine` must be null or live.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ln_engine_reset(engine: *mut LNEngine) -> LNOutput {
    unsafe { guarded(engine, |r| r.reset().into()) }.unwrap_or_else(failed_output)
}

/// # Safety
/// `engine` must be null or live.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ln_engine_button_down(
    engine: *mut LNEngine,
    time: f64,
    modifiers: u32,
) -> LNButtonResult {
    let body = |r: &mut Recognizer| {
        let (decision, output) = r.button_down(time, modifiers);
        let (decision, zone) = match decision {
            ButtonDecision::Pass => (0, 0),
            ButtonDecision::Swallow => (1, 0),
            ButtonDecision::Trigger { zone } => (2, zone),
        };
        LNButtonResult { decision, zone, output: output.into() }
    };
    unsafe { guarded(engine, body) }.unwrap_or_else(|| LNButtonResult {
        output: failed_output(),
        ..Default::default()
    })
}

/// Writes up to `capacity` issues and returns how many were written.
///
/// # Safety
/// `zones` must point to `count` values and `issues` to `capacity` slots.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ln_validate(
    zones: *const LNZone,
    count: usize,
    native_gestures: u32,
    width_mm: f32,
    height_mm: f32,
    issues: *mut LNIssue,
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
        let raw = LNIssue {
            kind: issue.kind as u8,
            zone: issue.zone,
            other: issue.other.unwrap_or(0),
            has_other: issue.other.is_some(),
        };
        unsafe { issues.add(index).write(raw) };
    }
    written
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_panic_is_contained_and_leaves_the_engine_passive() {
        let engine = ln_engine_new(120.0, 74.0);
        let result = unsafe { guarded::<()>(engine, |_| panic!("expected by this test")) };
        assert!(result.is_none());

        let contact = LNContact { id: 1, x: 0.01, y: 0.5, size_mm: 8.0 };
        let output = unsafe { ln_engine_frame(engine, 1.0, &contact, 1, 0, false) };
        assert!(output.failed);
        assert!(!output.armed && !output.capturing);
        assert_eq!(output.event_count, 0);
        let button = unsafe { ln_engine_button_down(engine, 1.0, 0) };
        assert_eq!(button.decision, 0);
        unsafe { ln_engine_free(engine) };
    }

    #[test]
    fn null_arguments_are_safe() {
        unsafe {
            let null = std::ptr::null_mut();
            assert!(ln_engine_frame(null, 1.0, std::ptr::null(), 3, 0, false).failed);
            assert!(ln_engine_tick(null, 1.0).failed);
            ln_engine_free(null);
            assert_eq!(
                ln_validate(std::ptr::null(), 0, 0, 120.0, 74.0, std::ptr::null_mut(), 0),
                0
            );
        }
    }

    #[test]
    fn unknown_gestures_are_dropped() {
        let raw = LNZone {
            id: 1, x: 0.0, y: 0.0, width: 1.0, height: 1.0,
            step: 0.1, modifiers: 0, gesture: 200, fingers: 1,
        };
        assert!(convert_zones(&[raw]).is_empty());
    }
}
