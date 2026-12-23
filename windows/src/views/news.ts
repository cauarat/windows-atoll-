// "I'm back! I learned new tricks": the way into the walkthrough of what this
// version brought. The Mac tells one story of them so far, and says so.
//
// Ports `WhatsNewCardView` (NotchBuddy/Sources/App/WhatsNewCardView.swift),
// which is built like the updater's card, the one that brought the new version:
// so this wears `.upd-`'s styles — the 108 px gutter for Mochi, a who line, one
// title, one grey line and the two buttons.

import { h, dot } from "./dom";
import { btn, card, type ViewActions, type ViewHost } from "./views";
import { WhatsNew } from "../core/whatsNew";
import { t } from "../core/i18n";

export function buildNews(actions: ViewActions): ViewHost {
  const notNow = () => {
    WhatsNew.settle();
    actions.collapse();
  };
  const body = h("div", { class: "upd-wrap" },
    h("div", { class: "upd-text" },
      h("div", { class: "upd-who" }, dot("#818CF8", 7), h("b", { text: "Notchy" }), h("span", { text: t("what's new") })),
      h("div", { class: "upd-body" },
        h("div", { class: "title upd-title", text: t("I'm back! I learned new tricks") }),
        h("div", { class: "sub upd-sub", text: t("I'll show you all of them, one by one. Want to see?") }),
        h("div", { class: "actions" },
          btn(t("Show me"), "primary", () => actions.startTour()),
          btn(t("Not now"), "secondary", notNow)))),
  );
  return { el: h("div", { class: "view news" }, card("indigo", body)), sync() {} };
}
