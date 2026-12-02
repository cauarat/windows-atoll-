// Writing to somebody new: the page's rules against the Mac's.
//
// `ComposeRules` (NotchBuddy/Sources/App/MessageCompose.swift) and
// `windows/src/core/compose.ts` are a hand-kept pair, and what they decide is
// who a message goes to. These are tests/MessageComposeTests.swift's own
// assertions, asked of the TypeScript: a name that ranks differently, or a
// face with other initials, is the drift this is here to catch.
//
// Run by scripts/test-message-compose.sh.

import {
  PEOPLE_ON_FAN, SEARCH_DEBOUNCE, SEARCH_MIN_CHARS, filtered, holdsCard, initials, rank, whatsappRecents, writesOnCard,
} from "../windows/src/core/compose.ts";

let failures = 0;
function check(what: string, ok: boolean) {
  console.log(`${ok ? "  ✓" : "  ✗"} ${what}`);
  if (!ok) failures += 1;
}
const same = (a: unknown, b: unknown) => JSON.stringify(a) === JSON.stringify(b);

console.log("\nWhich card a picked person is written to on");
check("Mattermost writes on the direct card", writesOnCard("mattermost"));
check("and so does Ato", writesOnCard("ato"));
check("WhatsApp keeps the list's card", !writesOnCard("whatsapp"));

console.log("\nWhat holds the island open");
check("a card to write on, with nothing on it yet, does not", !holdsCard(true, false, false));
check("…not even with the cursor in it, which it has from the start", !holdsCard(true, false, true));
check("words on it do", holdsCard(true, true, true));
check("…whoever has the cursor", holdsCard(true, true, false));
check("a reply is held by its cursor", holdsCard(false, false, true));
check("…and not without it", !holdsCard(false, false, false));
check("words left on a card that is not up hold nothing", !holdsCard(false, true, false));

console.log("\nA face without a picture");
check("first and last name", initials("Ana Maria Souza") === "AS");
check("one word gives its first two letters", initials("Max") === "MA");
check("a handle is a word", initials("joao.pedro") === "JP");
check("accents are kept, case is not", initials("érica óliver") === "ÉÓ");
check("punctuation and brackets are skipped", initials("Max, ( Toletus - RN1320 )") === "MR");
check("nothing to read gives a question mark", initials("  — ") === "?");

console.log("\nWho answers to what was typed");
check("the start of the name is best", rank("Ana Souza", "@asouza", "an") === 0);
check("then the start of another word", rank("Ana Souza", "@asouza", "sou") === 1);
check("then the handle, with or without its @", rank("Ana Souza", "@asz", "asz") === 2 && rank("Ana Souza", "@asz", "@asz") === 2);
check("then anywhere", rank("Mariana", "", "ria") === 3);
check("accents and case do not count", rank("Érica", "", "eri") === 0);
check("no match is no match", rank("Ana", "@ana", "bia") === null);
check("nothing typed matches nobody", rank("Ana", "", "  ") === null);
const person = (name: string, detail = "") => ({ name, detail });
const people = [person("Mariana Lima"), person("Ana Souza"), person("Bianca", "@ana.b"), person("Joana"), person("Caio")];
check("best first, the given order among equals",
  same(filtered(people, "ana").map((p) => p.name), ["Ana Souza", "Bianca", "Mariana Lima", "Joana"]));

console.log("\nWhatsApp: the chats that wrote during this run");
const t = 1_000_000_000;
const arrivals = [
  { chat: "Mãe", messageId: "m1", timestampMs: t },
  { chat: "Trabalho", messageId: "m2", timestampMs: t + 60_000 },
  { chat: "Mãe", messageId: "m3", timestampMs: t + 120_000 },
  { chat: "", messageId: "m4", timestampMs: t + 180_000 },
];
const chats = whatsappRecents(arrivals);
check("each chat once, newest first", same(chats.map((c) => c.chat), ["Mãe", "Trabalho"]));
check("with the message it last arrived by", chats[0]?.messageId === "m3");
check("a summary notification is nobody's chat", !chats.some((c) => c.chat === ""));
check("the limit is the fan's", whatsappRecents(arrivals, 1).length === 1);

console.log("\nThe numbers");
check("a fan of people still fits the arc with its three buttons", PEOPLE_ON_FAN + 3 <= 9);
check("a search waits for two letters and a pause", SEARCH_MIN_CHARS === 2 && SEARCH_DEBOUNCE > 0.1 && SEARCH_DEBOUNCE < 0.6);

console.log(failures === 0 ? "\nAll passed." : `\n${failures} failed.`);
process.exit(failures === 0 ? 0 : 1);
