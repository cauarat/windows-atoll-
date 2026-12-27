// Settings window — boot only: load the preferences into the store, build the
// shell (sidebar + detail pane, as the Mac's SettingsView), register a render
// function per pane. Each pane lives in ./panes/<pane>.ts.

import "./settings.css";
import { Hydration } from "../core/hydrationStore";
import { Jarvis } from "../core/jarvisStore";
import { boot, loadStore } from "./store";
import { listenForSections, mountShell, registerPane, selectSection } from "./shell";
import { setJarvisHere, setRingAvailable } from "./sections";
import { Bridge } from "../core/bridge";
import * as general from "./panes/general";
import * as activePills from "./panes/activePills";
import * as island from "./panes/island";
import { renderRadial, setRingTriggers } from "./panes/radial";
import * as chat from "./panes/chat";
import * as integrations from "./panes/integrations";
import * as characters from "./panes/characters";
import * as hydration from "./panes/hydration";
import * as jarvis from "./panes/jarvis";

async function main() {
  // First, so a deep link that arrives while the window boots is kept.
  listenForSections();
  await loadStore();

  // Hydration keeps its own state, in localStorage, which this window shares
  // with the island. "settings": it reads and writes, and arms no reminder.
  Hydration.load("settings");
  // And Jarvis his, the same way: only the island asks him for news.
  Jarvis.load("settings", boot.jarvis);
  setJarvisHere(boot.jarvis);
  // "Answer the questions" on the island: the island asks through the store,
  // and Rust's "settings-section" brings this pane up as well. Either order
  // ends on the questions' first screen.
  Hydration.onSetupAsked = () => {
    hydration.askHydrationSetup();
    selectSection("hydration");
  };

  // Asked before the sidebar is drawn: the Radial menu row is there only
  // where the ring can be opened. No answer (a browser preview) changes nothing.
  const ring = await Bridge.ringAvailable();
  if (ring != null) setRingAvailable(ring);
  // And how it is opened there, which decides the rows its pane has.
  const triggers = ring ? await Bridge.ringTriggers() : null;
  if (triggers) setRingTriggers(triggers);

  registerPane("general", general.render);
  registerPane("activepills", activePills.render);
  registerPane("island", island.render);
  registerPane("radial", renderRadial);
  registerPane("chat", chat.render);
  registerPane("integrations", integrations.render);
  registerPane("characters", characters.render);
  registerPane("hydration", hydration.render);
  registerPane("jarvis", jarvis.render);

  mountShell(document.getElementById("settings-root")!);
}

void main();
