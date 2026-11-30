// The symbols a fan's buttons wear. The tables carry the Mac's SF Symbol
// names (they are compared with the Mac's, name for name); this is where a
// name becomes a drawing here.
//
// Borrowed where the island already draws the same symbol — the transport
// from the Now Playing card's glyphs, the rest from the header's icons — and
// drawn on the same 24 grid where it does not.

import { ICONS } from "../views/icons";
import { svg } from "../views/dom";
import {
  backwardGlyph, forwardGlyph, glyphSvg, pauseGlyph, playGlyph, skipGlyph, type Glyph,
} from "../views/npGlyphs";

/** Drawn here: symbols nothing else in the app shows. All on a 24 × 24 grid. */
const PATHS: Record<string, string> = {
  // capsule.fill: the Mac's is a fat pill, 21.6 by 16.1 at 17 pt — drawn to
  // those proportions, since stretching a thin one would flatten its ends.
  "capsule.fill": "M9.25 3.95h5.5a8.05 8.05 0 0 1 0 16.1h-5.5a8.05 8.05 0 0 1 0-16.1z",
  // playpause.fill: a play triangle and the two bars, 25 by 13.1 on the Mac.
  "playpause.fill": "M0 5.7l10.6 6.3L0 18.3V5.7zM13.9 5.7h3.3v12.6h-3.3V5.7zm6.8 0H24v12.6h-3.3V5.7z",
  // speaker.minus.fill and speaker.plus.fill: the cone, and the sign beside it
  "speaker.minus.fill": "M3 9.2h3.6L11.4 5.4v13.2L6.6 14.8H3V9.2zM14 11.1h7v1.8h-7v-1.8z",
  "speaker.plus.fill": "M3 9.2h3.6L11.4 5.4v13.2L6.6 14.8H3V9.2zM14 11.1h2.6V8.5h1.8v2.6H21v1.8h-2.6v2.6h-1.8v-2.6H14v-1.8z",
  // tray.full.fill: a tray with paper in it
  "tray.full.fill": "M6.2 4h11.6l3.2 8.2V18a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2v-5.8L6.2 4zm1.2 1.8l-.9 2.3h11l-.9-2.3H7.4zm-1.5 3.9l-.9 2.3h3.9l.5 1.3a1.6 1.6 0 0 0 1.5 1h2.2a1.6 1.6 0 0 0 1.5-1l.5-1.3H19l-.9-2.3H5.9z",
  // qrcode: three finder squares and a scatter
  "qrcode": "M3 3h8v8H3V3zm2 2v4h4V5H5zm8-2h8v8h-8V3zm2 2v4h4V5h-4zM3 13h8v8H3v-8zm2 2v4h4v-4H5zm8-2h2.5v2.5H13V13zm5.5 0H21v2.5h-2.5V13zM15.5 15.5h3v3h-3v-3zM13 18.5h2.5V21H13v-2.5zm5.5 0H21V21h-2.5v-2.5z",
  // checkmark.circle
  "checkmark.circle": "M12 2.5a9.5 9.5 0 1 1 0 19 9.5 9.5 0 0 1 0-19zm0 1.8a7.7 7.7 0 1 0 0 15.4 7.7 7.7 0 0 0 0-15.4zm4.1 4.6l1.3 1.25-6.1 6.35-3.6-3.5 1.25-1.3 2.3 2.25 4.85-5.05z",
  // square.and.pencil
  "square.and.pencil": "M5 5h7.2v1.8H5.6a.6.6 0 0 0-.6.6v11a.6.6 0 0 0 .6.6h11a.6.6 0 0 0 .6-.6v-6.6H19V19a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V7a2 2 0 0 1 2-2zm13.3-2.3l3 3-8.4 8.4-3.6.6.6-3.6 8.4-8.4z",
  // person.fill
  "person.fill": "M12 3.2a4.3 4.3 0 1 1 0 8.6 4.3 4.3 0 0 1 0-8.6zM4 20.4c0-3.6 3.6-6.2 8-6.2s8 2.6 8 6.2v.4H4v-.4z",
  // wifi.slash: the mark on a disconnected mascot's tile — three arcs, a
  // dot and the stroke through them. Stroked, not filled.
  "wifi.slash": "M2.5 9a14.2 14.2 0 0 1 19 0M5.7 12.5a9.4 9.4 0 0 1 12.6 0M8.9 16a4.7 4.7 0 0 1 6.2 0M12 19.5h.01M4.2 3.2l15.6 17.6",
  // minus.rectangle: a minimised window's row in the list of an app's windows.
  "minus.rectangle": "M4 5h16a2 2 0 0 1 2 2v10a2 2 0 0 1-2 2H4a2 2 0 0 1-2-2V7a2 2 0 0 1 2-2zM3.8 6.8v10.4h16.4V6.8H3.8zM7.5 11.1h9v1.8h-9z",
};

/** Symbols the island's own icon set already has. */
const BORROWED: Record<string, string> = {
  "doc.on.clipboard": ICONS.clipboard,
  "timer": ICONS.timer,
  "forward.fill": ICONS.forward,
  "backward.fill": ICONS.backward,
  "play.fill": ICONS.play,
  "pause.fill": ICONS.pause,
  "speaker.wave.2": ICONS.speakerOn,
  "gearshape": ICONS.gear,
  "sparkles": ICONS.sparkles,
  "arrow.clockwise": ICONS.refresh,
};

/** Outlined rather than filled: drawn as a stroke. */
const STROKED = new Set(["arrow.clockwise", "wifi.slash"]);

/**
 * How much larger than "the 24 grid in a box `size` across" each drawing has
 * to be for its ink to be the size of the Mac's symbol — across, then down.
 *
 * Measured, not judged: the Mac's ink from SwiftUI's own rendering of each
 * symbol at 17 pt medium, these drawings' from the page at the same size.
 * An SF Symbol is often wider than its point size (a capsule at 17 pt is
 * 21.6 across), so a grid squeezed into the point size came out at four
 * fifths of the Mac's, or less.
 */
const FIT: Record<string, [number, number]> = {
  "capsule.fill": [24 / 17, 24 / 17],
  "playpause.fill": [25 / 17, 25 / 17],
  "speaker.minus.fill": [1.61, 1.61],
  "speaker.plus.fill": [1.61, 1.61],
  "tray.full.fill": [1.55, 1.27],
  "arrow.clockwise": [1.3, 1.3],
  "doc.on.clipboard": [1.25, 1.25],
  "timer": [1.155, 1.155],
  "gearshape": [1.154, 1.154],
  "qrcode": [1.216, 1.216],
  "checkmark.circle": [1.267, 1.267],
  "square.and.pencil": [1.287, 1.287],
  "person.fill": [1.21, 1.21],
  "speaker.wave.2": [1.225, 1.225],
  "sparkles": [1.13, 1.13],
};
/** The same for the transport, borrowed at the Now Playing card's own sizes. */
const FIT_TRANSPORT = 23.4 / 17.25;
const FIT_SKIP = 17.1 / 13.9;

function centred(g: Glyph, box: number, scale = 1): HTMLElement {
  const wrap = document.createElement("span");
  wrap.className = "ring-glyph";
  wrap.style.width = `${box}px`;
  wrap.style.height = `${box}px`;
  if (scale !== 1) wrap.style.transform = `scale(${scale})`;
  wrap.append(glyphSvg(g));
  return wrap;
}

/**
 * The drawing for a symbol name, `size` pixels across, inked in the current
 * colour. A name nothing here knows draws nothing, as the Mac's disc stays
 * empty for a button without a symbol.
 */
export function ringGlyph(symbol: string, size = 18): Element {
  // The skips carry their distance: "goforward.10", "gobackward" for any
  // distance the Mac has no numbered dial for.
  const skip = /^go(forward|backward)(?:\.(\d+))?$/.exec(symbol);
  // The borrowed transport is drawn at the Now Playing card's own sizes,
  // which are the fan's 17: any other size is that, scaled.
  const k = size / 17;
  if (skip) return centred(skipGlyph(skip[2] ? Number(skip[2]) : null, skip[1] === "forward"), size + 4, FIT_SKIP * k);
  if (symbol === "play.fill") return centred(playGlyph(), size, k);
  if (symbol === "pause.fill") return centred(pauseGlyph(), size, k);
  if (symbol === "forward.fill") return centred(forwardGlyph(), size + 2, FIT_TRANSPORT * k);
  if (symbol === "backward.fill") return centred(backwardGlyph(), size + 2, FIT_TRANSPORT * k);
  const path = PATHS[symbol] ?? BORROWED[symbol];
  if (!path) {
    const none = document.createElement("span");
    none.className = "ring-glyph";
    return none;
  }
  const el = STROKED.has(symbol) ? svg(path, size, { stroke: 2 }) : svg(path, size);
  const [across, down] = FIT[symbol] ?? [1, 1];
  el.setAttribute("width", String(size * across));
  el.setAttribute("height", String(size * down));
  if (across !== down) el.setAttribute("preserveAspectRatio", "none");
  return el;
}
