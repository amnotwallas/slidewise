//! Zone definitions.

use crate::geometry::Rect;

#[repr(u8)]
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Gesture {
    /// Continuous, bidirectional slides.
    SlideVertical = 0,
    SlideHorizontal = 1,
    /// One-shot swipes that fire once per touch.
    SwipeUp = 2,
    SwipeDown = 3,
    SwipeLeft = 4,
    SwipeRight = 5,
    Tap = 6,
    DoubleTap = 7,
    LongPress = 8,
    Click = 9,
}

impl Gesture {
    pub fn from_raw(raw: u8) -> Option<Self> {
        use Gesture::*;
        [
            SlideVertical,
            SlideHorizontal,
            SwipeUp,
            SwipeDown,
            SwipeLeft,
            SwipeRight,
            Tap,
            DoubleTap,
            LongPress,
            Click,
        ]
        .get(raw as usize)
        .copied()
    }

    pub fn is_slide(self) -> bool {
        matches!(self, Self::SlideVertical | Self::SlideHorizontal)
    }

    pub fn is_swipe(self) -> bool {
        matches!(
            self,
            Self::SwipeUp | Self::SwipeDown | Self::SwipeLeft | Self::SwipeRight
        )
    }

    pub fn moves(self) -> bool {
        self.is_slide() || self.is_swipe()
    }

    pub fn is_vertical(self) -> bool {
        matches!(self, Self::SlideVertical | Self::SwipeUp | Self::SwipeDown)
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Zone {
    pub id: u32,
    pub frame: Rect,
    pub gesture: Gesture,
    pub fingers: u8,
    /// Modifier mask that must match exactly.
    pub modifiers: u32,
    /// Travel per step for slides, or travel required by swipes, as a fraction
    /// of the trackpad's extent along the gesture axis.
    pub step: f32,
}
