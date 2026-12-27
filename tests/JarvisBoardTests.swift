import Foundation

// Jarvis's panel inside the island: what is in each colour, in which order, and
// what is red. Every client here is made up.
extension JarvisRulesTests {
    static func board() {
        let now = at(15)
        func arrival(_ id: String, _ stage: String, _ when: Date, case c: String = "") -> JarvisArrival {
            JarvisArrival(caseID: c, name: "Chegou \(id)", stage: stage, hex: "#5ACBE2", at: when, id: id)
        }
        func fault(_ id: String, _ client: String = "", at when: Date, seen: Bool = false, clients: [String] = []) -> JarvisFault {
            JarvisFault(id: id, origin: "ferramenta", tool: "preparar_registros", code: "x", message: "Não deu.", client: client,
                        last: when.timeIntervalSince1970, seen: seen, clients: clients)
        }
        func items(_ r: JarvisReading, _ inbox: [JarvisNotice] = [], read: Set<String> = [], _ s: JarvisSettings = .init(), now: Date = now) -> [JarvisItem] {
            JarvisBoard.items(r, inbox: inbox, read: read, settings: s, me: "Ana Souza", now: now, calendar: cal)
        }
        func names(_ list: [JarvisItem]) -> [String] { list.map(\.name) }

        print("Jarvis board — Standby")
        var r = JarvisReading(cases: [
            one("1", stage: "Standby", returns: at(12, day: 24)), one("2", stage: "Standby", returns: at(14)),
            one("3", stage: "Standby", returns: at(9, day: 10)), one("4", stage: "Standby", returns: at(16, day: 25)),
            one("5", stage: "Standby", returns: at(10, day: 23)), one("6", stage: "Standby"), one("7", returns: at(9, day: 10)),
        ])
        var list = items(r)
        check("the latest first, then the next to come back", names(list) == ["Academia 3", "Academia 2", "Academia 5", "Academia 1"], "\(names(list))")
        check("late as soon as the hour is past", list.map(\.group) == [.late, .late, .soon, .soon])
        check("all of it red, none of it an error", list.allSatisfy { $0.color == .standby && $0.hex == JarvisColor.red && $0.trouble == nil })
        let first = list[0].id
        check("read, it leaves", !names(items(r, read: [first])).contains("Academia 3"))
        check("and is back tomorrow, still late", names(items(r, read: [first], now: at(9, day: 23))).contains("Academia 3"))
        let soon = list[3].id
        check("a return read three days ahead comes back on its eve", names(items(r, read: [soon], now: at(15, day: 23))).contains("Academia 1"))
        r.cases[2].standbyID = "p1"; r.cases[2].standbySince = at(9, day: 1)
        check("another stay on Standby is another notice", items(r)[0].id != first)

        print("Jarvis board — new clients")
        r = JarvisReading(cases: [one("1"), one("2"), one("3", audit: JarvisAudit(approved: false, when: "x", reasons: [], brand: ""))],
                          arrivals: [arrival("a", "Aguardando contato", at(9), case: "1"), arrival("b", "Contrato pendente", at(8), case: "2"),
                                     arrival("c", "Aguardando contato", at(11), case: "3"), arrival("d", "Concluídos", at(12))])
        list = items(r)
        check("by stage, newest first, silenced stages out", names(list) == ["Academia 2", "Academia 3", "Academia 1"], "\(names(list))")
        check("a failed audit is red", list.map(\.trouble) == [nil, .audit, nil] && list[1].hex == JarvisColor.red && list[0].hex == "#60A5FA")
        r.faults = [fault("e", "XX1", at: at(8, 59)), fault("f", "XX2", at: at(8, 1))]
        list = items(r).filter { $0.color == .arrived }
        check("so is an error since they came, and not one from before", list.map(\.trouble) == [.error, .audit, nil])
        r.faults![1].client = ""; r.faults![1].clients = ["ZZ9999", "XX2"]
        check("an error about several clients marks each of them", items(r).first?.trouble == .error)
        let bad = items(r).first { $0.color == .fault && $0.name == "Jarvis" }!
        check("read, the error takes its red with it", items(r, read: [bad.id]).first?.trouble == nil)

        print("Jarvis board — errors")
        r = JarvisReading(cases: [one("1")], faults: [fault("a", "XX1", at: at(23, day: 21)), fault("b", at: at(9)), fault("c", at: at(10), seen: true), fault("d", "ZZ1", at: at(11))])
        list = items(r)
        check("newest first, the ones read in Jarvis out", names(list) == ["ZZ1", "Jarvis", "Academia 1"], "\(names(list))")
        check("grouped by day, and yellow", list.map(\.group) == [.day(at(0)), .day(at(0)), .day(at(0, day: 21))] && list.allSatisfy { $0.hex == "#FACC15" && $0.trouble == nil })
        check("taken off one by one", list.allSatisfy(\.clears))
        r.faults![1].last += 60
        check("the same error again is back", names(items(r, read: Set(list.map(\.id)))) == ["Jarvis"])
        let told = r.faults![0]
        check("told as a card of its own, it is the same line", JarvisNotice(id: "task|\(told.id)|\(told.last)", kind: .task).itemID == told.itemID
              && JarvisNotice(id: "arrival|k", kind: .arrival).itemID == "arrival|k")

        print("Jarvis board — to do")
        let audit = JarvisNotice(id: "audit|1", kind: .audit, caseID: "1", name: "Academia 1", good: false, at: at(10))
        let ready = JarvisNotice(id: "tracking|9", kind: .tracking, caseID: "9", name: "Academia 9", at: at(11))
        let stuck = JarvisNotice(id: "tracking|2", kind: .tracking, caseID: "2", code: "TT2", name: "Academia 2", good: false, at: at(12))
        let known = [JarvisKind.arrival, .mask, .standby, .session, .task].map { JarvisNotice(id: "x|\($0)", kind: $0, at: at(13)) }
        r = JarvisReading(cases: [one("1"), one("2"), one("3")], faults: [fault("a", "XX1", at: at(11))],
                          masks: [JarvisMask(client: "XX3", at: at(9)), JarvisMask(client: "XX1", at: at(10))],
                          comments: [JarvisComment(id: "k", client: "XX2", text: "t", reason: "", at: at(8))],
                          tracks: [JarvisTrack(client: "XX2", name: "", state: "sem_numero", at: at(7))])
        list = items(r, [audit, ready, stuck] + known).filter { $0.color == .todo }
        check("masks, comments, tracking, then what has no tab", list.map(\.group) == [.masks, .masks, .comments, .tracking, .others, .others], "\(list.map(\.group))")
        check("each newest first", names(list) == ["Academia 1", "Academia 3", "Academia 2", "Academia 2", "Academia 9", "Academia 1"], "\(names(list))")
        check("red is what failed", list.map(\.trouble) == [.error, nil, .error, .error, nil, .audit])
        check("a mask is never marked as read", list.map(\.canBeRead) == [false, false, true, true, true, true] && list.map(\.clears) == list.map(\.canBeRead))
        check("the card gets the client's code", list[0].notice.kind == .mask && list[0].notice.code == "XX1" && list[0].notice.id == r.masks![1].noticeID)
        r.tracks = nil
        check("stuck, and only the map says so: it stays", items(r, [stuck]).contains { $0.id == stuck.id })

        print("Jarvis board — whose, and what is remembered")
        var mine = JarvisSettings(); mine.clients = .mine
        r = JarvisReading(cases: [one("1"), one("2", owners: ["Bruno Lima"])], faults: [fault("a", "XX2", at: at(9)), fault("b", at: at(8)), fault("c", "XX1", at: at(7))],
                          masks: [JarvisMask(client: "XX2", at: at(9))])
        check("only my clients, and what is about nobody", names(items(r, [], mine)) == ["Jarvis", "Academia 1"], "\(names(items(r, [], mine)))")
        let marks = Set(items(r).map(\.id)).union(["comment|k", "track|t", "standby|old|2026-12-21"])
        func keep(_ r: JarvisReading) -> Set<String> { JarvisBoard.pruned(marks, by: r, now: now, calendar: cal) }
        check("what Jarvis did not say keeps its marks", keep(r) == marks.subtracting(["standby|old|2026-12-21"]))
        r.comments = []; r.tracks = []; r.faults = nil
        check("what is gone forgets them", keep(r) == marks.subtracting(["standby|old|2026-12-21", "comment|k", "track|t"]))
        r.faults = []
        check("no fault, no mark", !keep(r).contains { $0.hasPrefix("fault|") })
        var next = JarvisReading(cases: [one("1")], masks: [])
        next = next.filled(from: r)
        check("a tab he did not answer for keeps what it had", next.faults == [] && next.masks == [] && next.comments == [] && next.arrivals == nil && next.cases.count == 1)

        print("Jarvis board — reading what Jarvis sends")
        let node: [String: Any] = ["id": "n1", "painel_id": "p1", "titulo": "Academia Exemplo", "type": "Standby",
                                   "standby": ["retorno_previsto": "2026-12-20T09:00:00-03:00", "desde": "2026-12-01T09:00:00-03:00", "periodo_id": "s1"]]
        let copy: [String: Any] = ["id": "n2", "painel_id": "p1", "titulo": "Academia Exemplo", "type": "Standby", "standby_faixa": true]
        let cases = JarvisParse.graph(json(["nodes": [node, copy]]), calendar: cal)?.cases ?? []
        check("a client knows its dots and its stay", cases.first?.nodes == ["n1", "n2"] && cases.first?.standbyID == "s1" && cases.first?.standbySince == at(9, day: 1))
        let came: [String: Any] = ["id": "k9", "no": "n2", "etapa": "Aguardando contato", "nome": "Academia", "em": "2026-12-22T09:00:00-03:00"]
        let arrivals = JarvisParse.arrivals(json(["fonte": "mapa", "chegadas": [came]]), cases: cases, calendar: cal)
        check("an arrival finds its client by the dot", arrivals?.first?.caseID == "p1" && arrivals?.first?.key == "k9|Aguardando contato|\(at(9).timeIntervalSince1970)")
        check("not looked yet is not nobody", JarvisParse.arrivals(json(["fonte": NSNull(), "chegadas": []]), cases: [], calendar: cal) == nil
              && JarvisParse.arrivals(json(["fonte": "mapa", "chegadas": []]), cases: [], calendar: cal) == [])
        let error = JarvisParse.faults(json(["itens": [["id": "e", "ferramenta": "t", "fase": "envio", "vezes": 3, "clientes": ["AB1234", "CD5678"], "args": ["cliente": "AB1234", "n": 2], "ultima": 5]]]))?.first
        check("an error with everything to copy", error?.times == 3 && error?.phase == "envio" && error?.clients.count == 2 && error?.arguments == "{\"cliente\":\"AB1234\",\"n\":2}")
        check("the comments, out of their tool", JarvisParse.comments(json(["card": ["itens": [["id": "c", "cliente": "AB1234", "texto": "oi", "motivo": "ficha presa", "em": at(9).timeIntervalSince1970]]]]), calendar: cal)
              == [JarvisComment(id: "c", client: "AB1234", text: "oi", reason: "ficha presa", at: at(9))])
        check("a tool that failed lists nothing", JarvisParse.comments(json(["card": ["erro": "x"]]), calendar: cal) == nil)
        let split = JarvisParse.tracks(json(["itens": [["cliente": "AB1234", "titulo": "Academia", "estado": "divergente", "em": at(9).timeIntervalSince1970,
                                                        "divergencia": ["campo": "produto", "fontes": [["fonte": "nota", "diz": "módulo"], ["fonte": "comentário", "diz": "kit"]]]]]]), calendar: cal)
        check("a stuck tracking and who disagrees", split?.first?.sources.map(\.says) == ["módulo", "kit"] && split?.first?.at == at(9) && split?.first?.key == "AB1234|divergente|produto|nota=módulo|comentário=kit")
        check("an empty list with an error beside it is no answer", JarvisParse.tracks(json(["itens": [], "erro": "x"]), calendar: cal) == nil)
    }
}
