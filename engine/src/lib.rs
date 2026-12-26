//! Zone-based trackpad gesture recognition.
//!
//! The engine is platform independent: it receives contact frames and returns
//! what was recognized. It performs no I/O, reads no clock and never blocks,
//! which makes every behavior reproducible from a synthetic sequence.
//!
//! Coordinates are normalized to `0...1` with the origin at the top left.

pub mod ffi;
pub mod geometry;
pub mod recognizer;
pub mod room;
pub mod validation;
pub mod zone;

pub use geometry::{Point, Rect, Surface};
pub use recognizer::{ButtonDecision, Contact, Event, Output, Recognizer};
pub use room::{Room, room, travel_mm};
pub use validation::{Issue, IssueKind, native, validate};
pub use zone::{Gesture, Zone};
