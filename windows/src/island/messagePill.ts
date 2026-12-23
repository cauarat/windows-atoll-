// The pill of a message's source says what the message says.

import { PILL_FOR_SOURCE, State, type InboxMessage } from "../core/state";

/**
 * Brings the pill up to date with a message whose words changed after it
 * arrived — the transcript where "Voice message" stood. `before` is what it
 * said until now: the pill is only touched while it is still on this message,
 * since a newer one from the same source owns it otherwise.
 */
export function sayOnPill(message: InboxMessage, before: string | undefined): void {
  const task = State.tasks.find((t) => t.id === PILL_FOR_SOURCE[message.source]);
  const last = task ? task.steps.length - 1 : -1;
  if (!task || task.state !== "question" || last < 0) return;
  if (task.steps[last] !== before || before === message.body) return;
  task.steps[last] = message.body;
  State.notify();
}
