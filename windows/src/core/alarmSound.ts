// The sounds the timer can ring with — port of AlarmSound.swift.
//
// Each is a WAV the Mac app ships (`/sounds/alarm-<id>.wav`, see SOUNDS_DIR in
// vite.config.ts), longer than its `loop`: what is past it is the tail, which
// rings on under the next turn, so a repeat has no seam.
//
// The names are catalogue keys and stay in English here: they are translated
// where they are drawn. scripts/test-timer.sh compares this with the Mac's.

export interface AlarmSound {
  /** Stored in the preferences, so never renamed. */
  id: string;
  name: string;
  christmas: boolean;
  /** How long one turn lasts, in seconds. */
  loop: number;
  /** How many turns are played when somebody is only listening to it. */
  turns: number;
}

const sound = (id: string, name: string, christmas: boolean, loop: number, turns: number): AlarmSound =>
  ({ id, name, christmas, loop, turns });

export const ALARM_SOUNDS: readonly AlarmSound[] = [
  sound("aurora", "Aurora", false, 5.76, 1),
  sound("crystal", "Crystal", false, 3, 2),
  sound("marimba", "Marimba", false, 4.8, 2),
  sound("digital", "Digital", false, 1, 2),
  sound("clock", "Alarm Clock", false, 2.1, 2),
  sound("arcade", "Arcade", false, 3.84, 2),
  sound("samba", "Samba", false, 4.8, 2),
  sound("rooster", "Rooster", false, 7.2, 1),
  sound("duck", "Duck", false, 2.5, 2),
  sound("microwave", "Microwave", false, 3.5, 2),
  sound("mochi", "Mochi", false, 2.6, 2),
  sound("jingle", "Jingle Bells", true, 9.6, 1),
  sound("silent", "Silent Night", true, 10.2, 1),
  sound("wish", "Merry Christmas", true, 7.8, 1),
  sound("falala", "Fa-la-la", true, 7.68, 1),
  sound("carol", "Church Bells", true, 7.68, 1),
  sound("sleigh", "Sleigh", true, 3.84, 1),
];

export const STANDARD_ALARM = "arcade";

export const alarmFile = (s: AlarmSound): string => `alarm-${s.id}`;

/** The sound with this id, or the standard one: a preference written by a
 *  newer version must still ring. */
export function alarmSound(id: string): AlarmSound {
  return ALARM_SOUNDS.find((s) => s.id === id) ?? ALARM_SOUNDS.find((s) => s.id === STANDARD_ALARM)!;
}

export const alarmGroup = (christmas: boolean): AlarmSound[] =>
  ALARM_SOUNDS.filter((s) => s.christmas === christmas);
