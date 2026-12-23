// Alt with the island in the hand: when it parts in two, where the copy may
// land, and what is said about it — IslandMitosis.swift on the Mac.

import { CarryTwin } from "../windows/src/core/carryTwin.ts";
import { HOMEWARD_S, INTO_HAND_S, SNAP_AT_S, SPLIT_S } from "../windows/src/core/mitosis.ts";

let failures = 0;
function check(label: string, got: unknown, expected: unknown) {
  const g = JSON.stringify(got), e = JSON.stringify(expected);
  if (g === e) console.log(`  ✓ ${label}`);
  else {
    console.log(`  ✗ ${label}\n    got:      ${g}\n    expected: ${e}`);
    failures++;
  }
}
const ms = (s: number) => s * 1000;
const none = new Set<string>();

console.log("one display");
let c = new CarryTwin(["a"], "a", "cursor", none);
check("Alt does nothing", [c.alt(true, 0), c.isSplit, c.flight], [null, false, null]);
check("nothing is said", [c.hint("a", false, false), c.hint("a", true, false)], [null, null]);
check("it lands as ever", c.lands("a"), true);
c.goHome(0);
check("Escape still flies it home", [c.flight?.kind, c.progress(ms(HOMEWARD_S) / 2)], ["homeward", 0.5]);
c.tick(ms(HOMEWARD_S) + 1);
check("and it gets there", c.flight, null);

console.log("two displays, one Notchy");
c = new CarryTwin(["a", "b"], "a", "cursor", none);
check("the other display is free", [...c.targets], ["b"]);
check("the words say how", c.hint("a", false, false), "hold");
check("and are quiet under the walkthrough's own", c.hint("a", false, true), null);
check("Alt parts it", [c.alt(true, 0), c.isSplit], ["split", true]);
check("held, it does not part again", c.alt(true, 10), null);
check("nothing is said over the halves", c.hint("a", true, false), null);
check("the neck snaps once", [c.tick(ms(SNAP_AT_S) - 1), c.tick(ms(SNAP_AT_S)), c.tick(ms(SNAP_AT_S) + 16)], [[], ["kick"], []]);
check("and the half is home", [c.tick(ms(SPLIT_S)), c.flight], [[], null]);
check("over home it cannot be put down", [c.lands("a"), c.stray("a"), c.hint("a", true, false)], [false, true, "elsewhere"]);
check("over the other it can", [c.lands("b"), c.stray("b"), c.hint("b", true, false)], [true, false, "here"]);
check("Alt let go joins them", [c.alt(false, 2000), c.isSplit, c.flight?.kind], ["joined", false, "intoHand"]);
check("with a jolt as they meet", c.tick(2000 + ms(INTO_HAND_S)), ["kick"]);
check("and it lands anywhere again", [c.lands("a"), c.lands("b")], [true, true]);

console.log("one on every display");
c = new CarryTwin(["a", "b"], "a", "all", none);
check("there is nowhere left", [...c.targets], []);
check("so Alt only says so", [c.alt(true, 0), c.isSplit, c.hint("a", true, false), c.hint("a", false, false)],
      [null, false, "everywhere", null]);

console.log("three displays, two chosen");
c = new CarryTwin(["a", "b", "c"], "a", "custom", new Set(["a", "b"]));
check("the third is free", [...c.targets], ["c"]);

console.log("picked up from nowhere known");
c = new CarryTwin(["a", "b"], null, "cursor", none);
check("there is no home for a half", [c.alt(true, 0), c.hint("a", false, false)], [null, null]);

console.log("less motion");
c = new CarryTwin(["a", "b"], "a", "cursor", none, () => true);
check("it parts with nothing flying", [c.alt(true, 0), c.flight, c.tick(1)], ["split", null, []]);
c.goHome(0);
check("and is home at once", c.flight, null);

console.log(failures ? `\n${failures} check(s) failed` : "\nall good");
process.exit(failures ? 1 : 0);
