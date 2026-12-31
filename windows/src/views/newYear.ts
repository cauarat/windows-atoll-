// The turn of the year on the card: ten numbers that roll into the year, the
// wish, then what Notchy did with you, with Mochi in his party hat beside them
// — port of NewYearCardView.swift. It has the whole of the card, with no tabs
// over it (`#content.bare`) and nothing to press on it. A click puts it away.
//
// Where everything is at an instant is `face` in core/newYear.ts, and only that:
// nothing here has a transition of its own.

import { h } from "./dom";
import type { ViewActions, ViewHost } from "./views";
import { LEAD_S, YEAR_TITLE, face, type Show, type Spot } from "../core/newYear";
import { reducedMotion } from "../core/motion";
import { language, t } from "../core/i18n";
import type { Tile } from "../core/recap";
import { State } from "../core/state";
import { NewYear } from "../island/newYear";

export function buildNewYear(actions: Pick<ViewActions, "collapse">): ViewHost {
  const div = (cls: string, text = "") => h("div", { class: cls }, text);
  const numbers = Array.from({ length: LEAD_S }, (_, i) => div("ny-big", String(LEAD_S - i)));
  const year = div("ny-big", YEAR_TITLE);
  // The word before the year, which is on the strip with the numbers.
  const happy = div("ny-big", t("Happy %@", "").trim());
  const until = div("ny-sub", t("until %@", YEAR_TITLE));
  const wish = div("ny-sub", t("Have a wonderful new year"));
  const title = div("ny-sub");
  const mochi = h("div", { class: "ny-mochi", "aria-hidden": "true" });
  mochi.innerHTML = MOCHI;
  const card = h("div", { class: "ny-card" }, mochi, ...numbers, year, happy, until, wish, title);
  const el = h("div", { class: "view newYear", onclick: () => actions.collapse() }, card);

  let shown: Show | null = null;
  let words = { happy: 0, year: 0 };
  let tiles: { tile: Tile; el: HTMLElement; number: HTMLElement }[] = [];
  const count = new Intl.NumberFormat(language());

  /** What this showing has to say, which does not change while it is up. */
  const fill = (show: Show) => {
    shown = show;
    words = { happy: happy.offsetWidth, year: year.offsetWidth };
    const { recap } = NewYear;
    title.textContent = t("Your recap with Notchy since %@",
      new Intl.DateTimeFormat(language(), { day: "2-digit", month: "2-digit" }).format(recap.since));
    tiles.forEach((it) => it.el.remove());
    tiles = recap.tiles.map((tile) => {
      const number = h("b", {}), what = tile.what === "open" ? t("with Notchy open")
        : tile.value === 1 ? t("message answered") : t("messages answered");
      const box = h("div", { class: "ny-tile" }, number, h("span", {}, what));
      card.append(box);
      return { tile, el: box, number };
    });
  };

  const paint = () => {
    // Once it is over the card keeps its last word, however long somebody
    // stays on it.
    const { show, size } = NewYear;
    if (!show) return;
    if (show !== shown) fill(show);
    const on = face(show, Date.now() / 1000, {
      size, words, mochi: !State.settings.hideCharacters, tiles: tiles.length, still: reducedMotion(),
    });
    card.style.height = `${on.height}px`;
    card.style.transform = `translate(${on.left.toFixed(2)}px,${on.top.toFixed(2)}px) scale(${on.scale.toFixed(4)})`;
    numbers.forEach((number, i) => put(number, on.numbers[i]));
    put(year, on.year);
    put(happy, on.happy);
    put(until, on.until);
    put(wish, on.wish);
    put(title, on.title);
    put(mochi, on.mochi);
    mochi.classList.toggle("is-happy", on.glad);
    tiles.forEach((it, i) => {
      const spot = on.tiles[i];
      it.el.style.width = `${spot.w}px`;
      it.el.style.height = `${spot.h}px`;
      const value = count.format(Math.round(it.tile.value * spot.told));
      it.number.textContent = it.tile.what === "open" ? `${value} h` : value;
      put(it.el, spot);
    });
  };
  return { el, sync: paint, tick: paint };
}

function put(el: HTMLElement, { x, y, opacity, scale, blur }: Spot) {
  const seen = opacity > 0.002;
  if (!seen && el.style.visibility === "hidden") return;
  el.style.visibility = seen ? "" : "hidden";
  el.style.opacity = opacity.toFixed(3);
  el.style.transform = `translate(${x.toFixed(2)}px,${y.toFixed(2)}px) translate(-50%,-50%) scale(${scale.toFixed(4)})`;
  el.style.filter = blur > 0.05 ? `blur(${blur.toFixed(2)}px)` : "";
}

/** Mochi in his party hat, on a grid of 30, and 6 over it for the hat. */
const MOCHI = (() => {
  const round = (v: number) => Math.sign(v) * Math.abs(v) ** 0.62;
  const body = Array.from({ length: 60 }, (_, i) => {
    const a = (i / 60) * 2 * Math.PI;
    return `${(15 + 12.2 * round(Math.cos(a))).toFixed(2)} ${(15.4 + 9.4 * round(Math.sin(a))).toFixed(2)}`;
  });
  return `<svg viewBox="0 -6 30 36">
    <defs><linearGradient id="ny-body" x1="0" y1="0" x2="0" y2="1">
      <stop offset=".1" stop-color="#fffdf6"/><stop offset="1" stop-color="#ffd98a"/></linearGradient></defs>
    <path d="M${body.join("L")}Z" fill="url(#ny-body)"/>
    <g class="open" fill="#101114"><ellipse cx="11.8" cy="16.8" rx="1.5" ry="2.1"/><ellipse cx="18.7" cy="16.8" rx="1.5" ry="2.1"/></g>
    <path class="happy" d="M9.8 18q1.9-3.2 3.8 0M16.8 18q1.9-3.2 3.8 0" fill="none" stroke="#101114" stroke-width="1.5" stroke-linecap="round"/>
    <path d="M10.8 7.2L16.9-3.2L20.3 7.7Q15.6 9.3 10.8 7.2Z" fill="#8b6bff"/>
    <path d="M12.9 3.7l6 1M14.9.2l2.9.5" stroke="#ffcf5c" stroke-width="1.2"/>
    <circle cx="16.9" cy="-3.4" r="1.7" fill="#ff4fa3"/></svg>`;
})();
