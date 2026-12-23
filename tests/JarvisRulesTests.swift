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
        let draft = JarvisMask(client: "XX1", at: at(9)), other = JarvisMask(client: "XX1", at: at(12))
        var waiting = item(.mask, "x"); waiting.id = draft.noticeID
        check("a mask still in Jarvis stays", JarvisInbox.settled([waiting] + list, masks: [draft]).count == 4)
        check("one settled there leaves, and only it", ids(JarvisInbox.settled([waiting] + list, masks: [])) == ids(list) && ids(JarvisInbox.settled([waiting], masks: [other])).isEmpty)
        check("Jarvis not saying settles nothing", JarvisInbox.settled([waiting], masks: nil).count == 1)
        var maskSeen = JarvisSeen(); maskSeen.masksStarted = true; maskSeen.standbyDay = "2026-12-22"
        let maskReading = JarvisReading(cases: [one("1")], masks: [draft])
        check("the notice of a mask is found by its draft", news(maskReading, &maskSeen).map(\.id) == [draft.noticeID])
        check("the list survives being saved", (try? JSONDecoder().decode([JarvisNotice].self, from: JSONEncoder().encode(list))) == list)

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
        if failures > 0 { print("\n\(failures) failed"); exit(1) }
        print("\nall good")
    }
}
