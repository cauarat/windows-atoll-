// Where everything on the app ring sits, and which slot a flick means — the
// twin of NotchBuddy/Sources/App/Radial/AppRingGeometry.swift, held to it by
// tests/app-ring-parity.ts over tests/fixtures/app-ring/geometry.tsv.
//
// Conventions, the same everywhere the ring is drawn or aimed:
// - angles in radians, clockwise from 12 o'clock;
// - vectors in a y-down frame, so a slot at 3 o'clock sits at (+r, 0) and one
//   at 6 o'clock at (0, +r).

import { APP_RING } from "./catalog";

export interface Vec { dx: number; dy: number }
export interface Point { x: number; y: number }
export interface Rect { x: number; y: number; width: number; height: number }
export interface Size { width: number; height: number }

const TAU = 2 * Math.PI;

/** The smallest tier that holds `count`, capped at the largest. */
export function tierFor(count: number): number {
  return APP_RING.tiers.find((t) => t >= count) ?? APP_RING.maxSlots;
}

export function offset(angle: number, distance: number): Vec {
  return { dx: distance * Math.sin(angle), dy: -distance * Math.cos(angle) };
}

/** The angle of a vector, clockwise from 12 o'clock, in [0, 2π). */
export function angleOf(v: Vec): number {
  let a = Math.atan2(v.dx, -v.dy);
  if (a < 0) a += TAU;
  return a;
}

export const lengthOf = (v: Vec): number => Math.hypot(v.dx, v.dy);

export function angularGap(a: number, b: number): number {
  const d = Math.abs(a - b) % TAU;
  return Math.min(d, TAU - d);
}

/**
 * Moves a centre just enough for the ring to stay `screenMargin` inside
 * `frame`. Any frame works, so long as both axes run the same way as `p`.
 */
export function clampCenter(p: Point, outer: number, frame: Rect): Point {
  const m = outer + APP_RING.screenMargin;
  const x = frame.width >= 2 * m
    ? Math.min(Math.max(p.x, frame.x + m), frame.x + frame.width - m) : frame.x + frame.width / 2;
  const y = frame.height >= 2 * m
    ? Math.min(Math.max(p.y, frame.y + m), frame.y + frame.height - m) : frame.y + frame.height / 2;
  return { x, y };
}

export class AppRingGeometry {
  readonly tier: number;
  readonly radius: number;

  constructor(slotCount: number) {
    this.tier = tierFor(slotCount);
    this.radius = Math.max(APP_RING.minRadius, this.tier * APP_RING.slotPitch / TAU);
  }

  get inner(): number { return this.radius - APP_RING.bandWidth / 2; }
  get outer(): number { return this.radius + APP_RING.bandWidth / 2; }
  get step(): number { return TAU / this.tier; }

  angleOfSlot(i: number): number { return i * this.step; }

  /** A slot's centre. A magnified icon grows outward from the ring's inner edge. */
  center(slot: number, scale = 1): Vec {
    return offset(this.angleOfSlot(slot), this.radius + (scale - 1) * APP_RING.iconSize / 2);
  }

  runningDot(slot: number): Vec {
    return offset(this.angleOfSlot(slot), this.radius - APP_RING.runningDotInset);
  }

  marker(slot: number): Vec {
    return offset(this.angleOfSlot(slot), this.inner - APP_RING.markerInset);
  }

  /** Where the separator crosses the band: half a slot before the first slot of the end group. */
  separatorAngle(endCount: number): number | null {
    if (endCount <= 0 || endCount >= this.tier) return null;
    return (this.tier - endCount) * this.step - this.step / 2;
  }

  // Aiming

  /** The occupied slot nearest an angle. Ties go to the lower index. */
  nearestSlot(a: number, occupied: readonly boolean[]): number | null {
    let best: number | null = null;
    let bestGap = Infinity;
    for (let i = 0; i < Math.min(this.tier, occupied.length); i++) {
      if (!occupied[i]) continue;
      const gap = angularGap(a, this.angleOfSlot(i));
      if (gap < bestGap - 1e-9) {
        best = i;
        bestGap = gap;
      }
    }
    return best;
  }

  /** The slot a flick means: past the dead zone, the occupied slot nearest the direction of travel. */
  aim(v: Vec, occupied: readonly boolean[]): number | null {
    if (lengthOf(v) <= APP_RING.deadZone) return null;
    return this.nearestSlot(angleOf(v), occupied);
  }

  /** Hovering in click mode: measured from the ring's centre, out to a little past its edge. */
  hover(fromCenter: Vec, occupied: readonly boolean[]): number | null {
    const d = lengthOf(fromCenter);
    if (d <= APP_RING.deadZone || d >= this.outer + APP_RING.stickyReach) return null;
    return this.nearestSlot(angleOf(fromCenter), occupied);
  }

  /** Far enough past the ring that letting go means "never mind". */
  isBeyondCancel(fromCenter: Vec): boolean {
    return lengthOf(fromCenter) > this.outer + APP_RING.cancelBeyond;
  }

  // Magnification

  /** Slots apart, the short way round. */
  slotDistance(i: number, j: number): number {
    const d = Math.abs(i - j) % this.tier;
    return Math.min(d, this.tier - d);
  }

  /** The Dock's magnification: the target at `targetScale`, its neighbours on a wave. */
  scale(slot: number, target: number | null): number {
    if (target == null) return 1;
    const d = this.slotDistance(slot, target);
    const wave = Math.exp(-Math.pow(d / APP_RING.waveWidth, 2));
    return 1 + (APP_RING.targetScale - 1) * wave;
  }

  // Fans

  private fanRadius(item: Size): number {
    return this.outer + APP_RING.fanGap + item.height / 2;
  }

  /** Item centres on an arc outside the ring, centred on `anchor`. */
  fanArc(anchor: number, count: number, item: Size): Vec[] {
    if (count <= 0) return [];
    const rf = this.fanRadius(item);
    const pitch = (item.width + APP_RING.fanItemGap) / rf;
    return Array.from({ length: count }, (_, k) => offset(anchor + (k - (count - 1) / 2) * pitch, rf));
  }

  /** The fan item a pointer means, by angle, once it is past the ring. */
  fanHover(fromCenter: Vec, anchor: number, count: number, item: Size): number | null {
    if (count <= 0 || lengthOf(fromCenter) <= this.outer) return null;
    const rf = this.fanRadius(item);
    const pitch = (item.width + APP_RING.fanItemGap) / rf;
    const a = angleOf(fromCenter);
    let best: number | null = null;
    let bestGap = Infinity;
    for (let k = 0; k < count; k++) {
      const gap = angularGap(a, anchor + (k - (count - 1) / 2) * pitch);
      if (gap < bestGap - 1e-9) {
        best = k;
        bestGap = gap;
      }
    }
    // Past the last item by more than half a pitch is not "the last item".
    return bestGap <= pitch * 0.75 ? best : null;
  }

  /**
   * Centres for a fan whose items are not all the same size — the Clipboard's
   * phrase pills. They stand on one circle, so the row reads as one curve, and
   * neighbours keep the same gap: side by side where the arc runs across,
   * stacked where it runs down.
   */
  fanSpots(anchor: number, sizes: readonly Size[]): Vec[] {
    const { angles, radius } = this.fanLayout(anchor, sizes);
    return angles.map((a) => offset(a, radius));
  }

  /** Which of those items a pointer means, by angle, once it is past the ring. */
  fanSpotHover(fromCenter: Vec, anchor: number, sizes: readonly Size[]): number | null {
    if (sizes.length === 0 || lengthOf(fromCenter) <= this.outer) return null;
    const { angles, radius } = this.fanLayout(anchor, sizes);
    const a = angleOf(fromCenter);
    let best: number | null = null;
    let bestGap = Infinity;
    angles.forEach((ak, k) => {
      const gap = angularGap(a, ak);
      if (gap < bestGap - 1e-9) {
        best = k;
        bestGap = gap;
      }
    });
    if (best == null) return null;
    const k: number = best;
    // Half way to the farther neighbour, and a little past the ends.
    const left = k > 0 ? angularGap(angles[k], angles[k - 1]) : 0;
    const right = k + 1 < angles.length ? angularGap(angles[k], angles[k + 1]) : 0;
    const own = Math.max(sizes[k].width, sizes[k].height) / radius;
    return bestGap <= Math.max(left, right, own) * 0.75 ? k : null;
  }

  /**
   * The items' angles, and the one radius they all stand on: far enough out
   * that the item reaching furthest in still clears the ring by `fanGap`.
   * Spacing depends on where along the ring the run lies, so a few passes let
   * it settle.
   */
  fanLayout(anchor: number, sizes: readonly Size[]): { angles: number[]; radius: number } {
    if (sizes.length === 0) return { angles: [], radius: this.outer + APP_RING.fanGap };
    let angles = sizes.map(() => anchor);
    let radius = this.outer + APP_RING.fanGap;
    for (let pass = 0; pass < 6; pass++) {
      radius = this.outer + APP_RING.fanGap + Math.max(...sizes.map((s, k) => inward(s, angles[k])));
      const rel = [0];
      for (let k = 1; k < sizes.length; k++) {
        const chord = spacing(sizes[k - 1], sizes[k], (angles[k - 1] + angles[k]) / 2);
        rel.push(rel[k - 1] + 2 * Math.asin(Math.min(chord / (2 * radius), 1)));
      }
      const mid = (rel[0] + rel[rel.length - 1]) / 2;
      angles = rel.map((r) => anchor + r - mid);
    }
    return { angles, radius };
  }

  /**
   * How many of these items, from the first, stand round the ring at once
   * before the run comes back round and meets itself.
   */
  fanCapacity(anchor: number, sizes: readonly Size[]): number {
    let fits = 0;
    while (fits < sizes.length) {
      const run = sizes.slice(0, fits + 1);
      if (!standApart(run, this.fanSpots(anchor, run))) break;
      fits += 1;
    }
    return fits;
  }

  /** The same for a fan of equal items (`fanArc`): a full turn of them. */
  fanArcCapacity(item: Size): number {
    return Math.floor(2 * Math.PI * (this.fanRadius(item) / (item.width + APP_RING.fanItemGap)));
  }

  /**
   * Half the side of the square the ring draws in: the ring, a fan of window
   * tiles or of phrase pills, the magnified icons and their shadows.
   */
  get reach(): number {
    return this.outer + APP_RING.fanGap
      + Math.max(52 + 34, APP_RING.phrasePillMaxWidth * APP_RING.fanAnchorScale + 14);
  }

  /**
   * How far from its centre the ring needs the screen to go on: the band, and
   * a fan's depth beyond it with its focused item grown. The ring is placed by
   * this rather than by `outer`, or one opened against an edge fans out off
   * the screen.
   */
  get placementRadius(): number {
    return this.outer + APP_RING.fanGap
      + Math.max(APP_RING.fanItemSize, APP_RING.phrasePillMaxWidth) * APP_RING.fanAnchorScale;
  }
}

function standApart(sizes: readonly Size[], spots: readonly Vec[]): boolean {
  return sizes.every((a, i) => sizes.slice(0, i).every((b, j) => {
    const across = Math.abs(spots[i].dx - spots[j].dx) - (a.width + b.width) / 2;
    const down = Math.abs(spots[i].dy - spots[j].dy) - (a.height + b.height) / 2;
    return Math.max(across, down) >= APP_RING.fanClearance;
  }));
}

/** How far an upright box reaches back toward the centre from its own. */
function inward(size: Size, angle: number): number {
  return size.width / 2 * Math.abs(Math.sin(angle)) + size.height / 2 * Math.abs(Math.cos(angle));
}

/**
 * How far apart two neighbours' centres go along the arc at `angle` for
 * `fanItemGap` to stand between them across or down, whichever parts them first.
 */
function spacing(a: Size, b: Size, angle: number): number {
  const across = (a.width + b.width) / 2 + APP_RING.fanItemGap;
  const down = (a.height + b.height) / 2 + APP_RING.fanItemGap;
  const c = Math.abs(Math.cos(angle)), s = Math.abs(Math.sin(angle));
  return Math.min(c > 1e-6 ? across / c : Infinity, s > 1e-6 ? down / s : Infinity);
}
