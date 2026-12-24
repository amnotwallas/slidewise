//! C interface. Mirrors `Sources/CPadKeysEngine/include/padkeys_engine.h`.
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
pub struct PKZone {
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
pub struct PKContact {
    pub id: i32,
    pub x: f32,
    pub y: f32,
    pub size_mm: f32,
}

#[repr(C)]
#[derive(Clone, Copy, Default)]
pub struct PKEvent {
    /// 0 slide began, 1 slide stepped, 2 slide ended, 3 triggered.
    pub kind: u8,
    pub zone: u32,
    pub steps: i32,
}

#[repr(C)]
#[derive(Clone, Copy, Default)]
pub struct PKOutput {
    pub events: [PKEvent; MAX_EVENTS],
    pub event_count: u32,
    pub armed: bool,
    pub capturing: bool,
    pub failed: bool,
    /// Zero when no call to `pk_engine_tick` is needed.
    pub deadline: f64,
}

#[repr(C)]
#[derive(Clone, Copy, Default)]
pub struct PKButtonResult {
    /// 0 pass, 1 swallow, 2 trigger.
    pub decision: u8,
    pub zone: u32,
    pub output: PKOutput,
}

#[repr(C)]
#[derive(Clone, Copy)]
pub struct PKIssue {
    pub kind: u8,
    pub zone: u32,
    pub other: u32,
    pub has_other: bool,
}

pub struct PKEngine {
    recognizer: Recognizer,
    failed: bool,
}

impl From<Output> for PKOutput {
    fn from(output: Output) -> Self {
        let mut raw = PKOutput {
            armed: output.armed,
            capturing: output.capturing,
            deadline: output.deadline.unwrap_or(0.0),
            ..Default::default()
        };
        for (slot, event) in raw.events.iter_mut().zip(&output.events) {
            *slot = match *event {
                Event::SlideBegan { zone } => PKEvent { kind: 0, zone, steps: 0 },
                Event::SlideStepped { zone, steps } => PKEvent { kind: 1, zone, steps },
                Event::SlideEnded { zone } => PKEvent { kind: 2, zone, steps: 0 },
                Event::Triggered { zone } => PKEvent { kind: 3, zone, steps: 0 },
            };
        }
        raw.event_count = output.events.len().min(MAX_EVENTS) as u32;
        raw
    }
}

/// Runs `body` unless the engine is missing or has failed before.
///
/// # Safety
/// `engine` must be null or a live pointer from `pk_engine_new`.
unsafe fn guarded<T: Default>(
    engine: *mut PKEngine,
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

fn failed_output() -> PKOutput {
    PKOutput {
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

fn convert_zones(raw: &[PKZone]) -> Vec<Zone> {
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
pub extern "C" fn pk_engine_new(width_mm: f32, height_mm: f32) -> *mut PKEngine {
    Box::into_raw(Box::new(PKEngine {
        recognizer: Recognizer::new(Surface { width_mm, height_mm }),
        failed: false,
    }))
}

/// # Safety
/// `engine` must be null or a pointer from `pk_engine_new` not freed before.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn pk_engine_free(engine: *mut PKEngine) {
    if !engine.is_null() {
        drop(unsafe { Box::from_raw(engine) });
    }
}

/// # Safety
/// `engine` must be live and `zones` must point to `count` values.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn pk_engine_set_zones(
    engine: *mut PKEngine,
    zones: *const PKZone,
    count: usize,
) -> PKOutput {
    let zones = unsafe { view(zones, count) };
    unsafe { guarded(engine, |r| r.set_zones(convert_zones(zones)).into()) }
        .unwrap_or_else(failed_output)
}

/// # Safety
/// `engine` must be live and `contacts` must point to `count` values.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn pk_engine_frame(
    engine: *mut PKEngine,
    time: f64,
    contacts: *const PKContact,
    count: usize,
    modifiers: u32,
    suppressed: bool,
) -> PKOutput {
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
pub unsafe extern "C" fn pk_engine_tick(engine: *mut PKEngine, time: f64) -> PKOutput {
    unsafe { guarded(engine, |r| r.tick(time).into()) }.unwrap_or_else(failed_output)
}

/// # Safety
/// `engine` must be null or live.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn pk_engine_reset(engine: *mut PKEngine) -> PKOutput {
    unsafe { guarded(engine, |r| r.reset().into()) }.unwrap_or_else(failed_output)
}

/// # Safety
/// `engine` must be null or live.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn pk_engine_button_down(
    engine: *mut PKEngine,
    time: f64,
    modifiers: u32,
) -> PKButtonResult {
    let body = |r: &mut Recognizer| {
        let (decision, output) = r.button_down(time, modifiers);
        let (decision, zone) = match decision {
            ButtonDecision::Pass => (0, 0),
            ButtonDecision::Swallow => (1, 0),
            ButtonDecision::Trigger { zone } => (2, zone),
        };
        PKButtonResult { decision, zone, output: output.into() }
    };
    unsafe { guarded(engine, body) }.unwrap_or_else(|| PKButtonResult {
        output: failed_output(),
        ..Default::default()
    })
}

/// Writes up to `capacity` issues and returns how many were written.
///
/// # Safety
/// `zones` must point to `count` values and `issues` to `capacity` slots.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn pk_validate(
    zones: *const PKZone,
    count: usize,
    native_gestures: u32,
    width_mm: f32,
    height_mm: f32,
    issues: *mut PKIssue,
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
        let raw = PKIssue {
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
        let engine = pk_engine_new(120.0, 74.0);
        let result = unsafe { guarded::<()>(engine, |_| panic!("expected by this test")) };
        assert!(result.is_none());

        let contact = PKContact { id: 1, x: 0.01, y: 0.5, size_mm: 8.0 };
        let output = unsafe { pk_engine_frame(engine, 1.0, &contact, 1, 0, false) };
        assert!(output.failed);
        assert!(!output.armed && !output.capturing);
        assert_eq!(output.event_count, 0);
        let button = unsafe { pk_engine_button_down(engine, 1.0, 0) };
        assert_eq!(button.decision, 0);
        unsafe { pk_engine_free(engine) };
    }

    #[test]
    fn null_arguments_are_safe() {
        unsafe {
            let null = std::ptr::null_mut();
            assert!(pk_engine_frame(null, 1.0, std::ptr::null(), 3, 0, false).failed);
            assert!(pk_engine_tick(null, 1.0).failed);
            pk_engine_free(null);
            assert_eq!(
                pk_validate(std::ptr::null(), 0, 0, 120.0, 74.0, std::ptr::null_mut(), 0),
                0
            );
        }
    }

    #[test]
    fn unknown_gestures_are_dropped() {
        let raw = PKZone {
            id: 1, x: 0.0, y: 0.0, width: 1.0, height: 1.0,
            step: 0.1, modifiers: 0, gesture: 200, fingers: 1,
        };
        assert!(convert_zones(&[raw]).is_empty());
    }
}
