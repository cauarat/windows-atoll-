// The desk of a plain browser (`npm run dev`): the page is one display, or with
// `?displays=2` one of two side by side, whichever the island's surface covers.
// Rust answers all of this in the app (src-tauri/src/monitors.rs).

import type { AttachedDisplay, ScreenInfo } from "../core/bridge";

export function browserDisplays(key: string): AttachedDisplay[] {
  const asked = Number(new URLSearchParams(location.search).get("displays"));
  const count = Math.min(3, Math.max(1, Math.round(asked) || 1));
  const scale = window.devicePixelRatio || 1;
  const width = window.innerWidth, height = window.innerHeight;
  return Array.from({ length: count }, (_, i) => {
    const rect = { x: i * width, y: 0, width, height };
    return {
      key: i === 0 ? key : `desk-${i + 1}`, label: `Display ${i + 1}`, primary: i === 0, scale,
      physical: { x: rect.x * scale, y: 0, width: width * scale, height: height * scale },
      logical: rect, work: rect, live: i === 0,
    };
  });
}

/** The display as the island's surface has it. */
export function screenOf(d: AttachedDisplay): ScreenInfo {
  return {
    key: d.key, x: d.logical.x, y: d.logical.y, width: d.logical.width, height: d.logical.height, scale: d.scale,
    workX: d.work.x, workY: d.work.y, workWidth: d.work.width, workHeight: d.work.height,
  };
}
