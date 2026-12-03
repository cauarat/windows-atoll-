"""Flags closures that a @MainActor type hands to a queue that is not main.

See scripts/test-mainactor-dispatch.sh for why this exists. Two shapes cover
every way the app has actually got this wrong:

  1. DispatchSource.make*Source(..., queue: <not .main>)
  2. DispatchQueue.global(...) followed by .async / .asyncAfter / .sync

and a third guards the system callbacks the radial menu listens through,
which run on threads of their own (an event tap's, MultitouchSupport's, a
run loop that is not main's):

  3. CGEvent.tapCreate / MTRegisterContactFrameCallback / InstallEventHandler /
     AXObserverCreate / IOServiceAddMatchingNotification / CFRunLoopPerformBlock
     given a closure written in the file, rather than a free function

A fourth is not a closure at all, and traps the same way, at runtime only:

  4. Process.waitUntilExit(): it turns the run loop while it waits. On the main
     thread that runs whatever the main queue holds in the middle of the call,
     and from inside a singleton's initialiser the first of it to ask for that
     singleton is a recursive lock. Read the pipe to its end, or take the exit
     in a terminationHandler.

Only files that declare @MainActor somewhere are considered. A file with no
main-actor type in it can dispatch wherever it likes; there is no isolation to
violate. That keeps the rule narrow enough to carry no false positives today,
which matters more than catching every theoretical case: a check that cries
wolf is a check someone deletes.

A line genuinely needing a background queue says so:

    // swift-concurrency-ok: parses a 40 MB transcript, nothing captured
    DispatchQueue.global().async { heavyPureFunction() }
"""

from __future__ import annotations   # macOS ships python 3.9; `str | None` is 3.10

import re
import sys
from pathlib import Path

ALLOW = "swift-concurrency-ok:"

DISPATCH_SOURCE = re.compile(r"DispatchSource\.make\w*Source\s*\(")
QUEUE_LABEL = re.compile(r"\bqueue:\s*")
GLOBAL_QUEUE = re.compile(r"DispatchQueue\.global\s*\([^)]*\)\s*\.\s*(async|asyncAfter|sync)\b")
C_CALLBACK = re.compile(r"\b(CGEvent\.tapCreate|MTRegisterContactFrameCallback\w*|InstallEventHandler|"
                        r"AXObserverCreate\w*|IOServiceAddMatchingNotification|CFRunLoopPerformBlock)\s*\(")
SPINNING_WAIT = re.compile(r"\.waitUntilExit\s*\(")


def queue_argument(text: str) -> str | None:
    """The `queue:` argument, whole. Counts parens rather than stopping at the
    first comma, or `.global(qos: .utility)` comes back cut at its own comma."""
    m = QUEUE_LABEL.search(text)
    if not m:
        return None
    depth = 0
    out = []
    for ch in text[m.end():]:
        if ch in "([":
            depth += 1
        elif ch in ")]":
            if depth == 0:
                break
            depth -= 1
        elif ch == "," and depth == 0:
            break
        out.append(ch)
    return "".join(out).strip()


def call_takes_closure(text: str, start: int) -> bool:
    """Whether the call opening at `start` (its "(") is handed a closure: a
    brace inside its parentheses, or a trailing one right after them."""
    depth = 0
    for i in range(start, len(text)):
        ch = text[i]
        if ch == "{" and depth >= 1:
            return True
        if ch == "(":
            depth += 1
        elif ch == ")":
            depth -= 1
            if depth == 0:
                return text[i + 1:].lstrip().startswith("{")
    return False


def queue_is_main(arg: str) -> bool:
    return arg.strip() in (".main", "DispatchQueue.main")


def scan(path: Path) -> list[tuple[int, str, str]]:
    """Returns (line number, offending source, why) for one file."""
    text = path.read_text(encoding="utf-8")
    if "@MainActor" not in text:
        return []

    lines = text.splitlines()
    found = []
    for i, line in enumerate(lines):
        # The waiver sits on the line above, where it can explain itself.
        if i > 0 and ALLOW in lines[i - 1]:
            continue
        if ALLOW in line:
            continue

        if DISPATCH_SOURCE.search(line):
            # The queue: label may be on this line or a continuation of it.
            arg = queue_argument(" ".join(lines[i:i + 3]))
            if arg and not queue_is_main(arg):
                found.append((i + 1, line.strip(),
                              f"dispatch source on {arg}, not .main"))

        if GLOBAL_QUEUE.search(line):
            found.append((i + 1, line.strip(),
                          "work scheduled on DispatchQueue.global()"))

        if SPINNING_WAIT.search(line.split("//")[0]):
            found.append((i + 1, line.strip(),
                          "waitUntilExit() turns the main run loop while it waits"))

        m = C_CALLBACK.search(line)
        if m:
            # The arguments may run over several lines.
            text = "\n".join(lines[i:i + 8])
            if call_takes_closure(text, m.end() - 1):
                found.append((i + 1, line.strip(),
                              f"{m.group(1)} given a closure: it runs on the "
                              "system's thread, so make it a free function"))
    return found


def main() -> int:
    root = Path(sys.argv[1] if len(sys.argv) > 1 else "NotchBuddy/Sources/App")
    swift_files = sorted(root.rglob("*.swift"))
    if not swift_files:
        print(f"  ✗ no Swift sources under {root}")
        return 1

    failures = 0
    for path in swift_files:
        for lineno, source, why in scan(path):
            print(f"  ✗ {path}:{lineno}")
            print(f"      {source}")
            print(f"      {why}")
            failures += 1

    print("")
    if failures == 0:
        print(f"No @MainActor closure goes to a background queue, and no wait "
              f"turns the main run loop ({len(swift_files)} files checked).")
        return 0
    print(f"{failures} line(s) that hand a @MainActor closure to a background queue, "
          "or turn the main run loop while they wait.")
    print("Swift 6 traps on these at runtime, not at build time — the app just "
          "disappears.")
    print("Move the work to DispatchQueue.main (or read the pipe to its end), or "
          "waive the line with "
          f"// {ALLOW} <reason>.")
    return 1


if __name__ == "__main__":
    sys.exit(main())
