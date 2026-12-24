//! Normalized geometry and its conversion to physical distances.

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Point {
    pub x: f32,
    pub y: f32,
}

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Rect {
    pub x: f32,
    pub y: f32,
    pub width: f32,
    pub height: f32,
}

impl Rect {
    pub fn contains(&self, p: Point) -> bool {
        p.x >= self.x
            && p.x <= self.x + self.width
            && p.y >= self.y
            && p.y <= self.y + self.height
    }

    /// Whether the rectangles share area. Touching edges do not count.
    pub fn overlaps(&self, other: &Rect) -> bool {
        const EPSILON: f32 = 1e-4;
        let w = (self.x + self.width).min(other.x + other.width) - self.x.max(other.x);
        let h = (self.y + self.height).min(other.y + other.height) - self.y.max(other.y);
        w > EPSILON && h > EPSILON
    }

    pub fn area(&self) -> f32 {
        self.width * self.height
    }
}

/// Physical size of the trackpad, used to express thresholds in millimeters.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Surface {
    pub width_mm: f32,
    pub height_mm: f32,
}

impl Surface {
    pub fn delta_mm(&self, from: Point, to: Point) -> (f32, f32) {
        (
            (to.x - from.x) * self.width_mm,
            (to.y - from.y) * self.height_mm,
        )
    }

    pub fn distance_mm(&self, from: Point, to: Point) -> f32 {
        let (dx, dy) = self.delta_mm(from, to);
        dx.hypot(dy)
    }
}
