// Picking the island up, without a pointer — the TypeScript half of
// tests/IslandGrabTests.swift, case for case and in the same words.
//
// There is no table between the two: IslandGrab is a handful of constants and
// two little state machines, so the same assertions on both sides are the
// cheaper check, and a number changed on one side only fails here by name.
//
// Run by scripts/test-island-grab.sh.

import { Gesture, HEADER_BUTTONS, HoverGate, handleZone, headerZone } from "../windows/src/core/grab.ts";

let failures = 0;
function check(got: unknown, want: unknown, what: string) {
  const g = JSON.stringify(got);
  const w = JSON.stringify(want);
  console.log(`  ${g === w ? "✓" : "✗"} ${what}${g === w ? "" : ` — got ${g}, wanted ${w}`}`);
  if (g !== w) failures++;
}

console.log("IslandGrab — where a press can pick it up");

// A 640-wide card on a MacBook whose notch is 185 wide.
const zone = headerZone(640, 185);
check(zone, { x: 227.5, y: 0, w: 185, h: 42 }, "the middle of the header, as wide as the notch");
check(zone.x >= HEADER_BUTTONS, true, "clear of the tabs on the left");
check(zone.x + zone.w <= 640 - HEADER_BUTTONS, true, "clear of the icons on the right");
check(headerZone(300, 185).w, 60, "on a narrow card it shrinks rather than cover a button");
check(headerZone(200, 185).w, 0, "…and with no room left, there is no zone");
const handle = handleZone({ w: 56, h: 152 });
check(handle.y, 152, "a tab's handle is just past its lower end");
check([handle.x, handle.w], [0, 56], "…as wide as the tab");
check(handle.h, 24, "…and reaches 24 under it");

console.log("\nIslandGrab — when a press becomes a drag");

const g = new Gesture();
check(g.move({ x: 50, y: 50 }), "none", "nothing pressed, nothing moves");
g.press({ x: 10, y: 10 });
check(g.move({ x: 13, y: 12 }), "none", "a hand that wavers stays a click");
check(g.release(), "click", "…so letting go is the click it always was");
g.press({ x: 10, y: 10 });
check(g.move({ x: 15, y: 10 }), "lift", "past four points it lifts");
check(g.move({ x: 400, y: 300 }), "none", "…once");
check(g.isCarrying, true, "…and is carried");
check(g.release(), "drop", "letting go drops it");
check(g.isActive, false, "…and the gesture is over");
check(g.release(), "none", "a release with nothing pressed is nothing");
g.press({ x: 0, y: 0 });
g.cancel();
check(g.release(), "none", "cancelled, a release is nothing");

console.log("\nIslandGrab — after the drop");

const gate = new HoverGate();
check(gate.hovering(true), true, "normally the pointer on it is over it");
check(gate.hovering(false), false, "…and a pointer elsewhere is not");
gate.afterDrop();
check(gate.hovering(true), false, "just dropped, the hand on it does not open it");
check(gate.hovering(true), false, "…however long it stays");
check(gate.hovering(false), false, "leaving does not open it either");
check(gate.hovering(true), true, "coming back does");
check(gate.hovering(false), false, "and leaving again is a leave");

console.log("\nIslandGrab — opened by a click");

const clicked = new HoverGate();
clicked.afterClickOpen();
check(clicked.awaitingPointer, true, "a click-opened card waits for the pointer");
check(clicked.hovering(false), true, "a pointer off the card still counts as on it");
check(clicked.hovering(false), true, "…however long it stays off");
check(clicked.hovering(true), true, "reaching the card ends the wait");
check(clicked.awaitingPointer, false, "…and nothing is waiting any more");
check(clicked.hovering(false), false, "leaving after that is a leave");
clicked.afterClickOpen();
clicked.folded();
check(clicked.hovering(false), false, "folded before the pointer got there, elsewhere is elsewhere");
clicked.afterDrop();
clicked.afterClickOpen();
check(clicked.quiet, false, "a click after a drop ends the quiet");
check(clicked.hovering(false), true, "…and the card it opened waits too");

console.log("\nIslandGrab — a card that changes shape as it opens");

// The island keeps a pointer that has not moved when it changes shape under
// it. A card asked for from the ring changes the island's view, so that grace
// was read as the pointer arriving, on the first frame, and the card folded
// half a second later with nobody near it.
const shaped = new HoverGate();
shaped.afterClickOpen();
check(shaped.hovering(false, true), true, "a shape that changed is not the pointer arriving");
check(shaped.awaitingPointer, true, "…so the card still waits for it");
check(shaped.hovering(false), true, "…and stays once the grace is over");
check(shaped.hovering(true), true, "the pointer arriving ends the wait");
check(shaped.hovering(false, true), true, "…after which a shape changing under it keeps it");
check(shaped.hovering(false), false, "…and leaving is leaving");

console.log("\nIslandGrab — a card to write on");

const under = new HoverGate();
under.afterClickOpen(true);
check(under.hovering(true), true, "opened under the pointer, it is on it");
check(under.hovering(true), true, "…and stays on it for as long as it rests there");
check(under.hovering(false), true, "moving off is not leaving: it never came");
check(under.hovering(false), true, "…however long it stays off");
check(under.hovering(true), true, "coming back is the visit");
check(under.hovering(false), false, "…and leaving after that is a leave");

const far = new HoverGate();
far.afterClickOpen(true);
check(far.hovering(false), true, "opened away from the pointer, it waits");
check(far.hovering(true), true, "…the pointer arriving is the visit");
check(far.hovering(false), false, "…and leaving is a leave");

const tab = new HoverGate();
tab.afterClickOpen();
check(tab.hovering(true), true, "a tab's card the pointer is already on");
check(tab.hovering(false), false, "…folds when it leaves, as before");

const gone = new HoverGate();
gone.afterClickOpen(true);
check(gone.hovering(true), true, "a card to write on, up under the pointer");
gone.folded();
gone.afterClickOpen();
check(gone.hovering(true), true, "…that folded leaves nothing for the next one: on it…");
check(gone.hovering(false), false, "…and off it is a leave");

console.log(failures === 0 ? "\nAll good." : `\n${failures} failed.`);
process.exit(failures === 0 ? 0 : 1);
