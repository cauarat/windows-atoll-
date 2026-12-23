#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR="$(mktemp -d "${TMPDIR:-/tmp}/coucou-jarvis-look-parity.XXXXXX")"
trap 'rm -rf "$TEST_DIR"' EXIT

# Loudly failed rather than silently passed: a check that quietly stops running
# is worse than no check at all.
NODE_MAJOR="$(node --version 2>/dev/null | sed 's/^v\([0-9]*\).*/\1/')"
if [ -z "${NODE_MAJOR:-}" ] || [ "$NODE_MAJOR" -lt 22 ]; then
    echo ""
    echo "  ! node 22+ not found — the Jarvis look parity suite did NOT run."
    exit 1
fi

# The Swift half: everything JarvisLook.swift decides, one line each, in an
# order tests/jarvis-look-parity.ts walks too.
cat > "$TEST_DIR/main.swift" <<'SWIFT'
import Foundation

func say(_ fields: String...) { print(fields.joined(separator: "\t")) }
func ids(_ look: JarvisLook) -> String {
    JarvisLook.Part.allCases.map { "\($0.rawValue)=\(look[$0])" }.joined(separator: " ")
}

for part in JarvisLook.Part.allCases {
    say("part", part.rawValue, part.isFestive ? "festive" : "everyday", part.title)
    for option in part.options { say("option", part.rawValue, option.id, option.name, option.tile) }
}
say("default", "everyday", ids(.everyday))
say("default", "christmas", ids(.christmas))

// Every option of every part over both defaults, and then every option again
// over each of those: every pair of parts meets.
func every(_ base: JarvisLook) -> [JarvisLook] {
    JarvisLook.Part.allCases.flatMap { part in
        part.options.map { var look = base; look[part] = $0.id; return look }
    }
}
let singles = [JarvisLook.everyday, .christmas].flatMap(every)
for look in singles.flatMap(every) {
    let c = look.character, f = c.festive
    let worn = JarvisLook.Part.allCases.map { part in
        part.options.map { look.isWearing(part, $0.id) ? "1" : "0" }.joined()
    }.joined(separator: " ")
    let character = [c.accessory?.rawValue, c.eye?.rawValue, c.shape?.rawValue, f?.head, f?.eyes, f?.texture, f?.extra]
        .map { $0 ?? "-" }.joined(separator: ":")
    say("rules", ids(look), "\(look.usesLight) \(look.wearsHeadset)", worn, character, look.summary { $0 })
}
for look in singles {
    for part in JarvisLook.Part.allCases {
        for option in part.options { say("wearing", ids(look), part.rawValue, option.id, ids(look.wearing(part, option.id))) }
    }
}

let catalog = try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: "i18n/catalog.json"))) as! [String: Any]
let languages = Set(catalog.values.compactMap { $0 as? [String: String] }.flatMap(\.keys)).sorted()
for language in languages {
    for look in singles {
        say("summary", language, ids(look), look.summary { (catalog[$0] as? [String: String])?[language] ?? $0 })
    }
}

for json in try String(contentsOfFile: CommandLine.arguments[1], encoding: .utf8).split(separator: "\n") {
    let look = try? JSONDecoder().decode(JarvisLook.self, from: Data(json.utf8))
    say("decode", String(json), ids(look ?? .everyday), ids(look ?? .christmas))
}

// Nothing is ever set, so nothing is written.
let store = JarvisLookStore(defaults: UserDefaults(suiteName: "jarvis-look-parity-\(UUID().uuidString)")!)
var gregorian = Calendar(identifier: .gregorian)
gregorian.timeZone = .current
for year in [2026, 2028] {
    for month in 1...12 {
        for day in gregorian.range(of: .day, in: .month, for: gregorian.date(from: DateComponents(year: year, month: month))!)! {
            for (hour, minute) in [(0, 0), (23, 59)] {
                let date = gregorian.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
                say("season", "\(year) \(month) \(day) \(hour) \(minute)", "\(store.wearsChristmas(on: date, calendar: gregorian))")
            }
        }
    }
}

func radar(_ name: String, _ radar: JarvisRadar) {
    say("radar", name, String(format: "%.9f %.9f", radar.spin, radar.beat))
}
for (name, pace) in [("resting", JarvisRadar.Pace.resting), ("working", .working), ("sleeping", .sleeping)] {
    var turning = JarvisRadar()
    radar(name, turning)
    for i in 1...300 { turning.advance(Double(i % 4) / 100, pace); radar(name, turning) }
}
SWIFT

cat > "$TEST_DIR/stored.txt" <<'STORED'
{}
null
[]
"headset"
7
{"eyes":"dot"}
{"eyes":"laser","head":"crown"}
{"eyes":7,"tone":null,"light":"#5ACBE2"}
{"tone":"#6e747e","light":"#2FD8A5","chest":"badge"}
{"festiveEyes":"treeGlasses","eyes":"","head":""}
{"body":"frog","tone":"#77716B","eyes":"screen","head":"headsetXmas","chest":"core","light":"#9D8CFF","festiveHead":"santaHat","festiveEyes":"wreathGlasses","festiveTexture":"sweater","festiveExtra":"beard","hat":"new"}
{"body":["frog"],"chest":{"id":"tie"},"festiveExtra":true,"festiveHead":"halo"}
STORED

swiftc -swift-version 6 NotchBuddy/Sources/App/EyeShape.swift \
    NotchBuddy/Sources/App/MochiShape.swift \
    NotchBuddy/Sources/App/MochiCharacter.swift \
    NotchBuddy/Sources/App/JarvisLook.swift \
    "$TEST_DIR/main.swift" -o "$TEST_DIR/dump"
"$TEST_DIR/dump" "$TEST_DIR/stored.txt" > "$TEST_DIR/swift.tsv"

SWIFT_DUMP="$TEST_DIR/swift.tsv" STORED="$TEST_DIR/stored.txt" \
    node --no-warnings --experimental-strip-types --import ./tests/extensionless.mjs tests/jarvis-look-parity.ts
