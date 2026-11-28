// Whether the system asks for less motion — one question, asked fresh each
// time since it can change under us, and importing nothing so anything can.

/** Follows the system setting; asked each time, since it can change under us. */
export function reducedMotion(): boolean {
  return typeof matchMedia === "function" && matchMedia("(prefers-reduced-motion: reduce)").matches;
}
