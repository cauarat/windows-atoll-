// The app ring's tables, Windows against the Mac.
//
// `AppRingCatalog`, `AppRingGeometry`, `RadialAction` and `AppRingMascots` each
// have a hand-kept twin under windows/src/core/appRing/. The Mac prints its
// answers into tests/fixtures/app-ring/*.tsv; every row is asked again here
// and has to come back the same, to the third decimal. A ring whose slots sit
// a pixel off, or whose fan holds its buttons in another order, is a ring
// where yesterday's flick opens something else.
//
// Run by scripts/test-app-ring.sh, which supplies DIR.

import { readFileSync } from "node:fs";
import { join } from "node:path";
import {
  APP_RING, APP_RING_ACCENTS, APP_RING_ACCENT_HEX, APP_RING_LOOKS, APP_RING_LOOK_TITLE,
  APP_RING_SIDE_BUTTONS, APP_RING_SIDE_BUTTON_NUMBER,
} from "../windows/src/core/appRing/catalog.ts";
import { AppRingGeometry, clampCenter, offset } from "../windows/src/core/appRing/geometry.ts";
import {
  RADIAL_ACTIONS, RADIAL_ACTION_DEFAULTS, RADIAL_ACTION_ICON, RADIAL_ACTION_TITLE, sanitizedRadialActions,
} from "../windows/src/core/appRing/actions.ts";
import {
  MASCOT_ACTIONS, MASCOT_ACTION_ICON, MASCOT_ACTION_TITLE, MASCOT_CONTEXT, MASCOT_MUSIC,
  mascotActionKeepsOpen, mascotFan, mascotItemId, mascotSeekSymbol, mascotSlots, mascotVolume, pillIdOfItem,
  type MascotContext,
} from "../windows/src/core/appRing/mascots.ts";
import { RING_WINDOWS, notificationBadge, windowBadge } from "../windows/src/core/appRing/windows.ts";

const DIR = process.env.DIR!;
const rows = (name: string) => readFileSync(join(DIR, name), "utf8").trimEnd().split("\n").map((l) => l.split("\t"));
let failed = false;

function report(what: string, mine: string[], theirs: string[]) {
  const wrong: string[] = [];
  const n = Math.max(mine.length, theirs.length);
  for (let i = 0; i < n; i++) {
    if (mine[i] !== theirs[i]) wrong.push(`Mac: ${theirs[i] ?? "(nothing)"}\n      Win: ${mine[i] ?? "(nothing)"}`);
  }
  const ok = wrong.length === 0 && theirs.length > 0;
  console.log(`  ${ok ? "✓" : "✗"} ${what}: ${theirs.length} rows`);
  for (const w of wrong.slice(0, 6)) console.log(`      ${w}`);
  if (!ok) failed = true;
}

const n3 = (v: number) => v.toFixed(3);
const deg = (v: number) => (v * 180 / Math.PI).toFixed(3);

// ── Catalogue ────────────────────────────────────────────────────────────────
{
  const mine = [
    `iconSize\t${n3(APP_RING.iconSize)}`,
    `iconGap\t${n3(APP_RING.iconGap)}`,
    `slotPitch\t${n3(APP_RING.slotPitch)}`,
    `tiers\t${APP_RING.tiers.join(",")}`,
    `maxSlots\t${APP_RING.maxSlots}`,
    `minRadius\t${n3(APP_RING.minRadius)}`,
    `bandWidth\t${n3(APP_RING.bandWidth)}`,
    `deadZone\t${n3(APP_RING.deadZone)}`,
    `cancelBeyond\t${n3(APP_RING.cancelBeyond)}`,
    `stickyReach\t${n3(APP_RING.stickyReach)}`,
    `screenMargin\t${n3(APP_RING.screenMargin)}`,
    `runningDotInset\t${n3(APP_RING.runningDotInset)}`,
    `markerInset\t${n3(APP_RING.markerInset)}`,
    `targetScale\t${n3(APP_RING.targetScale)}`,
    `waveWidth\t${n3(APP_RING.waveWidth)}`,
    `fanAnchorScale\t${n3(APP_RING.fanAnchorScale)}`,
    `fanGap\t${n3(APP_RING.fanGap)}`,
    `fanItemSize\t${n3(APP_RING.fanItemSize)}`,
    `fanItemGap\t${n3(APP_RING.fanItemGap)}`,
    `fanArcMax\t${APP_RING.fanArcMax}`,
    `fanClearance\t${n3(APP_RING.fanClearance)}`,
    `phrasePillHeight\t${n3(APP_RING.phrasePillHeight)}`,
    `phrasePillMinWidth\t${n3(APP_RING.phrasePillMinWidth)}`,
    `phrasePillMaxWidth\t${n3(APP_RING.phrasePillMaxWidth)}`,
    `phrasePillPadding\t${n3(APP_RING.phrasePillPadding)}`,
    `quickPress\t${n3(APP_RING.quickPress)}`,
    `doublePress\t${n3(APP_RING.doublePress)}`,
    `fanDwell\t${n3(APP_RING.fanDwell)}`,
    `openResponse\t${n3(APP_RING.openResponse)}`,
    `openDamping\t${n3(APP_RING.openDamping)}`,
    `aimResponse\t${n3(APP_RING.aimResponse)}`,
    `aimDamping\t${n3(APP_RING.aimDamping)}`,
    `openScaleFrom\t${n3(APP_RING.openScaleFrom)}`,
    `closeDuration\t${n3(APP_RING.closeDuration)}`,
    `notchyActions\t${APP_RING.notchyActionsMin}-${APP_RING.notchyActionsMax}`,
    `mascotTile\t${n3(APP_RING.mascotTile)}`,
    `mascotCorner\t${n3(APP_RING.mascotCorner)}`,
    `mascotBody\t${n3(APP_RING.mascotBody)}`,
    `mascotBadge\t${n3(APP_RING.mascotBadge)}`,
    ...APP_RING_LOOKS.map((l) => `look.${l}\t${APP_RING_LOOK_TITLE[l]}`),
    ...APP_RING_ACCENTS.map((a) => `accent.${a}\t${APP_RING_ACCENT_HEX[a] ?? "system"}`),
    ...APP_RING_SIDE_BUTTONS.map((s) => `side.${s}\t${APP_RING_SIDE_BUTTON_NUMBER[s] ?? "-"}`),
  ];
  // Three fingers on a trackpad is the Mac's alone (docs/parity/README.md):
  // Windows and Linux turn that tap into the middle click the ring already hears.
  const theirs = rows("catalog.tsv").filter((r) => !r[0].startsWith("trackpad.")).map((r) => r.join("\t"));
  report("the catalogue", mine, theirs);
}

// ── Geometry ─────────────────────────────────────────────────────────────────
{
  const mine: string[] = [];
  for (const count of [1, 6, 8, 9, 12, 13, 15, 16, 20, 24, 30]) {
    const g = new AppRingGeometry(count);
    mine.push(`ring.${count}\ttier=${g.tier} radius=${n3(g.radius)} inner=${n3(g.inner)} outer=${n3(g.outer)}`
      + ` reach=${n3(g.reach)} placement=${n3(g.placementRadius)}`);
  }
  const g = new AppRingGeometry(15);
  for (let i = 0; i < g.tier; i++) {
    const c = g.center(i);
    mine.push(`slot.16.${i}\tangle=${deg(g.angleOfSlot(i))} x=${n3(c.dx)} y=${n3(c.dy)}`);
  }
  for (let i = 0; i < g.tier; i++) mine.push(`scale.16.target7.${i}\t${n3(g.scale(i, 7))}`);
  const c7 = g.center(7, g.scale(7, 7));
  mine.push(`magnified.16.7\tx=${n3(c7.dx)} y=${n3(c7.dy)}`);
  const sep = g.separatorAngle(3);
  if (sep != null) mine.push(`separator.16.3\t${deg(sep)}`);
  const item = { width: APP_RING.fanItemSize, height: APP_RING.fanItemSize };
  g.fanArc(g.angleOfSlot(14), 7, item).forEach((v, k) => mine.push(`fan.16.14.${k}\tx=${n3(v.dx)} y=${n3(v.dy)}`));
  // The Clipboard's fan: the manager's disc, then phrase pills.
  const pills = [item, ...Array.from({ length: 7 }, () => ({ width: 84, height: APP_RING.phrasePillHeight }))];
  for (const anchorSlot of [2, 13]) {
    const anchor = g.angleOfSlot(anchorSlot);
    const { angles, radius } = g.fanLayout(anchor, pills);
    angles.forEach((a, k) => {
      const v = offset(a, radius);
      mine.push(`pills.16.${anchorSlot}.${k}\tangle=${deg(a)} x=${n3(v.dx)} y=${n3(v.dy)}`);
    });
    for (const [label, p] of [["out", { dx: -300, dy: -40 }], ["in", { dx: -60, dy: 10 }],
                              ["up", { dx: -120, dy: -260 }]] as const) {
      const k = g.fanSpotHover(p, anchor, pills);
      mine.push(`pillhover.16.${anchorSlot}.${label}\t${k ?? "none"}`);
    }
  }
  // How many stand round each ring at once, wide pills and narrow.
  for (const tier of APP_RING.tiers) {
    const ring = new AppRingGeometry(tier);
    for (const width of [52, 78, 104]) {
      const many = [item, ...Array.from({ length: 60 }, () => ({ width, height: APP_RING.phrasePillHeight }))];
      const fit = [1, tier / 2, tier - 2].map((s) => ring.fanCapacity(ring.angleOfSlot(s), many));
      mine.push(`capacity.${tier}.${n3(width)}\t${fit.join(",")}`);
    }
    mine.push(`arccapacity.${tier}\t${ring.fanArcCapacity(item)}`);
  }
  const frame = { x: 0, y: 0, width: 1440, height: 900 };
  for (const p of [{ x: 10, y: 10 }, { x: 720, y: 450 }, { x: 1430, y: 890 }]) {
    const q = clampCenter(p, g.outer, frame);
    mine.push(`clamp.${n3(p.x)},${n3(p.y)}\t${n3(q.x)},${n3(q.y)}`);
  }
  report("the geometry", mine, rows("geometry.tsv").map((r) => r.join("\t")));

  // What no table row asks: aiming, hovering and the fan under the pointer.
  const all = Array.from({ length: g.tier }, () => true);
  const checks: [string, boolean][] = [
    ["a flick inside the dead zone means nothing", g.aim({ dx: 10, dy: 0 }, all) === null],
    ["a flick to the right means 3 o'clock", g.aim({ dx: 60, dy: 0 }, all) === 4],
    ["an empty slot is skipped for its neighbour",
      g.aim({ dx: 60, dy: 0 }, all.map((_, i) => i !== 4)) === 3],
    ["hovering past the ring's reach means nothing",
      g.hover({ dx: g.outer + APP_RING.stickyReach + 1, dy: 0 }, all) === null],
    ["the fan item under the pointer is found by angle",
      g.fanHover(g.fanArc(Math.PI / 2, 7, item)[5], Math.PI / 2, 7, item) === 5],
    ["inside the ring is not the fan", g.fanHover({ dx: 10, dy: 0 }, Math.PI / 2, 7, item) === null],
    ["far past the ring is \"never mind\"", g.isBeyondCancel({ dx: g.outer + APP_RING.cancelBeyond + 1, dy: 0 })],
  ];
  for (const [what, ok] of checks) {
    console.log(`  ${ok ? "✓" : "✗"} ${what}`);
    if (!ok) failed = true;
  }
}

// ── The Notchy slot's actions ────────────────────────────────────────────────
{
  const theirs = rows("actions.tsv");
  const mine = [
    ...RADIAL_ACTIONS.map((a) => `action\t${a}\t${RADIAL_ACTION_TITLE[a]}\t${RADIAL_ACTION_ICON[a]}`),
    `defaults\t${RADIAL_ACTION_DEFAULTS.join(",")}`,
    ...theirs.filter((r) => r[0] === "sanitized").map((r) => {
      const stored = r[1] === "nil" ? null : r[1] === "-" ? [] : r[1].split(",");
      return `sanitized\t${r[1]}\t${sanitizedRadialActions(stored).join(",")}`;
    }),
  ];
  report("the Notchy slot's actions", mine, theirs.map((r) => r.join("\t")));
}

// ── The mascots' fans ────────────────────────────────────────────────────────
{
  const CONTEXTS: Record<string, Partial<MascotContext>> = {
    nothing: { presence: "asleep" },
    volume: { presence: "asleep", hasVolume: true },
    playing: { hasTrack: true, hasVolume: true },
    awake: {},
    offline: { presence: "offline" },
    qr: { presence: "offline", needsQR: true },
    people: { composes: true, people: 3 },
    "people-offline": { presence: "offline", composes: true, people: 2 },
    "people-many": { composes: true, people: 9 },
    "people-none": { composes: true },
    empty: {},
    unread: { unread: 3 },
  };
  const theirs = rows("mascots.tsv");
  const mine = theirs.map((r) => {
    switch (r[0]) {
      case "action": {
        const a = MASCOT_ACTIONS.find((x) => x === r[1]);
        return a ? `action\t${a}\t${MASCOT_ACTION_TITLE[a]}\t${MASCOT_ACTION_ICON[a]}\t${mascotActionKeepsOpen(a) ? "1" : "0"}`
          : `action\t${r[1]}\t(not on Windows)`;
      }
      case "fan": {
        const context = CONTEXTS[r[2]];
        if (!context) return `fan\t${r[1]}\t${r[2]}\t(a context this test does not know)`;
        const said = mascotFan(r[1], { ...MASCOT_CONTEXT, ...context })
          .map((e) => `${e.action}${e.action === "person" ? e.index : ""}${e.available ? "" : "!"}`);
        return `fan\t${r[1]}\t${r[2]}\t${said.length ? said.join(",") : "-"}`;
      }
      case "slots": {
        const catalog = ["integration_claude", MASCOT_MUSIC, "integration_mattermost", "integration_ato",
          "integration_whatsapp", "integration_notifications"];
        const on = mascotSlots(catalog, new Set(r[1] === "-" ? [] : r[1].split(",")));
        return `slots\t${r[1]}\t${on.length ? on.join(",") : "-"}`;
      }
      case "volume":
        return `volume\t${r[1]}\t${r[2]}\t${mascotVolume(Number(r[1]), Number(r[2])).toFixed(4)}`;
      case "seek":
        return `seek\t${r[1]}\t${mascotSeekSymbol(Number(r[1]), false)}\t${mascotSeekSymbol(Number(r[1]), true)}`;
      case "id":
        return `id\t${mascotItemId(MASCOT_MUSIC)}\t${pillIdOfItem(mascotItemId(MASCOT_MUSIC)) ?? "-"}\t${pillIdOfItem("com.apple.finder") ?? "-"}`;
      default:
        return `${r[0]}\t(a row this test does not know)`;
    }
  });
  report("the mascots' fans", mine, theirs.map((r) => r.join("\t")));
  const everyAction = theirs.filter((r) => r[0] === "action").length === MASCOT_ACTIONS.length;
  console.log(`  ${everyAction ? "✓" : "✗"} Windows has every mascot action the Mac has, and no other`);
  if (!everyAction) failed = true;
}

// ── An app's windows ─────────────────────────────────────────────────────────
// The numbers the page draws the badges and the column of cards with, and
// how a badge's text is put. Where the column goes is Rust's
// (app_ring/windows.rs holds the rest of the table), and which windows
// count, and a browser's tabs, are the Mac's own.
{
  const W = RING_WINDOWS;
  const mine = [
    `card\t${n3(W.cardWidth)}x${n3(W.cardHeight)}`,
    `cardGap\t${n3(W.cardGap)}`,
    `cardCorner\t${n3(W.cardCorner)}`,
    `columnGap\t${n3(W.columnGap)}`,
    `columnCardsMax\t${W.columnCardsMax}`,
    `columnScrollInterval\t${n3(W.columnScrollInterval)}`,
    `badgeHeight\t${n3(W.badgeHeight)}`,
    `badgeOffset\t${n3(W.badgeOffset)}`,
    `badgeMax\t${W.badgeMax}`,
    `notificationHeight\t${n3(W.notificationHeight)}`,
    `notificationOffset\t${n3(W.notificationOffset)}`,
    `notificationColor\t${W.notificationColor}`,
    `minimizedOpacity\t${n3(W.minimizedOpacity)}`,
  ];
  const all = rows("windows.tsv");
  for (const r of all.filter((r) => r[0].startsWith("badge."))) {
    mine.push(`${r[0]}\t${windowBadge(Number(r[0].slice(6))) ?? "-"}`);
  }
  const labels = all.filter((r) => r[0].startsWith("notification.") && !/^notification(Height|Offset|Color)/.test(r[0]));
  for (const r of labels) mine.push(`${r[0]}\t${notificationBadge(r[0].slice("notification.".length)) ?? "-"}`);
  const named = new Set(mine.map((l) => l.split("\t")[0]));
  const theirs = all.filter((r) => named.has(r[0])).map((r) => r.join("\t"));
  report("an app's windows", mine, theirs);
}

process.exit(failed ? 1 : 0);
