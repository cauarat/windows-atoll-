#!/usr/bin/env bash
# The island's black, and the lights round it, are where the outline's own
# spring puts them at every frame (IslandSeat): laid out apart, the two were
# seen a few frames out of step, a card off its middle with a hole in the light
# on the edge of the screen. The swiftc suite renders the real seat in a real
# window; the grep keeps the black in it.
set -euo pipefail
cd "$(dirname "$0")/.."

APP=NotchBuddy/Sources/App
if ! awk '/private func slab\(/ { on = 1 } on && /outline\.fill\(Color\.black\)/ { found++ }
          !on && /outline\.fill\(Color\.black\)/ { stray++ } on && /^    }$/ { on = 0 }
          END { exit !(found == 1 && !stray) }' "$APP/IslandRootView.swift"; then
  echo "✗ the island's black is drawn outside its seat (IslandRootView.slab)"
  exit 1
fi

# The contents go with the card (IslandCardFit, on what holds them and never on
# them: put in with the card it would start at the end), and are told of the mode in the
# same breath as its size: told before it, they were laid out at the tab's size
# and sprang from there on a spring of their own.
if ! grep -qE '^ {16}\.modifier\(IslandCardFit\(shape: outline' "$APP/IslandRootView.swift" ||
   ! awk '/withAnimation\(anim\) \{/ { on = 1 } /drawnMode += newMode/ { if (on) found++; else stray++ } on && /^            }$/ { on = 0 }
          END { exit !(found == 1 && !stray) }' "$APP/IslandRootView.swift"; then
  echo "✗ the card's contents are not tied to its size (IslandRootView, drawnMode)"
  exit 1
fi

# What rests on the island is cut to it while a card opens or folds, and a card
# keeps its page until it has folded: back on Home first, the music came up in it.
if ! grep -q 'clipShape(IslandColumnClip(outline: outline, loose: state.mode == .compact && !state.foldingCard))' "$APP/IslandRootView.swift"; then
  echo "✗ the resting column is not cut to the island while a card opens (IslandColumnClip)"
  exit 1
fi
if ! awk '/case \.petit:/ { on = 1 } /case \.home:/ { on = 0 } on && /self\.setMode\(\.compact\)/ { set = NR }
          on && /self\.state\.view = / { n++; if (!set) early++ } END { exit !(set && n && !early) }' "$APP/IslandWindowController.swift"; then
  echo "✗ a closing card's page changes before it folds (IslandWindowController, .petit)"
  exit 1
fi

TEST_DIR="$(mktemp -d "${TMPDIR:-/tmp}/coucou-island-seat.XXXXXX")"
trap 'rm -rf "$TEST_DIR"' EXIT
# The outline as the island has it.
{ echo "import SwiftUI"; awk '/^struct IslandShape: Shape/ { on = 1 } on { print } on && /^}$/ { exit }' "$APP/IslandRootView.swift"; } \
  > "$TEST_DIR/IslandShape.swift"
swiftc "$APP/IslandMotion.swift" "$APP/IslandAnchor.swift" "$APP/IslandPlacement.swift" \
    "$APP/IslandTabLayout.swift" "$APP/IslandEdgeLayout.swift" "$APP/IslandSeat.swift" \
    "$TEST_DIR/IslandShape.swift" tests/IslandSeatTests.swift -o "$TEST_DIR/island-seat-tests"
"$TEST_DIR/island-seat-tests"
