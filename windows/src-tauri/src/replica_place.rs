// Where a resting copy's window goes on its display (replicas.rs) — the
// resting island's footprint at that display's spot, in physical px, and how
// Wayland anchors it there.
//
// Pure, and apart from replicas.rs, so it is asserted with no display and no
// Tauri: the tests below hold a copy to the very pixels `island.rs` gives the
// live island's resting window at the same spot (`preset_origin`,
// `dock_window`, the free bar in `apply_geometry`).

use crate::anchor::{self, Align, Edge, Rect, Side, Size};

/// Where a copy's window goes inside its display's work area — what Wayland
/// needs, since it places a layer surface by its anchors and ignores
/// coordinates. The same three cases `island::apply_geometry` anchors by.
#[derive(Clone, Copy, PartialEq, Debug)]
pub enum Spot {
    /// One of the six names: against that edge, at that end or in the middle.
    Preset(Edge, Align),
    /// Anywhere: the window's origin inside the work area, logical px.
    Free { x: f64, y: f64 },
    /// Standing against a side, its top `y` logical px down the work area.
    Side { side: Side, y: f64 },
}

/// A copy's window: where it is in the display's logical px, the same in the
/// physical px every display shares, and its anchors.
#[derive(Clone, Copy, PartialEq, Debug)]
pub struct Placed {
    pub rest: Rect,
    /// x, y, width, height.
    pub frame: (i32, i32, u32, u32),
    pub spot: Spot,
    /// The window an open card has there, as the live island's own: what a copy
    /// takes for the turn of the year, and for nothing else.
    pub panel: Rect,
    pub panel_frame: (i32, i32, u32, u32),
    pub panel_spot: Spot,
}

/// A copy at `position` on a display `screen` big, with `work` its work area —
/// both in its own logical px, from its own top-left — whose top-left is at
/// `origin` in physical px, at `scale`.
pub fn place(position: &str, screen: Size, work: Rect, origin: (f64, f64), scale: f64) -> Placed {
    // The tab the page is drawing, as tall as what it holds (tab.rs): a copy
    // is the live island's footprint, so it grows with it.
    let metrics = anchor::METRICS.with_tab(crate::tab::live());
    let m = &metrics;
    let rest = anchor::resting_rect(position, screen, work, m, &anchor::RULES_PC);
    let at = anchor::panel_origin(position, screen, work, m, &anchor::RULES_PC);
    let panel = Rect { x: at.x, y: at.y, w: m.panel.w, h: m.panel.h };
    let physical = |r: Rect| {
        (
            (origin.0 + r.x * scale).round() as i32,
            (origin.1 + r.y * scale).round() as i32,
            (r.w * scale).round().max(1.0) as u32,
            (r.h * scale).round().max(1.0) as u32,
        )
    };
    let a = anchor::resolve(position, work.w, work.h, m);
    let anchored = |r: Rect| match (a.dock, a.free) {
        (Some(dock), _) => Spot::Side { side: dock.side, y: r.y - work.y },
        (None, Some(_)) => Spot::Free { x: r.x - work.x, y: r.y - work.y },
        (None, None) => Spot::Preset(a.edge, a.align),
    };
    Placed {
        rest,
        frame: physical(rest),
        spot: anchored(rest),
        panel,
        panel_frame: physical(panel),
        panel_spot: anchored(panel),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// 1080p at 100 % with a 40 px taskbar along the bottom — island.rs's.
    const SCREEN: Size = Size { w: 1920.0, h: 1080.0 };
    const WORK: Rect = Rect { x: 0.0, y: 0.0, w: 1920.0, h: 1040.0 };

    fn at(position: &str) -> Placed {
        place(position, SCREEN, WORK, (0.0, 0.0), 1.0)
    }

    /// The live island's resting bar in a named spot is `preset_origin` of
    /// the bar's size, with the 2 px over the taskbar: a copy is that bar.
    #[test]
    fn a_copy_in_a_corner_is_the_live_islands_resting_bar() {
        let p = at("bottom-right");
        assert_eq!(p.frame, (1920 - 288, 1040 - 32 - 2, 288, 32));
        assert_eq!(p.spot, Spot::Preset(Edge::Bottom, Align::Right));
        // At the top a PC's island sits against the screen's own edge.
        assert_eq!(at("top-centre").frame, (960 - 144, 0, 288, 32));
        assert_eq!(at("top-left").frame, (0, 0, 288, 32));
        assert_eq!(at("bottom-left").spot, Spot::Preset(Edge::Bottom, Align::Left));
    }

    /// Docked, it is the tab alone — `dock_window`'s, without the handle a
    /// copy has no use for: nothing carries a copy.
    #[test]
    fn a_docked_copy_is_the_tab_against_its_side() {
        let p = at("left:0.5");
        // The tab's top is half a tab above the middle of the work area: the
        // default tab, Mochi and the "+", is 56 × 152.
        assert_eq!(p.frame, (0, 520 - 76, 56, 152));
        assert_eq!(p.spot, Spot::Side { side: Side::Left, y: 444.0 });
        let p = at("right:0.5");
        assert_eq!(p.frame, (1920 - 56, 444, 56, 152));
        // Near the bottom it stops where the live tab stops.
        assert_eq!(at("left:1").frame, (0, 1040 - 152, 56, 152));
    }

    /// Dropped out in the open, it is the bar centred where it was put: the
    /// free bar `apply_geometry` makes of the same point.
    #[test]
    fn a_dropped_copy_is_the_bar_where_it_was_put() {
        let p = at("free:0.4,0.5");
        assert_eq!(p.frame, (768 - 144, 520 - 16, 288, 32));
        assert_eq!(p.spot, Spot::Free { x: 624.0, y: 504.0 });
        // Near the top it hugs the edge, flush.
        assert_eq!(at("free:0.4,0.02").frame.1, 0);
    }

    /// On a display beside the main one, at 200 %: its own corner, in that
    /// display's pixels, from that display's origin.
    #[test]
    fn a_copy_on_another_display_at_two_x_lands_in_its_corner() {
        let screen = Size { w: 1280.0, h: 720.0 };
        let work = Rect { x: 0.0, y: 0.0, w: 1280.0, h: 696.0 };
        let p = place("bottom-left", screen, work, (1920.0, 0.0), 2.0);
        assert_eq!(p.frame, (1920, (696.0 * 2.0 - 64.0 - 4.0) as i32, 576, 64));
        // A taskbar along the top moves a dock's anchor, which counts from the
        // work area, and not its place on the screen.
        let work = Rect { x: 0.0, y: 48.0, w: 1280.0, h: 672.0 };
        let p = place("left:0.5", screen, work, (1920.0, 0.0), 2.0);
        assert_eq!(p.spot, Spot::Side { side: Side::Left, y: 336.0 - 76.0 });
        assert_eq!(p.frame.1, ((48.0 + 336.0 - 76.0) * 2.0) as i32);
    }

    /// For the turn of the year a copy opens as the live island does: in the
    /// 760 × 700 window `island.rs` gives an open card at the same spot, which
    /// always holds the resting one, so what rests is redrawn where it was.
    #[test]
    fn an_open_copy_has_the_live_islands_panel_at_its_spot() {
        let p = at("top-centre");
        assert_eq!(p.panel_frame, (960 - 380, 0, 760, 700));
        assert_eq!(p.panel_spot, p.spot);
        // Over the taskbar by the same 2 px as the bar.
        assert_eq!(at("bottom-right").panel_frame, (1920 - 760, 1040 - 2 - 700, 760, 700));
        // Against its side, centred on the tab.
        let p = at("right:0.5");
        assert_eq!(p.panel_frame, (1920 - 760, 520 - 350, 760, 700));
        assert_eq!(p.panel_spot, Spot::Side { side: Side::Right, y: 170.0 });
        for name in [
            "top-left", "top-centre", "top-right", "bottom-left", "bottom-centre", "bottom-right",
            "left:0", "left:0.3", "left:1", "right:0", "right:0.551", "right:1", "free:0.4,0.5",
            "free:0.02,0.02", "free:0.98,0.98", "free:0.5,0.9",
        ] {
            let p = at(name);
            let (r, w) = (p.rest, p.panel);
            assert!(
                r.x >= w.x && r.y >= w.y && r.max_x() <= w.max_x() && r.max_y() <= w.max_y(),
                "{name}: {r:?} is not inside {w:?}"
            );
        }
        // In a display's own pixels, from its own corner.
        let screen = Size { w: 1280.0, h: 720.0 };
        let work = Rect { x: 0.0, y: 0.0, w: 1280.0, h: 696.0 };
        let p = place("bottom-left", screen, work, (1920.0, 0.0), 2.0);
        assert_eq!(p.panel_frame, (1920, -12, 1520, 1400));
    }
}
