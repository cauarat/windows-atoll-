// The page of the little window beside the island (src-tauri/src/aside.rs): the
// words of the walkthrough, the map of the displays, or the menu of a right
// click. It draws what the island's page sends, in the user's language already,
// and says what was pressed. It reads no settings and keeps nothing.

import "../style.css";
import { Bridge, onOwnEvent, type AsideKind, type AsideShown } from "../core/bridge";
import { ASIDE_ROOM } from "./room";
import { viewOf, type AsideView } from "./view";

/** Shown by Rust once it says it has drawn; a moment later it comes in, so
 *  that the coming in is seen. */
const SEEN_MS = 60;

async function main() {
  const root = document.getElementById("root");
  if (!root) return;
  root.style.cssText = `position:absolute;inset:${ASIDE_ROOM}px`;
  document.addEventListener("contextmenu", (e) => e.preventDefault());

  let kind: AsideKind | null = null;
  let view: AsideView | null = null;
  let up = false;
  let told = false;

  const draw = (shown: AsideShown | null) => {
    if (!shown) return;
    told = true;
    if (!shown.on) {
      up = false;
      view?.show(false);
      return;
    }
    if (shown.kind !== kind || !view) {
      const of = kind = shown.kind;
      view = viewOf(of, (name) => void Bridge.asidePress(of, name));
      root.replaceChildren(view.el);
      up = false;
    }
    view.update(shown.state);
    if (up) return;
    up = true;
    const now = view;
    void Bridge.asideDrawn().then(() => window.setTimeout(() => {
      if (up && view === now) now.show(true);
    }, SEEN_MS));
  };

  // The room for its shadow takes the mouse as well: a click there is a click
  // beside it.
  document.addEventListener("pointerdown", (e) => {
    if (kind && kind !== "tour" && !(e.target instanceof Node && view?.el.contains(e.target))) {
      void Bridge.asidePress(kind, "away");
    }
  });

  // Listened to before asking, and the answer is only drawn if nothing newer came first.
  await onOwnEvent<AsideShown>("aside-state", draw);
  const boot = await Bridge.asideBoot();
  if (!told) draw(boot);
}

void main();
