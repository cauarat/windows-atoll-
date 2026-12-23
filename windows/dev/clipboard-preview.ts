// Dev harness: the Clipboard Manager with a made-up backend, so the Memory tab
// (and the History behind it) can be seen and used without Tauri. Phrases live
// in this page only. `?lang=pt-BR|es|en`, `?compose=1` opens the composer.
//
// `npx vite`, then /dev/clipboard-preview.html.

import { Bridge, type ClipEntry, type MemoryPhrase } from "../src/core/bridge";
import { setLanguage } from "../src/core/i18n";

const params = new URLSearchParams(location.search);
setLanguage((params.get("lang") ?? "pt-BR") as Parameters<typeof setLanguage>[0]);

const day = 86_400_000;
let phrases: MemoryPhrase[] = [
  { id: "p1", text: "Bom dia! Tudo bem? Em que posso ajudar?", savedAt: Date.now() - 2 * day },
  { id: "p2", text: "Olá! Seu acesso à Catraca & Sistema está disponível.\nQualquer dúvida, estou à disposição.", savedAt: Date.now() - 5 * day },
  { id: "p3", text: "Obrigado pelo contato, tenha um ótimo dia!", savedAt: Date.now() - 12 * day },
];
const entries: ClipEntry[] = [{ id: "c1", kind: "text", body: "Bom dia Saúde e paz", thumb: "", thumbW: 0, thumbH: 0, bytes: 0, copiedAt: Date.now() - 12 * day, favourite: true }];
let n = 0;

Object.assign(Bridge, {
  clipboardEntries: async () => [entries, true],
  clipboardSetWatching: async () => {},
  clipboardMemory: async () => phrases,
  clipboardAddPhrase: async (text: string) => {
    const t = text.trim();
    if (!t) return false;
    phrases = [{ id: `n${n++}`, text: t, savedAt: Date.now() }, ...phrases.filter((p) => p.text !== t)];
    return true;
  },
  clipboardEditPhrase: async (id: string, text: string) => {
    const t = text.trim();
    if (!t) return false;
    phrases = phrases.map((p) => (p.id === id ? { ...p, text: t, savedAt: Date.now() } : p));
    return true;
  },
  clipboardRemovePhrase: async (id: string) => { phrases = phrases.filter((p) => p.id !== id); },
  clipboardCopyPhrase: async () => true,
  closeClipboardWindow: async () => {},
});

await import("../src/clipboard/main");
if (params.get("compose")) (document.querySelector(".new-phrase") as HTMLElement | null)?.click();
