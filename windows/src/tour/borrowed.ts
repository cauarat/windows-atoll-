// The app's own things, put away while a scene shows made-up ones, and put
// back exactly as they were: the same lists and the same records, for whoever
// holds on to one, with what was in them. Pure, for the tests.

/** What a thing had in it. */
type Inside =
  | { of: "list"; value: unknown[] }
  | { of: "map"; value: [unknown, unknown][] }
  | { of: "set"; value: unknown[] }
  | { of: "record"; value: [string, PropertyDescriptor][] };

const isPlain = (x: object): boolean => {
  const proto = Object.getPrototypeOf(x) as unknown;
  return proto === Object.prototype || proto === null;
};

/** Every list and record that can be reached from `from`, once each, with what is in it now. */
function look(from: unknown, into: Map<object, Inside>) {
  if (typeof from !== "object" || from === null || into.has(from)) return;
  if (Array.isArray(from)) {
    into.set(from, { of: "list", value: [...from] });
    for (const x of from) look(x, into);
  } else if (from instanceof Map) {
    into.set(from, { of: "map", value: [...from] as [unknown, unknown][] });
    for (const [k, v] of from) {
      look(k, into);
      look(v, into);
    }
  } else if (from instanceof Set) {
    into.set(from, { of: "set", value: [...from] });
    for (const x of from) look(x, into);
  } else if (isPlain(from)) {
    const own = Object.entries(Object.getOwnPropertyDescriptors(from));
    into.set(from, { of: "record", value: own });
    for (const [, d] of own) if ("value" in d) look(d.value, into);
  }
  // Anything else, an element or something of a class, is only pointed at.
}

function putIn(thing: object, inside: Inside) {
  if (Object.isFrozen(thing)) return;
  switch (inside.of) {
    case "list": {
      const list = thing as unknown[];
      list.length = 0;
      for (const x of inside.value) list.push(x);
      break;
    }
    case "map": {
      const map = thing as Map<unknown, unknown>;
      map.clear();
      for (const [k, v] of inside.value) map.set(k, v);
      break;
    }
    case "set": {
      const set = thing as Set<unknown>;
      set.clear();
      for (const x of inside.value) set.add(x);
      break;
    }
    case "record": {
      const kept = new Set(inside.value.map(([k]) => k));
      for (const k of Object.keys(thing)) if (!kept.has(k)) delete (thing as Record<string, unknown>)[k];
      for (const [k, d] of inside.value) Object.defineProperty(thing, k, d);
    }
  }
}

/** Takes note of `owner`, and of all it holds. What it answers puts it back. `except`: fields left as they come to be. */
export function keep(owner: object, except: readonly string[] = []): () => void {
  const skip = new Set(except);
  const own = Object.entries(Object.getOwnPropertyDescriptors(owner))
    .filter(([k, d]) => !skip.has(k) && "value" in d && typeof d.value !== "function");
  const inside = new Map<object, Inside>();
  for (const [, d] of own) look(d.value, inside);
  return () => {
    for (const [thing, was] of inside) putIn(thing, was);
    const fields = owner as Record<string, unknown>;
    for (const [k, d] of own) if (fields[k] !== d.value) fields[k] = d.value;
  };
}
