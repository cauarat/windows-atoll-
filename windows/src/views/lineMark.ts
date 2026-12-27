// The icon in place of the emoji the app writes in front of its own lines —
// `LineMarkIcon` on the Mac.

import { h, svg } from "./dom";
import { ICONS } from "./icons";
import { splitMark, type LineMark } from "../core/messageCopy";

const DRAW: Record<LineMark, () => SVGSVGElement> = {
  file: () => svg(ICONS.paperclip, 12),
  photo: () => svg(ICONS.photo, 12),
  voice: () => svg(ICONS.mic, 12),
  failed: () => svg(ICONS.warning, 12, { stroke: 2 }),
};

/**
 * Says `line` in `el`, its mark drawn. Untouched while the line is the same,
 * so words being selected stay selected.
 */
export function sayLine(el: HTMLElement, line: string, written?: string | null): void {
  const { mark, words } = splitMark(line, written);
  if (el.textContent === words && (el.dataset.mark ?? "") === (mark ?? "")) return;
  if (mark) el.dataset.mark = mark;
  else delete el.dataset.mark;
  el.replaceChildren(...(mark ? [h("i", { class: `line-mark ${mark}` }, DRAW[mark]())] : []), words);
}
