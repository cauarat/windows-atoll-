import Foundation

/// Resting island dimensions, using a physical notch only when the screen has one.
///
/// `Equatable` on purpose: it is published, and SwiftUI only redraws when the
/// value it is watching actually compares different.
struct IslandScreenGeometry: Equatable {
    static let fallbackNotchWidth: CGFloat = 184
    private static let noNotchWidth: CGFloat = 80
    private static let noNotchHeight: CGFloat = 24

    let hasNotch: Bool
    let width: CGFloat
    let height: CGFloat

    /// `notchHeightOverride` and `plainHeightOverride` are the user's chosen
    /// resting heights, in points, or nil to measure the screen as before.
    ///
    /// They are separate because the two cases are not the same problem. On a
    /// notched screen the bar hangs below a fixed physical cutout, so only its
    /// height is anyone's to choose. On a screen without one there is nothing to
    /// match, and the measured 80 × 24 is a small thing to find with a pointer —
    /// which is why the height is worth raising and why the width goes up with
    /// it, keeping the resting bar's proportions rather than stretching it.
    init(screenWidth: CGFloat, safeAreaTop: CGFloat,
         auxiliaryLeftWidth: CGFloat?, auxiliaryRightWidth: CGFloat?,
         menuBarHeight: CGFloat,
         notchHeightOverride: CGFloat? = nil,
         plainHeightOverride: CGFloat? = nil) {
        hasNotch = safeAreaTop > 0
        if hasNotch {
            if let left = auxiliaryLeftWidth, let right = auxiliaryRightWidth {
                let measuredWidth = screenWidth - left - right
                width = measuredWidth > 0 && measuredWidth < screenWidth
                    ? measuredWidth : Self.fallbackNotchWidth
            } else {
                width = Self.fallbackNotchWidth
            }
            // Never shorter than the cutout, or the notch would show above it.
            height = max(safeAreaTop, notchHeightOverride ?? safeAreaTop)
        } else {
            let measured = min(Self.noNotchHeight, menuBarHeight)
            height = plainHeightOverride ?? measured
            // At the measured height this is exactly the 80 pt it always was.
            width = Self.noNotchWidth * (height / Self.noNotchHeight)
        }
    }
}

/// Shared by the compact view and the greeting's collapse destination.
///
/// The resting island is a bar lying along the top or bottom of the screen, or
/// — docked against a side — the same bar standing up as a tab. Taller than it
/// is wide means standing up: Mochi goes to the top of the tab and what the bar
/// keeps on its right goes underneath him.
struct IslandRestingLayout: Equatable {
    let width: CGFloat
    let height: CGFloat

    /// Standing up, as a docked tab.
    var isVertical: Bool { height > width }

    /// How thick the bar is, whichever way it stands.
    var thickness: CGFloat { isVertical ? width : height }

    /// 20 pt in a measured bar, as it has always been, and bigger only once the
    /// bar is taller than any Mac actually measures — a chosen height. Below
    /// 38 pt this is exactly `min(20, height - 6)`, so nothing that ships moves.
    var botDiameter: CGFloat { min(max(20, thickness - 18), max(0, thickness - 6)) }
    var botCenterY: CGFloat { botCenter.y }
    var miniGridScale: CGFloat { min(1, max(0, thickness - 4) / 28) }
    var miniGridCenterX: CGFloat { contentCenter.x }

    /// Where Mochi sits: 40 pt in from the bar's left end, or near the top of a tab.
    var botCenter: CGPoint {
        isVertical ? CGPoint(x: width / 2, y: thickness / 2 + 6)
                   : CGPoint(x: 40, y: height / 2)
    }

    /// Where the bar's right-hand side goes — the mini grid, the timer, the
    /// glass of water: 40 pt in from the right end, or near the bottom of a tab.
    var contentCenter: CGPoint {
        isVertical ? CGPoint(x: width / 2, y: height - thickness / 2 - 6)
                   : CGPoint(x: width - 40, y: height / 2)
    }
}
