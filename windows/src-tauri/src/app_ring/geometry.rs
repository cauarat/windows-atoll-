//! Where everything on the app ring sits, and which slot a flick means —
//! `AppRingGeometry.swift`, held to it through
//! tests/fixtures/app-ring/geometry.tsv.
//!
//! Conventions, the same everywhere the ring is drawn or aimed:
//! - angles in radians, clockwise from 12 o'clock;
//! - vectors in a y-down frame, so a slot at 3 o'clock sits at (+r, 0) and one
//!   at 6 o'clock at (0, +r).
//!
//! The operations are written in Swift's order: the table holds Swift's
//! doubles to the third decimal, and a controller that hit-tests a pixel away
//! from where the page draws is a ring that opens the neighbour.

use super::catalog as c;
use std::f64::consts::PI;

#[derive(Clone, Copy, PartialEq, Debug)]
pub struct Vector {
    pub dx: f64,
    pub dy: f64,
}

#[derive(Clone, Copy, PartialEq, Debug)]
pub struct Point {
    pub x: f64,
    pub y: f64,
}

#[derive(Clone, Copy, PartialEq, Debug)]
pub struct Rect {
    pub x: f64,
    pub y: f64,
    pub width: f64,
    pub height: f64,
}

#[derive(Clone, Copy, PartialEq, Debug)]
pub struct Size {
    pub width: f64,
    pub height: f64,
}

impl Point {
    /// The vector from `from` to here.
    pub fn minus(self, from: Point) -> Vector {
        Vector { dx: self.x - from.x, dy: self.y - from.y }
    }
}

/// The smallest tier that holds `count`, capped at the largest.
pub fn tier_for(count: usize) -> usize {
    c::TIERS.iter().copied().find(|t| *t >= count).unwrap_or(c::MAX_SLOTS)
}

pub fn offset(angle: f64, distance: f64) -> Vector {
    Vector { dx: distance * angle.sin(), dy: -distance * angle.cos() }
}

/// The angle of a vector, clockwise from 12 o'clock, in [0, 2π).
pub fn angle_of(v: Vector) -> f64 {
    let mut a = v.dx.atan2(-v.dy);
    if a < 0.0 {
        a += 2.0 * PI;
    }
    a
}

pub fn length(v: Vector) -> f64 {
    v.dx.hypot(v.dy)
}

pub fn angular_gap(a: f64, b: f64) -> f64 {
    let d = (a - b).abs() % (2.0 * PI);
    d.min(2.0 * PI - d)
}

/// Moves a centre just enough for the ring to stay `SCREEN_MARGIN` inside
/// `frame`. Any frame works, so long as both axes run the same way as `p`.
pub fn clamp(p: Point, outer: f64, frame: Rect) -> Point {
    let m = outer + c::SCREEN_MARGIN;
    let x = if frame.width >= 2.0 * m {
        p.x.max(frame.x + m).min(frame.x + frame.width - m)
    } else {
        frame.x + frame.width / 2.0
    };
    let y = if frame.height >= 2.0 * m {
        p.y.max(frame.y + m).min(frame.y + frame.height - m)
    } else {
        frame.y + frame.height / 2.0
    };
    Point { x, y }
}

#[derive(Clone, Copy, PartialEq, Debug)]
pub struct Geometry {
    pub tier: usize,
    pub radius: f64,
}

impl Geometry {
    pub fn new(slot_count: usize) -> Geometry {
        let tier = tier_for(slot_count);
        Geometry { tier, radius: c::MIN_RADIUS.max(tier as f64 * c::SLOT_PITCH / (2.0 * PI)) }
    }

    pub fn inner(&self) -> f64 {
        self.radius - c::BAND_WIDTH / 2.0
    }

    pub fn outer(&self) -> f64 {
        self.radius + c::BAND_WIDTH / 2.0
    }

    pub fn step(&self) -> f64 {
        2.0 * PI / self.tier as f64
    }

    pub fn angle_of_slot(&self, i: usize) -> f64 {
        i as f64 * self.step()
    }

    /// A slot's centre. A magnified icon grows outward from the ring's inner
    /// edge, the way a Dock icon grows up from the Dock.
    pub fn center(&self, slot: usize, scale: f64) -> Vector {
        offset(self.angle_of_slot(slot), self.radius + (scale - 1.0) * c::ICON_SIZE / 2.0)
    }

    /// Where the separator crosses the band: half a slot before the first
    /// slot of the group anchored at the end.
    pub fn separator_angle(&self, end_count: usize) -> Option<f64> {
        if end_count == 0 || end_count >= self.tier {
            return None;
        }
        Some((self.tier - end_count) as f64 * self.step() - self.step() / 2.0)
    }

    /// The occupied slot nearest an angle. Ties go to the lower index, so the
    /// answer never depends on floating-point noise.
    pub fn nearest_slot(&self, a: f64, occupied: &[bool]) -> Option<usize> {
        let mut best = None;
        let mut best_gap = f64::INFINITY;
        for i in 0..self.tier.min(occupied.len()) {
            if !occupied[i] {
                continue;
            }
            let gap = angular_gap(a, self.angle_of_slot(i));
            if gap < best_gap - 1e-9 {
                best = Some(i);
                best_gap = gap;
            }
        }
        best
    }

    /// The slot a flick means: past the dead zone, the occupied slot nearest
    /// the direction of travel. `v` runs from where the trigger was pressed.
    pub fn aim(&self, v: Vector, occupied: &[bool]) -> Option<usize> {
        if length(v) <= c::DEAD_ZONE {
            return None;
        }
        self.nearest_slot(angle_of(v), occupied)
    }

    /// Hovering in click mode: measured from the ring's centre, out to a
    /// little past its edge.
    pub fn hover(&self, from_center: Vector, occupied: &[bool]) -> Option<usize> {
        let d = length(from_center);
        if d <= c::DEAD_ZONE || d >= self.outer() + c::STICKY_REACH {
            return None;
        }
        self.nearest_slot(angle_of(from_center), occupied)
    }

    /// Far enough past the ring that letting go means "never mind".
    pub fn is_beyond_cancel(&self, from_center: Vector) -> bool {
        length(from_center) > self.outer() + c::CANCEL_BEYOND
    }

    /// Slots apart, the short way round.
    pub fn slot_distance(&self, i: usize, j: usize) -> usize {
        let d = i.abs_diff(j) % self.tier;
        d.min(self.tier - d)
    }

    /// The Dock's magnification: the target at `TARGET_SCALE`, its neighbours
    /// on a wave that dies out within two slots.
    pub fn scale(&self, slot: usize, target: Option<usize>) -> f64 {
        let Some(t) = target else { return 1.0 };
        let d = self.slot_distance(slot, t) as f64;
        let wave = (-(d / c::WAVE_WIDTH).powi(2)).exp();
        1.0 + (c::TARGET_SCALE - 1.0) * wave
    }

    fn fan_radius(&self, item: Size) -> f64 {
        self.outer() + c::FAN_GAP + item.height / 2.0
    }

    /// Item centres on an arc outside the ring, centred on `anchor`.
    pub fn fan_arc(&self, anchor: f64, count: usize, item: Size) -> Vec<Vector> {
        let rf = self.fan_radius(item);
        let pitch = (item.width + c::FAN_ITEM_GAP) / rf;
        (0..count)
            .map(|k| offset(anchor + (k as f64 - (count as f64 - 1.0) / 2.0) * pitch, rf))
            .collect()
    }

    /// The fan item a pointer means, by angle, once it is past the ring.
    pub fn fan_hover(&self, from_center: Vector, anchor: f64, count: usize, item: Size) -> Option<usize> {
        if count == 0 || length(from_center) <= self.outer() {
            return None;
        }
        let rf = self.fan_radius(item);
        let pitch = (item.width + c::FAN_ITEM_GAP) / rf;
        let a = angle_of(from_center);
        let mut best = None;
        let mut best_gap = f64::INFINITY;
        for k in 0..count {
            let ak = anchor + (k as f64 - (count as f64 - 1.0) / 2.0) * pitch;
            let gap = angular_gap(a, ak);
            if gap < best_gap - 1e-9 {
                best = Some(k);
                best_gap = gap;
            }
        }
        // Past the last item by more than half a pitch is not "the last item".
        if best_gap <= pitch * 0.75 { best } else { None }
    }

    /// How many of these items, from the first, stand round the ring at once
    /// before the run comes back round and meets itself.
    pub fn fan_capacity(&self, anchor: f64, sizes: &[Size]) -> usize {
        let fits = |n: &usize| stand_apart(&sizes[..*n], &self.fan_spots(anchor, &sizes[..*n]));
        (1..=sizes.len()).take_while(fits).count()
    }

    /// How many of a fan's equal items stand round the ring at once: a full
    /// turn of them.
    pub fn fan_arc_capacity(&self, item: Size) -> usize {
        (2.0 * std::f64::consts::PI * (self.fan_radius(item) / (item.width + c::FAN_ITEM_GAP))) as usize
    }

    /// Centres for a fan whose items are not all the same size — the
    /// Clipboard's phrase pills. They stand on one circle, so the row reads as
    /// one curve, and neighbours keep the same gap: side by side where the arc
    /// runs across, stacked where it runs down.
    pub fn fan_spots(&self, anchor: f64, sizes: &[Size]) -> Vec<Vector> {
        let (angles, radius) = self.fan_layout(anchor, sizes);
        angles.iter().map(|&a| offset(a, radius)).collect()
    }

    /// Which of those items a pointer means, by angle, once it is past the ring.
    pub fn fan_spot_hover(&self, from_center: Vector, anchor: f64, sizes: &[Size]) -> Option<usize> {
        if sizes.is_empty() || length(from_center) <= self.outer() {
            return None;
        }
        let (angles, radius) = self.fan_layout(anchor, sizes);
        let a = angle_of(from_center);
        let mut best = None;
        let mut best_gap = f64::INFINITY;
        for (k, &ak) in angles.iter().enumerate() {
            let gap = angular_gap(a, ak);
            if gap < best_gap - 1e-9 {
                best = Some(k);
                best_gap = gap;
            }
        }
        let k = best?;
        // Half way to the farther neighbour, and a little past the ends.
        let left = if k > 0 { angular_gap(angles[k], angles[k - 1]) } else { 0.0 };
        let right = if k + 1 < angles.len() { angular_gap(angles[k], angles[k + 1]) } else { 0.0 };
        let own = sizes[k].width.max(sizes[k].height) / radius;
        if best_gap <= left.max(right).max(own) * 0.75 { Some(k) } else { None }
    }

    /// The items' angles, and the one radius they all stand on: far enough
    /// out that the item reaching furthest in still clears the ring by
    /// `FAN_GAP`. Spacing depends on where along the ring the run lies, so a
    /// few passes let it settle.
    pub fn fan_layout(&self, anchor: f64, sizes: &[Size]) -> (Vec<f64>, f64) {
        if sizes.is_empty() {
            return (Vec::new(), self.outer() + c::FAN_GAP);
        }
        let mut angles = vec![anchor; sizes.len()];
        let mut radius = self.outer() + c::FAN_GAP;
        for _ in 0..6 {
            radius = self.outer()
                + c::FAN_GAP
                + sizes.iter().zip(&angles).map(|(&s, &a)| inward(s, a)).fold(f64::MIN, f64::max);
            let mut rel = vec![0.0];
            for k in 1..sizes.len() {
                let chord = spacing(sizes[k - 1], sizes[k], (angles[k - 1] + angles[k]) / 2.0);
                rel.push(rel[k - 1] + 2.0 * (chord / (2.0 * radius)).min(1.0).asin());
            }
            let mid = (rel[0] + rel[rel.len() - 1]) / 2.0;
            angles = rel.iter().map(|r| anchor + r - mid).collect();
        }
        (angles, radius)
    }

    /// Half the side of the square the ring draws in: the ring, a fan of
    /// window tiles or of phrase pills, the magnified icons and a margin for
    /// their shadows.
    pub fn reach(&self) -> f64 {
        self.outer() + c::FAN_GAP + (52.0_f64 + 34.0).max(c::PHRASE_PILL_MAX_WIDTH * c::FAN_ANCHOR_SCALE + 14.0)
    }

    /// How far from its centre the ring needs the screen to go on: the band,
    /// and a fan's depth beyond it with its focused item grown. The ring is
    /// placed by this rather than by `outer`, or one opened against an edge
    /// fans out off the screen.
    pub fn placement_radius(&self) -> f64 {
        self.outer() + c::FAN_GAP + c::FAN_ITEM_SIZE.max(c::PHRASE_PILL_MAX_WIDTH) * c::FAN_ANCHOR_SCALE
    }
}

fn stand_apart(sizes: &[Size], spots: &[Vector]) -> bool {
    (0..sizes.len()).all(|i| {
        (0..i).all(|j| {
            let across = (spots[i].dx - spots[j].dx).abs() - (sizes[i].width + sizes[j].width) / 2.0;
            let down = (spots[i].dy - spots[j].dy).abs() - (sizes[i].height + sizes[j].height) / 2.0;
            across.max(down) >= c::FAN_CLEARANCE
        })
    })
}

/// How far an upright box reaches back toward the centre from its own.
fn inward(size: Size, angle: f64) -> f64 {
    size.width / 2.0 * angle.sin().abs() + size.height / 2.0 * angle.cos().abs()
}

/// How far apart two neighbours' centres go along the arc at `angle` for
/// `FAN_ITEM_GAP` to stand between them across or down, whichever parts them
/// first.
fn spacing(a: Size, b: Size, angle: f64) -> f64 {
    let across = (a.width + b.width) / 2.0 + c::FAN_ITEM_GAP;
    let down = (a.height + b.height) / 2.0 + c::FAN_ITEM_GAP;
    let (cs, sn) = (angle.cos().abs(), angle.sin().abs());
    let x = if cs > 1e-6 { across / cs } else { f64::INFINITY };
    let y = if sn > 1e-6 { down / sn } else { f64::INFINITY };
    x.min(y)
}

#[cfg(test)]
mod tests {
    use super::*;

    const TABLE: &str = include_str!("../../../../tests/fixtures/app-ring/geometry.tsv");

    fn n(v: f64) -> String {
        format!("{v:.3}")
    }

    fn deg(v: f64) -> String {
        format!("{:.3}", v * 180.0 / PI)
    }

    /// The table, printed again from here in Swift's order.
    fn mine() -> Vec<String> {
        let mut out = Vec::new();
        for count in [1, 6, 8, 9, 12, 13, 15, 16, 20, 24, 30] {
            let g = Geometry::new(count);
            out.push(format!(
                "ring.{count}\ttier={} radius={} inner={} outer={} reach={} placement={}",
                g.tier, n(g.radius), n(g.inner()), n(g.outer()), n(g.reach()), n(g.placement_radius())
            ));
        }
        let g = Geometry::new(15);
        for i in 0..g.tier {
            let p = g.center(i, 1.0);
            out.push(format!("slot.16.{i}\tangle={} x={} y={}", deg(g.angle_of_slot(i)), n(p.dx), n(p.dy)));
        }
        for i in 0..g.tier {
            out.push(format!("scale.16.target7.{i}\t{}", n(g.scale(i, Some(7)))));
        }
        let c7 = g.center(7, g.scale(7, Some(7)));
        out.push(format!("magnified.16.7\tx={} y={}", n(c7.dx), n(c7.dy)));
        if let Some(s) = g.separator_angle(3) {
            out.push(format!("separator.16.3\t{}", deg(s)));
        }
        let item = Size { width: c::FAN_ITEM_SIZE, height: c::FAN_ITEM_SIZE };
        for (k, v) in g.fan_arc(g.angle_of_slot(14), 7, item).iter().enumerate() {
            out.push(format!("fan.16.14.{k}\tx={} y={}", n(v.dx), n(v.dy)));
        }
        // The Clipboard's fan: the manager's disc, then phrase pills.
        let mut pills = vec![item];
        pills.extend(std::iter::repeat(Size { width: 84.0, height: c::PHRASE_PILL_HEIGHT }).take(7));
        for anchor_slot in [2usize, 13] {
            let anchor = g.angle_of_slot(anchor_slot);
            let (angles, radius) = g.fan_layout(anchor, &pills);
            for (k, &a) in angles.iter().enumerate() {
                let v = offset(a, radius);
                out.push(format!("pills.16.{anchor_slot}.{k}\tangle={} x={} y={}", deg(a), n(v.dx), n(v.dy)));
            }
            for (label, p) in [
                ("out", Vector { dx: -300.0, dy: -40.0 }),
                ("in", Vector { dx: -60.0, dy: 10.0 }),
                ("up", Vector { dx: -120.0, dy: -260.0 }),
            ] {
                let k = g.fan_spot_hover(p, anchor, &pills);
                out.push(format!(
                    "pillhover.16.{anchor_slot}.{label}\t{}",
                    k.map(|k| k.to_string()).unwrap_or_else(|| "none".into())
                ));
            }
        }
        // How many stand round each ring at once, wide pills and narrow.
        for tier in c::TIERS {
            let ring = Geometry::new(tier);
            for width in [52.0, 78.0, 104.0] {
                let mut many = vec![item];
                many.extend(std::iter::repeat(Size { width, height: c::PHRASE_PILL_HEIGHT }).take(60));
                let fit: Vec<String> = [1, tier / 2, tier - 2]
                    .iter()
                    .map(|&s| ring.fan_capacity(ring.angle_of_slot(s), &many).to_string())
                    .collect();
                out.push(format!("capacity.{tier}.{}\t{}", n(width), fit.join(",")));
            }
            out.push(format!("arccapacity.{tier}\t{}", ring.fan_arc_capacity(item)));
        }
        let frame = Rect { x: 0.0, y: 0.0, width: 1440.0, height: 900.0 };
        for p in [Point { x: 10.0, y: 10.0 }, Point { x: 720.0, y: 450.0 }, Point { x: 1430.0, y: 890.0 }] {
            let q = clamp(p, g.outer(), frame);
            out.push(format!("clamp.{},{}\t{},{}", n(p.x), n(p.y), n(q.x), n(q.y)));
        }
        out
    }

    #[test]
    fn the_swift_table_agrees() {
        let theirs: Vec<&str> = TABLE.lines().filter(|l| !l.is_empty()).collect();
        let mine = mine();
        assert_eq!(mine.len(), theirs.len(), "as many rows as the Mac prints");
        for (m, t) in mine.iter().zip(theirs.iter()) {
            assert_eq!(m, t);
        }
    }

    #[test]
    fn aiming_and_hovering() {
        let g = Geometry::new(15);
        let all = vec![true; g.tier];
        assert_eq!(g.aim(Vector { dx: 10.0, dy: 0.0 }, &all), None, "inside the dead zone means nothing");
        assert_eq!(g.aim(Vector { dx: 60.0, dy: 0.0 }, &all), Some(4), "a flick to the right means 3 o'clock");
        let mut holed = all.clone();
        holed[4] = false;
        assert_eq!(g.aim(Vector { dx: 60.0, dy: 0.0 }, &holed), Some(3), "an empty slot is skipped for its neighbour");
        assert_eq!(g.hover(Vector { dx: g.outer() + c::STICKY_REACH + 1.0, dy: 0.0 }, &all), None);
        let item = Size { width: 44.0, height: 44.0 };
        let seven = g.fan_arc(PI / 2.0, 7, item);
        assert_eq!(g.fan_hover(seven[5], PI / 2.0, 7, item), Some(5), "the fan item under the pointer, by angle");
        assert_eq!(g.fan_hover(Vector { dx: 10.0, dy: 0.0 }, PI / 2.0, 7, item), None, "inside the ring is not the fan");
        assert!(g.is_beyond_cancel(Vector { dx: g.outer() + c::CANCEL_BEYOND + 1.0, dy: 0.0 }));
    }

    #[test]
    fn a_ring_in_a_corner_still_fans_out_on_screen() {
        let g = Geometry::new(15);
        let frame = Rect { x: 0.0, y: 0.0, width: 1440.0, height: 900.0 };
        let placed = clamp(Point { x: 5.0, y: 5.0 }, g.placement_radius(), frame);
        let item = Size { width: c::FAN_ITEM_SIZE, height: c::FAN_ITEM_SIZE };
        let half = c::FAN_ITEM_SIZE * c::FAN_ANCHOR_SCALE / 2.0;
        for slot in 0..g.tier {
            for v in g.fan_arc(g.angle_of_slot(slot), 7, item) {
                assert!(placed.x + v.dx - half >= frame.x && placed.y + v.dy - half >= frame.y);
            }
        }
    }
}
