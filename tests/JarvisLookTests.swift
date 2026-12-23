// Jarvis's look: what he wears by default, what cannot be worn together, what
// is stored, and when Christmas comes off.
//
// Compiled against JarvisLook.swift and the Mochi tables alone, with no app.
// Run with scripts/test-jarvis-look.sh.

import Foundation

@main
@MainActor
enum JarvisLookTests {

    static var failures = 0

    static func check(_ condition: Bool, _ what: String) {
        print("  \(condition ? "\u{2713}" : "\u{2717}") \(what)")
        if !condition { failures += 1 }
    }

    static func same(_ a: String, _ b: String, _ what: String) {
        check(a == b, what)
        if a != b { print("      got      \(a)\n      expected \(b)") }
    }

    static func main() {
        defaults()
        rules()
        parts()
        decoding()
        summaries()
        radar()
        store()
        print(failures == 0 ? "\nAll Jarvis look tests passed." : "\n\(failures) failure(s).")
        exit(failures == 0 ? 0 : 1)
    }

    static func defaults() {
        print("The approved looks")
        let day = JarvisLook.everyday, xmas = JarvisLook.christmas
        check(day.body == "" && day.tone == "#6E747E" && day.eyes == "glossy" && day.head == "headset"
              && day.chest == "" && day.light == "#2fd8a5", "everyday: classic, dark gray, big eyes, headset, green")
        check(JarvisLook.Part.festive.allSatisfy { day[$0].isEmpty }, "everyday wears nothing of Christmas")
        var expected = day
        expected.eyes = "sleepy"; expected.festiveEyes = "treeGlasses"
        check(xmas == expected, "Christmas: the same, sleepy behind the tree glasses")
    }

    static func rules() {
        print("What cannot be worn together")
        let day = JarvisLook.everyday
        let santa = day.wearing(.festiveHead, "santaHat")
        check(santa.head == "headset" && santa.wearsHeadset, "a hat goes over the headset")
        let muffs = day.wearing(.festiveHead, "earmuffs")
        check(muffs.head == "headset" && !muffs.wearsHeadset, "the earmuffs take its place, and keep the choice")
        check(muffs.wearing(.festiveHead, "").wearsHeadset, "and it comes back when they come off")
        check(santa.wearing(.head, "crown").festiveHead.isEmpty, "a crown takes the hat off")
        check(santa.wearing(.head, "headsetXmas").festiveHead == "santaHat", "the striped headset does not")
        check(santa.wearing(.head, "").festiveHead == "santaHat", "nor does taking the headset off")
        check(day.wearing(.head, "crown").wearing(.festiveHead, "santaHat").head.isEmpty, "a hat takes the crown off")
        check(day.wearing(.head, "crown").wearing(.festiveHead, "").head == "crown", "choosing no hat leaves it on")

        let stars = day.wearing(.festiveEyes, "starEye")
        check(!stars.isWearing(.eyes, "glossy"), "star eyes replace his own")
        check(stars.wearing(.eyes, "dot").festiveEyes.isEmpty, "and come off when eyes are chosen")
        let glasses = JarvisLook.christmas
        check(glasses.isWearing(.eyes, "sleepy") && glasses.isWearing(.festiveEyes, "treeGlasses"),
              "glasses go over his own eyes")
        check(glasses.wearing(.eyes, "dot").festiveEyes == "treeGlasses", "and stay on when eyes are chosen")

        var bare = day
        bare.head = ""
        check(day.usesLight && !bare.usesLight, "the headset lights up, a bare head does not")
        check(bare.wearing(.chest, "core").usesLight && !bare.wearing(.chest, "tie").usesLight,
              "the chest light does, the bow tie does not")
        check(bare.wearing(.head, "antenna").usesLight, "the antenna does")
        check(!bare.wearing(.eyes, "screen").wearing(.festiveEyes, "coal").usesLight, "a covered screen does not")
        check(!bare.wearing(.festiveHead, "earmuffs").wearing(.eyes, "dot").usesLight, "the earmuffs do not")
    }

    static func parts() {
        print("Every choice is a part that is drawn")
        // Drawn by JarvisHeadset.swift, not by a Mochi.
        let his: Set<String> = ["headset", "headsetXmas"]
        for part in JarvisLook.Part.allCases {
            let ids = part.options.map(\.id)
            check(Set(ids).count == ids.count, "\(part.rawValue): no id twice")
            check(ids.contains(JarvisLook.everyday[part]) && ids.contains(JarvisLook.christmas[part]),
                  "\(part.rawValue): both defaults are choices")
            let lost = ids.filter { id in
                guard !id.isEmpty else { return false }
                var look = JarvisLook(eyes: "", head: "")
                look[part] = id
                let c = look.character
                switch part {
                case .eyes:           return c.eye == nil
                case .head:           return c.accessory == nil && !his.contains(id)
                case .body:           return c.shape?.rawValue != id
                case .festiveEyes:    return c.festive?.eyes != id
                case .festiveHead:    return c.festive?.head != id
                case .festiveTexture: return c.festive?.texture != id
                case .festiveExtra:   return c.festive?.extra != id
                case .chest:          return !["tie", "core", "badge"].contains(id)
                case .tone, .light:
                    return id.count != 7 || id.first != "#" || UInt64(id.dropFirst(), radix: 16) == nil
                }
            }
            check(lost.isEmpty, "\(part.rawValue): all \(ids.count) are known\(lost.isEmpty ? "" : ", but \(lost)")")
        }
        check(JarvisLook.everyday.character.festive == nil, "everyday, the Mochi underneath is not festive")
    }

    static func decode(_ json: String) -> JarvisLook? {
        try? JSONDecoder().decode(JarvisLook.self, from: Data(json.utf8))
    }

    static func decoding() {
        print("What is stored")
        var all = JarvisLook()
        for part in JarvisLook.Part.allCases { all[part] = part.options.last!.id }
        let data = try! JSONEncoder().encode(all)
        check((try? JSONDecoder().decode(JarvisLook.self, from: data)) == all, "every part survives a round trip")
        check(decode("{}") == .everyday, "nothing stored is the default")
        let mixed = decode(#"{"eyes":"laser","head":"crown","chest":7,"later":"x"}"#)
        check(mixed?.eyes == "glossy" && mixed?.chest == "" && mixed?.head == "crown",
              "an unknown part costs only itself")
        check(decode(#"{"head":""}"#)?.head == "", "no headset is a choice, not a gap")
    }

    static func summaries() {
        print("The sentence under the picture")
        let en: (String) -> String = { $0 }
        same(JarvisLook.everyday.summary(en), "Classic body, dark gray, eyes: big, operator headset, green light.", "everyday")
        same(JarvisLook.christmas.summary(en),
             "Classic body, dark gray, eyes: sleepy, operator headset, little tree glasses (Christmas), green light.", "Christmas")
        same(JarvisLook.everyday.wearing(.festiveHead, "santaHat").wearing(.chest, "badge").summary(en),
             "Classic body, dark gray, eyes: big, operator headset, J badge, Christmas hat, green light.",
             "J and Christmas keep their capitals, and Christmas is not said twice")
        same(JarvisLook.everyday.wearing(.festiveHead, "earmuffs").summary(en),
             "Classic body, dark gray, eyes: big, earmuffs (no headset) (Christmas).", "no headset, no light")
        let table = ["%@ body": "Corpo %@", "Classic": "Clássico", "Dark gray": "Cinza escuro", "eyes: %@": "olhos: %@",
                     "Big": "Grandes", "Sleepy": "Sonolentos", "Operator headset": "Fone de atendente",
                     "Little tree glasses": "Óculos de árvore", "Christmas": "Natal", "%@ (Christmas)": "%@ (Natal)",
                     "%@ light": "luz %@", "Green": "Verde"]
        let pt: (String) -> String = { table[$0] ?? $0 }
        same(JarvisLook.everyday.summary(pt), "Corpo clássico, cinza escuro, olhos: grandes, fone de atendente, luz verde.",
             "everyday, in Portuguese")
        same(JarvisLook.christmas.summary(pt),
             "Corpo clássico, cinza escuro, olhos: sonolentos, fone de atendente, óculos de árvore (Natal), luz verde.",
             "Christmas, in Portuguese")
    }

    static func radar() {
        print("The radar")
        func turned(_ pace: JarvisRadar.Pace) -> Double {
            var r = JarvisRadar()
            let from = r.spin
            r.advance(0.1, pace)
            return r.spin - from
        }
        check(abs(turned(.resting) - 0.16) < 1e-9, "1.6 rad/s at rest")
        check(abs(turned(.working) - 0.35) < 1e-9, "3.5 at work")
        check(abs(turned(.sleeping) - 0.05) < 1e-9, "0.5 asleep")
        var r = JarvisRadar(), ok = true
        for i in 0..<2000 {
            r.advance(1.0 / 60, i % 2 == 0 ? .working : .resting)
            if !(0..<(.pi * 2)).contains(r.spin) || !(0.7...1.01).contains(r.beat) { ok = false }
        }
        check(ok, "never leaves its turn or its breath")
        let still = r
        r.advance(0, .resting)
        check(r.spin == still.spin, "no time, no turn")
    }

    static func store() {
        print("The store")
        let suite = "jarvis-look-tests-\(ProcessInfo.processInfo.processIdentifier)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = JarvisLookStore(defaults: defaults)
        check(store.everyday == .everyday && store.christmas == .christmas && store.usesChristmas, "starts as approved")

        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        func day(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12) -> Date {
            utc.date(from: DateComponents(year: y, month: m, day: d, hour: h))!
        }
        func worn(_ date: Date) -> JarvisLook { store.worn(on: date, calendar: utc) }
        check(worn(day(2026, 11, 14)) == .everyday && worn(day(2026, 11, 15)) == .christmas, "Christmas starts on November 15")
        check(worn(day(2026, 12, 25)) == .christmas && worn(day(2027, 1, 6, 23)) == .christmas, "and lasts through January 6")
        check(worn(day(2027, 1, 7, 0)) == .everyday && worn(day(2027, 7, 1)) == .everyday, "then he is himself again")
        store.usesChristmas = false
        check(worn(day(2026, 12, 25)) == .everyday, "switched off, he is himself all along")

        store.everyday = store.everyday.wearing(.head, "crown")
        store.christmas = store.christmas.wearing(.festiveExtra, "scarf")
        let again = JarvisLookStore(defaults: defaults)
        check(again.everyday.head == "crown" && again.christmas.festiveExtra == "scarf" && !again.usesChristmas,
              "all three are there after a restart")
        again.reset()
        let fresh = JarvisLookStore(defaults: defaults)
        check(fresh.everyday == .everyday && fresh.christmas == .christmas && fresh.usesChristmas, "and a reset lasts too")
        defaults.set(Data("junk".utf8), forKey: JarvisLookStore.christmasKey)
        check(JarvisLookStore(defaults: defaults).christmas == .christmas, "a broken value is the default")
    }
}
