import Foundation

// What becomes a Jarvis notice, when, and about whom. Every client here is made up.
@main
struct JarvisRulesTests {
    nonisolated(unsafe) static var failures = 0
    static func check(_ what: String, _ ok: Bool, _ saw: @autoclosure () -> String = "") {
        print((ok ? "  ✓ " : "  ✗ ") + what + (ok || saw().isEmpty ? "" : " — saw \(saw())"))
        if !ok { failures += 1 }
    }

    static let cal: Calendar = {
        var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "America/Sao_Paulo")!; return c
    }()
    /// Tuesday 22 December 2026.
    static func at(_ h: Int, _ m: Int = 0, day: Int = 22) -> Date {
        cal.date(from: DateComponents(year: 2026, month: 12, day: day, hour: h, minute: m))!
    }
    static func one(_ id: String, stage: String = "Aguardando contato", owners: [String] = ["Ana Souza"], audit: JarvisAudit? = nil,
                    returns: Date? = nil, tracking: String? = nil, stuck: Bool = false) -> JarvisCase {
        JarvisCase(id: id, name: "Academia \(id)", stage: stage, hex: "#5ACBE2", codes: ["XX\(id)"], system: "Facil Fit", code: "XX\(id)",
                   profile: nil, toletus: "https://t.invalid/\(id)", toletusCode: "TT\(id)", owners: owners, audit: audit,
                   returnsAt: returns, tracking: tracking, trackingStuck: stuck)
    }
    static func news(_ r: JarvisReading, _ seen: inout JarvisSeen, _ s: JarvisSettings = .init(), me: String = "Ana Souza", now: Date = at(15)) -> [JarvisNotice] {
        JarvisRules.news(r, seen: &seen, settings: s, me: me, now: now, calendar: cal).cards
    }
    static func json(_ o: Any) -> Data { try! JSONSerialization.data(withJSONObject: o) }

    static func main() {
        print("Jarvis rules — where he is")
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("notchy-permit-\(UUID().uuidString)")
        let file = folder.appendingPathComponent("jarvis-on")
        try! FileManager.default.createDirectory(at: file, withIntermediateDirectories: true)
        check("a folder of that name does not count", !JarvisPermit.given(in: folder))
        try! FileManager.default.removeItem(at: file)
        check("without the file he is not there", !JarvisPermit.given(in: folder))
        try! Data().write(to: file)
        check("an empty file is enough", JarvisPermit.given(in: folder))
        try? FileManager.default.removeItem(at: folder)
        check("without it, whatever was switched on before is off", ![nil, true, false].contains { JarvisPermit.switchedOn($0, here: false) })
        check("with it he is on until switched off", JarvisPermit.switchedOn(nil, here: true) && JarvisPermit.switchedOn(true, here: true)
              && !JarvisPermit.switchedOn(false, here: true))

        print("Jarvis rules — what is news")
        var seen = JarvisSeen()
        var r = JarvisReading(cases: [one("1"), one("2", tracking: "aguardando")], arrivals: [], faults: [], masks: [], contacted: [])
        seen.standbyDay = "2026-12-22"
        check("the first reading tells nothing", news(r, &seen).isEmpty)
        check("nor does the same one again", news(r, &seen).isEmpty)

        r.cases[0].stage = "Contrato pendente"
        var n = news(r, &seen)
        check("a change of stage is told once", n.map(\.kind) == [.stage] && n[0].detail == "Aguardando contato" && n[0].about == "Contrato pendente")
        check("and not twice", news(r, &seen).isEmpty)

        r.cases[0].audit = JarvisAudit(approved: false, when: "2026-12-22T14:00", reasons: ["a", "b"], brand: "Toletus")
        n = news(r, &seen)
        check("an audit brings its exact reasons", n.first?.reasons == ["a", "b"] && n.first?.good == false && n.first?.about == "Toletus")
        r.cases[1].tracking = "pronto"
        n = news(r, &seen)
        check("tracking acts on the Toletus record", n.first?.kind == .tracking && n.first?.code == "TT2" && n.first?.profile == "https://t.invalid/2" && n.first?.good == true)
        r.cases[1].tracking = "sem_nota"; r.cases[1].trackingStuck = true
        check("stuck tracking is told as stuck", news(r, &seen).first?.good == false)

        r.cases.append(one("3"))
        r.arrivals = [JarvisArrival(caseID: "3", name: "Academia 3", stage: "Aguardando contato", hex: "#5ACBE2", at: at(14, 50))]
        n = news(r, &seen)
        check("an arrival is one card, not an arrival and a stage", n.map(\.kind) == [.arrival], "\(n.map(\.kind))")

        r.masks = [JarvisMask(client: "XX3", at: at(14, 55))]
        n = news(r, &seen)
        check("a mask names its client", n.first?.kind == .mask && n.first?.name == "Academia 3" && n.first?.code == "XX3")

        func fault(_ id: String, _ origin: String, _ code: String = "", last: Double = 1, seen: Bool = false) -> JarvisFault {
            JarvisFault(id: id, origin: origin, tool: "copiar_mascara", code: code, message: "Não deu.", client: "XX3", last: last, seen: seen)
        }
        r.faults = [fault("a", "ferramenta"), fault("b", "vigia", "sessao_caiu:toletus"), fault("c", "tela"), fault("d", "ferramenta", seen: true)]
        n = news(r, &seen)
        check("a failed task and a dropped session are told, the page's own errors are not", n.map(\.kind) == [.task, .session], "\(n.map(\.kind))")
        check("the session says whose", n.last?.about == "Toletus")
        r.faults![0].last = 2
        check("the same task failing again is told again", news(r, &seen).map(\.kind) == [.task])

        print("Jarvis rules — a question with no answer")
        r.masks = nil; r.arrivals = nil; r.faults = nil
        check("nothing is concluded from silence", news(r, &seen).isEmpty)
        r.masks = [JarvisMask(client: "XX3", at: at(14, 55))]
        check("and what comes back is not news", news(r, &seen).isEmpty)

        print("Jarvis rules — who and when")
        func moved(_ s: JarvisSettings, owners: [String] = ["Ana Souza"], to: String = "Contrato pendente", now: Date = at(15)) -> (Int, JarvisSeen) {
            var seen = JarvisSeen(); seen.standbyDay = "2026-12-22"
            var r = JarvisReading(cases: [one("1", owners: owners)])
            _ = news(r, &seen, s, now: now)
            r.cases[0].stage = to
            return (news(r, &seen, s, now: now).count, seen)
        }
        var s = JarvisSettings()
        check("everyone's by default", moved(s, owners: ["Bruno Lima"]).0 == 1)
        s.clients = .mine
        check("only mine leaves out a colleague's", moved(s, owners: ["Bruno Lima"]).0 == 0 && moved(s).0 == 1)
        check("and nobody's", moved(s, owners: []).0 == 0)
        check("a namesake with another surname is not me", moved(s, owners: ["Ana Prado"]).0 == 0 && moved(s, owners: ["ANA"]).0 == 1)
        s.clients = .mineOrNobody
        check("mine and unassigned takes nobody's", moved(s, owners: []).0 == 1 && moved(s, owners: ["Bruno Lima"]).0 == 0)
        s = JarvisSettings()
        check("a silenced stage says nothing", moved(s, to: "Concluídos").0 == 0)
        s.rules["stage"] = .init(on: false)
        check("a kind switched off says nothing", moved(s).0 == 0)
        s.rules["stage"] = .init(on: true, term: .today, until: at(14))
        check("nor one whose term ran out", moved(s).0 == 0)
        s = JarvisSettings()
        for (what, when) in [("before the hours", at(7, 59)), ("after them", at(18)), ("on Saturday", at(15, day: 26))] {
            let (count, seen) = moved(s, now: when)
            check("\(what) it waits for the summary", count == 0 && seen.held["stage"] == 1)
        }
        s.pausedUntil = at(16)
        check("a pause holds it", moved(s).0 == 0)
        s.pausedUntil = at(14)
        check("and ends on its own", moved(s).0 == 1)

        var many = JarvisReading(cases: (1...9).map { one("\($0)") }), burst = JarvisSeen()
        burst.standbyDay = "2026-12-22"
        _ = news(many, &burst)
        for i in many.cases.indices { many.cases[i].stage = "Standby" }
        check("nine at once are five cards, the rest held", news(many, &burst).count == 5 && burst.held["stage"] == 4)

        print("Jarvis rules — once a day")
        var late = JarvisSeen()
        let standby = JarvisReading(cases: [one("1", stage: "Standby", returns: at(0, day: 20)), one("2", stage: "Standby", returns: at(0, day: 22))])
        check("not before nine", news(standby, &late, now: at(8, 30)).isEmpty)
        n = news(standby, &late, now: at(9))
        check("overdue Standby at nine, today's return is not late", n.map(\.kind) == [.standby] && n[0].count == 1)
        check("once", news(standby, &late, now: at(10)).isEmpty)
        s = JarvisSettings()
        func due(_ now: Date, _ seen: JarvisSeen = .init()) -> String { let d = JarvisRules.summaryDue(s, seen: seen, now: now, calendar: cal); return "\(d.morning)|\(d.evening)" }
        check("8h29 no, 8h30 yes, noon no", due(at(8, 29)) == "false|false" && due(at(8, 30)) == "true|false" && due(at(12)) == "false|false")
        check("17h30 is the evening's", due(at(17, 30)) == "false|true")
        var told = JarvisSeen(); told.eveningDay = "2026-12-22"
        check("told once", due(at(18), told) == "false|false")
        check("not on Sunday", due(at(8, 30, day: 27)) == "false|false")

        print("Jarvis rules — meetings")
        let m = JarvisMeeting(code: "XX1", caseID: "1", name: "A", title: "A", day: "2026-12-22", time: "14:00", starts: at(14))
        var reading = JarvisReading(meetings: [m])
        func ask(_ now: Date, _ seen: JarvisSeen = .init()) -> Int { JarvisRules.meetingsToCheck(reading, seen: seen, now: now, calendar: cal).count }
        check("asked about after it ended", ask(at(14, 30)) == 0 && ask(at(14, 40)) == 1)
        var half = JarvisSeen(); half.meetings[m.key] = "a"
        check("asked again while the recording is missing", ask(at(16), half) == 1)
        half.meetings[m.key] = "ag"
        check("and not after it came", ask(at(16), half) == 0)
        reading.meetings[0].code = ""
        check("never without a client", ask(at(16)) == 0)

        print("Jarvis rules — reading what Jarvis sends")
        check("something else is not the map", JarvisParse.graph(json(["erro": "x"]), calendar: cal) == nil && JarvisParse.graph(Data("<html>".utf8), calendar: cal) == nil)
        let node: [String: Any] = [
            "id": "n1", "painel_id": "p1", "title": "Academia Exemplo", "type": "Standby", "color": "#C4705F",
            "ids": [["id": "AB1234", "sistema": "Toletus", "link": "https://t.invalid/1"]],
            "registros": [["id": "CD5678", "sistema": "Facil Fit", "perfil": "https://f.invalid/1", "primario": true]],
            "responsaveis": [["nome": "Ana Souza"]], "standby": ["retorno_previsto": "2026-12-20"],
            "auditoria": ["veredito": "reprovado", "quando": "2026-12-22", "motivos": ["x"], "escopos": ["Toletus": "reprovado"]],
            "rastreio": ["estado": "pronto", "travado": false],
        ]
        let g = JarvisParse.graph(json(["nodes": [node, ["id": "sem painel"]], "agenda": [["id": "AB1234", "node": "n1", "dia": "2026-12-22", "hora": "14:00", "nome": "Academia Exemplo"]]]), calendar: cal)
        let c = g?.cases.first
        check("a client, its records, its owner", g?.cases.count == 1 && c?.code == "CD5678" && c?.toletusCode == "AB1234" && c?.owners == ["Ana Souza"])
        check("its audit, return and tracking", c?.audit?.reasons == ["x"] && c?.audit?.brand == "Toletus" && c?.returnsAt == at(0, day: 20) && c?.tracking == "pronto")
        check("today's meeting finds its client", g?.meetings.first?.caseID == "p1" && g?.meetings.first?.starts == at(14))
        check("no list is no answer, an empty one is", JarvisParse.masks(json([:]), calendar: cal) == nil && JarvisParse.masks(json(["mascaras": []]), calendar: cal) == [])
        check("followed up today or through a later day", JarvisParse.contacted(json(["hoje": "2026-12-22", "casos": ["a": ["hoje": "x"], "b": ["ate": "2026-12-23"], "c": ["ate": "2026-12-21"]]])) == ["a", "b"])

        let blocked = JarvisParse.graph(json(["nodes": [node], "agenda": [["titulo": "⚠️ INDISPONÍVEL ", "nome": "INDISPONÍVEL", "dia": "2026-12-22", "hora": "14:00"],
                                                                          ["titulo": "Academia Exemplo", "dia": "2026-12-22", "hora": "15:00"]]]), calendar: cal)
        check("a blocked hour is not a meeting", blocked?.meetings.map(\.time) == ["15:00"])

        print("Jarvis rules — the Standby band's copy")
        let there: [String: Any] = ["id": "n1", "painel_id": "p1", "title": "Academia Exemplo", "type": "Aguardando contato", "color": "#5ACBE2",
                                    "standby": ["retorno_previsto": "2026-12-20"], "ids": [["id": "AB1234", "sistema": "Facil Fit"]],
                                    "registros": [["id": "AB1234", "sistema": "Facil Fit", "primario": true, "perfil": "https://exemplo.test/1"]]]
        let copy: [String: Any] = ["id": "n2", "painel_id": "p1", "title": "Academia Exemplo", "type": "Standby", "color": "#C4705F",
                                   "standby_faixa": true, "etapa_real": "Aguardando contato", "standby": ["retorno_previsto": "2026-12-20"]]
        for (what, nodes) in [("copy last", [there, copy]), ("copy first", [copy, there])] {
            let c = JarvisParse.graph(json(["nodes": nodes]), calendar: cal)?.cases ?? []
            check("\(what): one client, on Standby, with the real one's profile", c.count == 1 && c[0].stage == "Standby"
                  && c[0].hex == "#C4705F" && c[0].profile == "https://exemplo.test/1")
            var seen = JarvisSeen(); seen.standbyDay = "2026-12-22"
            let r = JarvisReading(cases: c)
            _ = news(r, &seen)
            check("\(what): the same map twice says nothing", news(r, &seen).isEmpty && news(r, &seen).isEmpty && seen.held.isEmpty)
        }
        // An arrival names the client by a dot on the map; its own id is not theirs.
        let map = JarvisParse.graph(json(["nodes": [copy, there]]), calendar: cal)?.cases ?? []
        let came: [String: Any] = ["id": "arrival-1", "no": there["id"]!, "titulo": "Academia Exemplo", "etapa": "Contrato pendente", "em": "2026-12-22T14:50:00"]
        let arrivals = JarvisParse.arrivals(json(["fonte": "painel", "chegadas": [came]]), cases: map, calendar: cal) ?? []
        check("an arrival finds its client on the map", !map.isEmpty && arrivals.map(\.caseID) == map.map(\.id), "\(arrivals)")
        var met = JarvisSeen(); met.standbyDay = "2026-12-22"
        var now = JarvisReading(cases: map, arrivals: [], faults: [], masks: [], contacted: [])
        _ = news(now, &met); now.arrivals = arrivals
        let card = news(now, &met).first
        check("and its card has the client's code and profile", card?.kind == .arrival && card?.caseID == map.first?.id
              && card?.code == map.first?.code && card?.profile == "https://exemplo.test/1", "\(String(describing: card))")
        check("one that is not on the map is told all the same", JarvisParse.arrivals(json(["chegadas": [["id": "x", "no": "nowhere"]]]), cases: map, calendar: cal)?.map(\.caseID) == [""])
        check("Jarvis with no source has not looked", JarvisParse.arrivals(json(["fonte": NSNull(), "chegadas": []]), cases: map, calendar: cal) == nil)
        check("a copy on its own still counts", JarvisParse.graph(json(["nodes": [copy]]), calendar: cal)?.cases.map(\.stage) == ["Standby"])

        print("Jarvis rules — times")
        check("14h and 16h30", JarvisTime.short("14:00") == "14h" && JarvisTime.short("16:30") == "16h30")
        check("a typed time, or nothing", JarvisTime.minutes("08:30") == 510 && JarvisTime.minutes("24:00") == nil && JarvisTime.minutes("8") == nil)
        check("dates with a Z, an offset, or neither", JarvisTime.date("2026-12-22T18:00:00Z", cal) == at(15)
              && JarvisTime.date("2026-12-22T15:00:00-03:00", cal) == at(15) && JarvisTime.date("2026-12-22T15:00", cal) == at(15))
        check("settings survive being saved", (try? JSONDecoder().decode(JarvisSettings.self, from: JSONEncoder().encode(s))) == s)

        print("Jarvis rules — what may be repeated")
        for tool in ["aprovar_mascara", "criar_gem", "enviar_whatsapp", "preparar_registros", "comentar_tag"] {
            check("\(tool) is never retried from here", !JarvisRules.readOnlyTools.contains(tool))
        }
        print("Jarvis rules — the list")
        func item(_ kind: JarvisKind, _ id: String, client: String = "1", at when: Date? = nil) -> JarvisNotice {
            JarvisNotice(id: "\(kind.rawValue)|\(id)", kind: kind, caseID: client, code: "XX\(client)", at: when)
        }
        func ids(_ list: [JarvisNotice]) -> [String] { list.map(\.id) }
        var list = JarvisInbox.adding([item(.arrival, "a")], to: [], now: at(9))
        list = JarvisInbox.adding([item(.audit, "b"), item(.stage, "c", client: "2")], to: list, now: at(10))
        check("newest first, each with its hour", ids(list) == ["audit|b", "stage|c", "arrival|a"] && list.map(\.at) == [at(10), at(10), at(9)], "\(ids(list))")
        check("the same notice twice is one line", ids(JarvisInbox.adding([item(.arrival, "a")], to: list, now: at(11))) == ["arrival|a", "audit|b", "stage|c"])
        check("a later audit of the client takes the place of the first", ids(JarvisInbox.adding([item(.audit, "d")], to: list, now: at(11))) == ["audit|d", "stage|c", "arrival|a"])
        check("another client's does not", JarvisInbox.adding([item(.audit, "d", client: "3")], to: list, now: at(11)).count == 4)
        let minutes = [item(.minutes, "2026-12-22|1"), item(.minutes, "2026-12-22|2", client: "2")]
        check("the recording takes its own minutes' place", ids(JarvisInbox.adding([item(.recording, "2026-12-22|1")], to: minutes, now: at(11))) == ["recording|2026-12-22|1", "minutes|2026-12-22|2"])
        check("today's Standby takes yesterday's place", JarvisInbox.adding([item(.standby, "2026-12-22", client: "")], to: [item(.standby, "2026-12-21", client: "")], now: at(9)).count == 1)
        check("a notice with no client replaces nobody's", JarvisInbox.adding([item(.stage, "e", client: "")], to: [item(.stage, "f", client: "")], now: at(9)).count == 2)
        check("it does not grow for ever", JarvisInbox.adding((0..<80).map { item(.stage, "\($0)", client: "\($0)") }, to: list, now: at(9)).count == JarvisInbox.most)
        let draft = JarvisMask(client: "XX1", at: at(9))
        var maskSeen = JarvisSeen(); maskSeen.masksStarted = true; maskSeen.standbyDay = "2026-12-22"
        let maskReading = JarvisReading(cases: [one("1")], masks: [draft])
        check("the notice of a mask is found by its draft", news(maskReading, &maskSeen).map(\.id) == [draft.noticeID])
        check("the list survives being saved", (try? JSONDecoder().decode([JarvisNotice].self, from: JSONEncoder().encode(list))) == list)

        check("a card asks Jarvis for its client", JarvisRules.asked(JarvisRules.page(for: item(.audit, "a"))) == ["cliente": "1"])
        check("the Standby card asks for its list", JarvisRules.asked(JarvisRules.page(for: item(.standby, "a", client: ""))) == ["aba": "standby"])
        check("nothing in particular asks for the page alone", JarvisRules.asked("").isEmpty)

        func quiet(_ s: JarvisSettings, now: Date, moving n: Int = 1) -> JarvisRules.News {
            var r = JarvisReading(cases: (1...n).map { one("\($0)") }), seen = JarvisSeen()
            seen.standbyDay = JarvisTime.day(now, cal)
            _ = news(r, &seen, s, now: now)
            for i in r.cases.indices { r.cases[i].stage = "Contrato pendente" }
            return JarvisRules.news(r, seen: &seen, settings: s, me: "Ana Souza", now: now, calendar: cal)
        }
        let night = quiet(.init(), now: at(21))
        check("outside the hours it goes to the list alone", night.cards.isEmpty && night.quiet.map(\.kind) == [.stage])
        s = JarvisSettings(); s.pausedUntil = at(16)
        check("and so in a pause", quiet(s, now: at(15)).cards.isEmpty && quiet(s, now: at(15)).quiet.count == 1)
        s = JarvisSettings(); s.rules["stage"] = .init(on: false)
        check("a kind switched off is not in the list either", quiet(s, now: at(21)) == .init())
        let burstNews = quiet(.init(), now: at(15), moving: 9)
        check("of nine at once, four are only in the list", burstNews.cards.count == 5 && burstNews.quiet.count == 4)
        board()

        print("Jarvis rules — whom a button asks about")
        // One client in two systems, the second of them turned down.
        func two(_ id: String, codes: (String, String), failed: [String] = [], stage: String = "Aguardando contato") -> [String: Any] {
            let failing = Dictionary(uniqueKeysWithValues: failed.map { ($0, "reprovado") })
            return ["id": "case:\(id)", "painel_id": id, "title": "Academia \(id)", "type": stage, "color": "#5ACBE2",
                    "ids": [["id": codes.0, "sistema": "Actuar", "link": "https://a.invalid/\(id)"], ["id": codes.1, "sistema": "Facil Fit", "link": "https://f.invalid/\(id)"]],
                    "registros": [["id": codes.0, "sistema": "Actuar", "perfil": "https://a.invalid/\(id)", "primario": true]],
                    "auditoria": failed.isEmpty ? [:] as [String: Any] : ["veredito": "reprovado", "quando": "2026-12-22T14:00", "motivos": ["\(failed[0]): sem contrato"], "escopos": failing]]
        }
        let pair = JarvisParse.graph(json(["nodes": [two("p1", codes: ("AB1234", "CD5678"), failed: ["Facil Fit CD5678"]), two("p2", codes: ("EF1111", "GH2222"))]]), calendar: cal)?.cases ?? []
        let known = JarvisReading(cases: pair)
        check("Jarvis's brand is a system and a code", JarvisRecord(brand: "Facil Fit CD5678") == JarvisRecord(system: "Facil Fit", code: "CD5678")
              && JarvisRecord(brand: "Facil Fit") == JarvisRecord(system: "Facil Fit", code: "") && JarvisRecord(brand: "") == JarvisRecord(system: "", code: ""))
        check("a client keeps every record, the main one first", pair.first?.records.map(\.brand) == ["Actuar AB1234", "Facil Fit CD5678"]
              && pair.first?.records.map(\.profile) == ["https://a.invalid/p1", "https://f.invalid/p1"], "\(String(describing: pair.first?.records))")
        let turnedDown = JarvisRules.auditNotice(pair[0], pair[0].audit!)
        check("a failed audit asks about the record that failed, by its system alone", turnedDown.system == "Facil Fit" && turnedDown.code == "CD5678"
              && turnedDown.about == "Facil Fit CD5678" && turnedDown.profile == "https://f.invalid/p1", "\(turnedDown)")
        check("audited again, only what had failed", JarvisRules.toAudit(turnedDown, known).map(\.brand) == ["Facil Fit CD5678"])
        let newcomer = JarvisNotice(id: "arrival|x", kind: .arrival, caseID: "p2", code: "EF1111", system: "Actuar", name: "Academia p2")
        check("one who just arrived is audited whole", JarvisRules.toAudit(newcomer, known).map(\.brand) == ["Actuar EF1111", "Facil Fit GH2222"])
        check("and one the map does not have, by what there is", JarvisRules.toAudit(newcomer, .init()).map(\.brand) == ["Actuar EF1111"])

        func verdict(_ system: String, _ code: String, _ reasons: [String]) -> JarvisVerdict {
            JarvisVerdict(record: .init(system: system, code: code), approved: reasons.isEmpty, reasons: reasons)
        }
        let passed = JarvisRules.merged([verdict("Actuar", "EF1111", []), verdict("Facil Fit", "GH2222", [])], when: "1")
        check("two that passed are one that passed", passed.approved && passed.brand == "Actuar EF1111" && passed.reasons.isEmpty)
        let half2 = JarvisRules.merged([verdict("Actuar", "EF1111", []), verdict("Facil Fit", "GH2222", ["sem contrato", "Facil Fit GH2222: sem foto"])], when: "1")
        check("one of two is a no, with whose reasons they are", !half2.approved && half2.brand == "Facil Fit GH2222"
              && half2.reasons == ["Facil Fit GH2222: sem contrato", "Facil Fit GH2222: sem foto"], "\(half2)")
        check("a single one keeps its reasons as they came", JarvisRules.merged([verdict("Ediz", "AB1234", ["x"])], when: "1").reasons == ["x"])

        print("Jarvis rules — an arrival before the map has it")
        let early: [String: Any] = ["id": "Etapa:p:p3:1766412000", "no": "case:p3", "titulo": "MARIA EXEMPLO IJ3333", "etapa": "Aguardando contato", "em": "2026-12-22T14:50:00", "ids": ["IJ3333"]]
        let ahead = JarvisParse.arrivals(json(["fonte": "painel", "chegadas": [early]]), cases: pair, calendar: cal) ?? []
        check("it brings the client's own id and code", ahead.map(\.caseID) == ["p3"] && ahead.map(\.code) == ["IJ3333"])
        func arriving(_ s: JarvisSettings) -> (first: [JarvisNotice], then: [JarvisNotice]) {
            var seen = JarvisSeen(); seen.standbyDay = "2026-12-22"
            var r = JarvisReading(cases: pair, arrivals: [], faults: [], masks: [], contacted: [])
            _ = news(r, &seen, s); r.arrivals = ahead
            let first = news(r, &seen, s)
            r.cases.append(one("p3")); r.cases[2].owners = ["Ana Souza"]
            return (first, news(r, &seen, s))
        }
        let early1 = arriving(.init())
        check("its card can be audited all the same", early1.first.map(\.code) == ["IJ3333"] && early1.then.isEmpty, "\(early1)")
        s = JarvisSettings(); s.clients = .mine
        let early2 = arriving(s)
        check("only mine waits for the map to say whose", early2.first.isEmpty && early2.then.map(\.caseID) == ["p3"], "\(early2)")

        print("Jarvis rules — a failure of many clients")
        let faults = JarvisParse.faults(json(["itens": [
            ["id": "a", "origem": "ferramenta", "ferramenta": "auditoria_comercial", "mensagem": "Não deu.", "clientes": ["AB1234", "EF1111"], "args": ["cliente": "AB1234", "sistema": "Actuar"], "ultima": 5],
            ["id": "b", "origem": "ferramenta", "ferramenta": "auditoria_comercial", "mensagem": "Não deu.", "clientes": ["EF1111", "CD5678"], "ultimo_cliente": "EF1111", "args": ["cliente": "EF1111", "sistema": "Actuar EF1111"], "ultima": 6],
            ["id": "c", "origem": "ferramenta", "ferramenta": "x", "mensagem": "Não achei GH2222 na lista.", "clientes": ["AB1234"], "ultima": 7],
        ]])) ?? []
        check("it is about the last one", faults.map(\.client) == ["EF1111", "EF1111", "GH2222"], "\(faults.map(\.client))")
        check("and the system is only that client's", faults.map(\.system) == ["", "Actuar", ""])
        var tasks = JarvisSeen(); tasks.standbyDay = "2026-12-22"; tasks.faultsStarted = true
        let failedTask = news(JarvisReading(cases: pair, faults: [faults[1]]), &tasks)
        check("its card has the client's name and system", failedTask.map(\.name) == ["Academia p2"] && failedTask.map(\.system) == ["Actuar"] && failedTask.map(\.id) == ["task|b|6.0"], "\(failedTask)")

        print("Jarvis rules — a notice saved before the map knew")
        func saved(_ kind: JarvisKind, id: String = "x", case caseID: String = "", code: String = "", system: String = "", name: String = "", about: String = "") -> JarvisNotice {
            JarvisNotice(id: "\(kind.rawValue)|\(id)", kind: kind, caseID: caseID, code: code, system: system, name: name, about: about)
        }
        func fixed(_ n: JarvisNotice, _ r: JarvisReading) -> [String] { let n = JarvisRules.repaired(n, r); return [n.caseID, n.code, n.system] }
        check("by the client's id inside the arrival's", fixed(saved(.arrival, case: "Etapa:p:p2:1766412000", name: "Academia"), known) == ["p2", "EF1111", "Actuar"])
        check("by the code in the name", fixed(saved(.arrival, name: "MARIA GH2222"), known) == ["p2", "EF1111", "Actuar"])
        check("by a name only one has", fixed(saved(.stage, name: "academia P1"), known) == ["p1", "AB1234", "Actuar"])
        check("a whole brand kept as the system", fixed(saved(.audit, case: "p1", code: "AB1234", system: "Facil Fit CD5678", about: "Facil Fit CD5678"), known) == ["p1", "CD5678", "Facil Fit"])
        check("the wrong client of a failure", fixed(saved(.task, id: "b|6.0", case: "p1", code: "AB1234", system: "Actuar"), JarvisReading(cases: pair, faults: faults)) == ["p2", "EF1111", "Actuar"])
        check("a mask keeps its own code", fixed(saved(.mask, case: "p1", code: "CD5678"), known) == ["p1", "CD5678", "Facil Fit"])
        let stranger = saved(.arrival, code: "ZZ9999", name: "Ninguém")
        check("nobody found is left as it was", JarvisRules.repaired(stranger, known) == stranger && JarvisRules.repaired(saved(.arrival, case: "p1"), .init()) == saved(.arrival, case: "p1"))
        check("twice is the same as once", [saved(.arrival, name: "MARIA GH2222"), turnedDown, newcomer].allSatisfy { let n = JarvisRules.repaired($0, known); return JarvisRules.repaired(n, known) == n })
        check("Jarvis is never asked about nobody", JarvisRules.who(saved(.arrival, name: "MARIA")) == "MARIA" && JarvisRules.who(newcomer) == "EF1111")

        print("Jarvis rules — where Open Jarvis goes")
        check("the client, the list, or the front page", [newcomer, saved(.mask, code: "CD5678"), saved(.standby), saved(.session), saved(.task), saved(.arrival)].map(JarvisRules.page)
              == ["cliente=p2", "cliente=CD5678", "aba=standby", "aba=erros", "aba=erros", ""])

        print("Jarvis rules — the first message")
        func job(_ more: [String: Any] = [:]) -> Data {
            json(["rodando": false, "fase": "pronto", "mensagem": "Enviada, senhor.", "erro": "", "id": 7, "tipo": "auto", "cliente": "EF1111", "enviando": true,
                  "rotulo": "montar E ENVIAR para EF1111", "fila": [], "fila_parada": []].merging(more) { $1 })
        }
        func state(_ more: [String: Any] = [:], id: Int = 7) -> JarvisMessage? { JarvisParse.message(job(more), id: id) }
        let step: [String: Any] = ["rodando": true, "fase": "contato", "mensagem": "procurando o contato no Ato", "enviando": false]
        check("on its way it says the step, and can be stopped", state(step) == JarvisMessage(state: .going, words: "procurando o contato no Ato", stops: true))
        check("until the button in Ato is pressed", state(step.merging(["enviando": true]) { $1 })?.stops == false)
        check("nor is one that stops at the preview his to stop here", state(step.merging(["tipo": "preparar"]) { $1 })?.stops == false)
        check("at the end it is sent", state() == JarvisMessage(state: .sent, words: "Enviada, senhor."))
        func ended(_ error: String, pressed: Bool) -> JarvisMessage.State? { state(["fase": "erro", "erro": error, "enviando": pressed])?.state }
        check("stopped is not failed", ended("cancelado_antes_de_enviar", pressed: false) == .stopped)
        check("before the button, nothing left", ended("contato_nao_encontrado", pressed: false) == .failed && JarvisMessage.unpressed.allSatisfy { ended($0, pressed: true) == .failed })
        check("after it, nobody knows", ended("envio_sem_confirmacao", pressed: true) == .unsure && ended("demorou_demais", pressed: false) == .unsure && ended("", pressed: true) == .unsure)
        let line: [String: Any] = ["id": 6, "rodando": true, "cliente": "AB1234", "tipo": "preparar", "rotulo": "montar para AB1234", "fila": [["id": 7, "tipo": "auto", "cliente": "EF1111"]]]
        check("behind another it says which, and can be stopped", state(line) == JarvisMessage(state: .waiting, words: "montar para AB1234", stops: true))
        check("the one in front failed, and it stayed", state(["id": 6, "erro": "sem_aba", "fila_parada": [["id": 7, "tipo": "auto", "cliente": "EF1111"]]])?.state == .held)
        check("started again, he knows nothing of it", state(["id": 0, "fase": ""])?.state == .lost)
        check("another answer is no answer", JarvisParse.message(json(["error": "x"]), id: 7) == nil && JarvisParse.message(Data("oi".utf8), id: 7) == nil)

        func going(_ more: [String: Any], _ code: String = "EF1111") -> Int? { JarvisParse.sending(job(more), to: code) }
        check("one already leaving to the same client is that one", going(step) == 7 && going(line) == 7 && going(step.merging(["tipo": "enviar"]) { $1 }) == 7)
        check("and nobody else's, nor one that ended, nor a preview", going(step, "AB1234") == nil && going([:]) == nil && going(line, "AB1234") == nil && going(step, "") == nil)

        let book = json(["feitos": [
            "Actuar|EF1111": ["whatsapp": ["estado": "enviada", "em": "2026-12-21T09:14:31-03:00"], "mascara": ["em": "2026-12-22T10:00:00-03:00"]],
            "Facil Fit|GH2222": ["whatsapp": ["estado": "enviada", "em": "2026-12-22T14:00:00-03:00"]],
            "Actuar|AB1234": ["mascara": ["em": "2026-12-22T10:00:00-03:00"]],
        ]])
        check("the last one sent, by any code of the client", JarvisParse.lastSent(book, to: JarvisRules.codes(of: newcomer, known), calendar: cal) == at(14)
              && JarvisRules.codes(of: newcomer, known) == ["EF1111", "GH2222"])
        check("whatever the case it is written in", JarvisParse.lastSent(book, to: ["ef1111"], calendar: cal) != nil)
        check("none for whom none was", JarvisParse.lastSent(book, to: ["AB1234"], calendar: cal) == nil && JarvisParse.lastSent(json([:]), to: ["EF1111"], calendar: cal) == nil)
        check("Actuar's two systems share one channel", ["Actuar The New", "Actuar legado", "Facil Fit"].map(JarvisRules.channel) == ["Actuar", "Actuar", "Facil Fit"])

        print("Jarvis rules — an approved mask, all the way to the panel")
        func way(_ more: [String: Any] = [:], id: String = "975b76bd") -> JarvisPanel? {
            JarvisParse.panel(json(["id": "975b76bd", "cliente": "EF1111", "rodando": false, "fase": "preparado", "mensagem": "", "pendentes": []].merging(more) { $1 }), id: id)
        }
        func post(_ state: String, _ profile: String = "nao_foi", _ more: [String: Any] = [:]) -> [String: Any] {
            ["postagem": ["estado": state, "ficha": ["estado": profile]].merging(more) { $1 }]
        }
        // 12/28: this first answer was shown as the end, in green, and nobody looked at the work again.
        let began: [String: Any] = ["rodando": true, "fase": "iniciando", "mensagem": "Começando…"]
        check("that he began is not how it ended", way(began) == JarvisPanel(state: .going, words: "Começando…") && way(began)?.step == nil)
        check("nor is it ended while he still reads the profile", way(post("postada", "chegou").merging(["rodando": true]) { $1 })?.state == .going)
        check("posted is in the case and in the profile, both read again", way(post("postada", "chegou"))?.state == .posted)
        check("a profile he could not read is not posted, and he reads it again", way(post("postada", "nao_conferi"))?.state == .unread
              && way(post("falhou", "nao_conferi", ["conferida": true]))?.state == .unread && JarvisPanel(state: .unread).step == .check)
        check("filled in, it waits for the click in the panel", way(post("aguarda_revisao", "aguarda"))?.state == .review)
        check("with another one there, or never approved, he is asked first", way(post("outra_no_caso"))?.state == .doubt
              && way(post("aguarda_aprovacao", "aguarda"))?.state == .doubt && JarvisPanel(state: .doubt).step == .anyway)
        check("in the case alone is half the way", way(post("so_no_caso", "nao_chegou"))?.step == .post
              && way(post("so_no_caso", "nao_chegou", ["outro_escopo": true]))?.step == .anyway)
        check("what failed starts again", way(post("falhou"))?.step == .refill && way(["fase": "erro", "erro": "mascara_nao_aprovada"])?.state == .failed)
        check("an end that says nothing of the mask is not a mask posted", way()?.state == .failed && way(post("outra_coisa"))?.state == .failed)
        check("the mask's own sentence, without the rest of the work", way(["mensagem": "A máscara foi postada. 2 telefone(s) cadastrado(s).", "resumo": "2 telefone(s) cadastrado(s)"])?.words == "A máscara foi postada."
              && way(["mensagem": "A máscara foi postada.", "resumo": ""])?.words == "A máscara foi postada.")
        let todo = ["painel: revisar a máscara colada e clicar em Revisar decisão — é esse clique que a posta", "painel: Migração está sem resposta", ""]
        check("what is left by hand, and not what the card says already", way(post("aguarda_revisao").merging(["pendentes": todo]) { $1 })?.left == ["Migração está sem resposta"]
              && way(post("postada", "chegou").merging(["pendentes": todo]) { $1 })?.left.count == 2)
        check("started again, he knows nothing of it", way(["fase": "ocioso", "id": NSNull()])?.state == .lost && way(id: "outro")?.state == .lost && way(id: "")?.state == .lost)
        check("another answer is no answer", JarvisParse.panel(json(["error": "x"]), id: "975b76bd") == nil && JarvisParse.panel(Data("oi".utf8), id: "975b76bd") == nil)
        let moving = json(["id": "a1", "cliente": "EF1111", "rodando": true]), over = json(["id": "a1", "cliente": "EF1111", "rodando": false])
        check("one on its way from his own page is that one", JarvisParse.filling(moving, for: "ef1111") == "a1" && JarvisParse.filling(moving, for: "AB1234") == nil
              && JarvisParse.filling(over, for: "EF1111") == nil && JarvisParse.isRunning(moving) && !JarvisParse.isRunning(over))

        print("Jarvis rules — the mask written again")
        func again(_ more: [String: Any], id: String = "b2") -> JarvisRedo? {
            JarvisParse.redo(json(["id": "b2", "cliente": "EF1111", "rodando": false, "fase": "erro", "mensagem": "x"].merging(more) { $1 }), id: id)
        }
        check("that he began is not a mask", again(["rodando": true, "fase": "iniciando", "mensagem": "Começando…"]) == JarvisRedo(state: .going, words: "Começando…"))
        check("the new text comes with its number", again(["fase": "mascara_pronta", "mascara": "Texto\n", "mascara_id": "m9"])?.state == .ready(id: "m9", text: "Texto\n"))
        check("a choice is a question, and the rest failed", again(["fase": "escolha_pendente"])?.state == .asks && again(["fase": "sem_entrada"])?.state == .failed
              && again(["fase": "mascara_pronta"])?.state == .failed && again([:], id: "c3")?.state == .lost)
        let chosen = json(["cliente": "EF1111", "desde": "2026-12-01", "escolha": ["reuniao": NSNull(), "atendimentos": [], "reunioes": [["id": "r1"]]]])
        let picked = JarvisParse.picked(chosen, for: "EF1111")
        check("out of what was picked the last time, none being an answer too", Set(picked.keys) == ["desde", "atendimentos", "reunioes"] && (picked["atendimentos"] as? [Any])?.isEmpty == true)
        check("and never out of another client's", JarvisParse.picked(chosen, for: "AB1234").isEmpty && JarvisParse.picked(json(["fase": "ocioso"]), for: "EF1111").isEmpty)
        if failures > 0 { print("\n\(failures) failed"); exit(1) }
        print("\nall good")
    }
}
