import Foundation

// What Jarvis tells Notchy, and which part of it is worth a notice.
//
// Pure on purpose: it takes what Jarvis answered, what was already seen and the
// choices in Settings, and says what is new. The clock, the network and the
// island are in `JarvisStore`; `tests/JarvisRulesTests.swift` holds this half.

// MARK: - What can be told

/// The notices, in the order Settings lists them. The raw value is stored.
enum JarvisKind: String, CaseIterable, Codable, Sendable {
    case arrival, audit, stage, minutes, mask, standby, recording, ato, session, task, tracking

    /// The catalogue key.
    var title: String {
        switch self {
        case .arrival:   return "New client arrived"
        case .audit:     return "Audit result"
        case .stage:     return "Client changed stage"
        case .minutes:   return "Minutes available"
        case .mask:      return "Mask waiting for approval"
        case .standby:   return "Standby overdue"
        case .recording: return "Recording and minutes ready"
        case .ato:       return "Client replied in Ato"
        case .session:   return "Session dropped"
        case .task:      return "Task failed"
        case .tracking:  return "Tracking ready or stuck"
        }
    }
}

/// The stages, as Jarvis names them: these are its data, not text of ours.
enum JarvisStage {
    static let all: [(name: String, hex: String)] = [
        ("Contrato pendente", "#6593D7"), ("Aguardando contato", "#5ACBE2"),
        ("Aguardando despacho", "#9776C6"), ("1ª mensalidade", "#D36999"),
        ("Standby", "#C4705F"), ("Concluídos", "#49B47F"),
    ]
    static let standby = "Standby"
    static let done = "Concluídos"
    static let contact = "Aguardando contato"
    static let gray = "#9AA0AA"

    static func hex(_ name: String) -> String { all.first { $0.name == name }?.hex ?? gray }
}

// MARK: - Settings

struct JarvisSettings: Codable, Equatable, Sendable {
    enum Term: String, Codable, CaseIterable, Sendable { case always, today, week, date }

    struct Rule: Codable, Equatable, Sendable {
        var on = true
        var term = Term.always
        /// When the notice stops, for every term but `always`.
        var until: Date?

        func isActive(at now: Date) -> Bool {
            guard on else { return false }
            guard term != .always, let until else { return true }
            return now < until
        }
    }

    enum Clients: String, Codable, CaseIterable, Sendable { case mine, mineOrNobody, everyone }
    enum Hold: String, Codable, CaseIterable, Sendable {
        case five, fifteen, minute, untilClosed
        /// Nil: it stays until it is closed.
        var seconds: TimeInterval? {
            switch self {
            case .five: return 5
            case .fifteen: return 15
            case .minute: return 60
            case .untilClosed: return nil
            }
        }
    }
    enum Remind: String, Codable, CaseIterable, Sendable {
        case never, halfHour, twoHours
        var seconds: TimeInterval? {
            switch self {
            case .never: return nil
            case .halfHour: return 1800
            case .twoHours: return 7200
            }
        }
    }

    var rules: [String: Rule] = [:]
    var clients = Clients.everyone
    var stagesOff: Set<String> = [JarvisStage.done]
    /// ISO weekdays, Monday is 1.
    var weekdays: Set<Int> = [1, 2, 3, 4, 5]
    /// Minutes since midnight.
    var from = 8 * 60
    var to = 18 * 60
    var morningOn = true
    var morningAt = 8 * 60 + 30
    var eveningOn = true
    var eveningAt = 17 * 60 + 30
    var hold = Hold.fifteen
    var remind = Remind.never
    var staysOpenAfterProfile = true
    var playsSound = false
    var pausedUntil: Date?

    func rule(_ kind: JarvisKind) -> Rule { rules[kind.rawValue] ?? Rule() }
    func tells(_ kind: JarvisKind, at now: Date) -> Bool { rule(kind).isActive(at: now) }
    func isPaused(at now: Date) -> Bool { pausedUntil.map { now < $0 } ?? false }

    func isWorkday(_ now: Date, calendar: Calendar) -> Bool {
        weekdays.contains(JarvisTime.isoWeekday(now, calendar))
    }

    /// Whether a notice may open the island now. The end is not included.
    func isOpenHour(_ now: Date, calendar: Calendar) -> Bool {
        guard isWorkday(now, calendar: calendar) else { return false }
        let m = JarvisTime.minute(now, calendar)
        return from <= to ? (m >= from && m < to) : (m >= from || m < to)
    }

    /// The last moment a term covers, counted from `now`.
    static func end(of term: Term, from now: Date, calendar: Calendar) -> Date? {
        let today = calendar.startOfDay(for: now)
        switch term {
        case .always: return nil
        case .today:  return calendar.date(byAdding: .day, value: 1, to: today)
        case .week:   return calendar.date(byAdding: .day, value: 7, to: now)
        case .date:   return calendar.date(byAdding: .day, value: 15, to: today)
        }
    }
}

enum JarvisTime {
    static func minute(_ d: Date, _ c: Calendar) -> Int {
        c.component(.hour, from: d) * 60 + c.component(.minute, from: d)
    }
    static func isoWeekday(_ d: Date, _ c: Calendar) -> Int { (c.component(.weekday, from: d) + 5) % 7 + 1 }
    static func day(_ d: Date, _ c: Calendar) -> String {
        let p = c.dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d-%02d-%02d", p.year ?? 0, p.month ?? 0, p.day ?? 0)
    }
    /// "14:00" → "14h", "16:30" → "16h30": how the approved cards write it.
    static func short(_ hhmm: String) -> String {
        let p = hhmm.split(separator: ":")
        guard p.count >= 2, let h = Int(p[0]), let m = Int(p[1]) else { return hhmm }
        return m == 0 ? "\(h)h" : "\(h)h" + String(format: "%02d", m)
    }
    static func clock(_ minutes: Int) -> String { String(format: "%02d:%02d", minutes / 60, minutes % 60) }
    static func minutes(_ clock: String) -> Int? {
        let p = clock.split(separator: ":", omittingEmptySubsequences: false)
        guard p.count == 2, let h = Int(p[0]), let m = Int(p[1]), (0..<24).contains(h), (0..<60).contains(m) else { return nil }
        return h * 60 + m
    }
    /// Jarvis writes dates with a Z, with an offset, with fractions or with none.
    static func date(_ s: String?, _ c: Calendar) -> Date? {
        guard let s, s.count >= 10 else { return nil }
        let f = ISO8601DateFormatter()
        for o: ISO8601DateFormatter.Options in [[.withInternetDateTime], [.withInternetDateTime, .withFractionalSeconds]] {
            f.formatOptions = o
            if let d = f.date(from: s) { return d }
        }
        let n = s.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
        guard n.count >= 3 else { return nil }
        return c.date(from: DateComponents(year: n[0], month: n[1], day: n[2],
                                           hour: n.count > 3 ? n[3] : 0, minute: n.count > 4 ? n[4] : 0,
                                           second: n.count > 5 ? n[5] : 0))
    }
}

// MARK: - What Jarvis answered

struct JarvisAudit: Equatable, Sendable {
    var approved: Bool
    var when: String
    var reasons: [String]
    /// The brand the reasons are about.
    var brand: String
}

struct JarvisCase: Equatable, Sendable {
    var id: String
    var name: String
    var stage: String
    var hex: String
    /// The client's code in each system: "XX0000".
    var codes: [String]
    /// The main record: what a card's buttons act on.
    var system: String
    var code: String
    var profile: String?
    /// The Toletus record, which tracking always reads.
    var toletus: String?
    var toletusCode: String?
    var owners: [String]
    var audit: JarvisAudit?
    var returnsAt: Date?
    /// "pronto", or what is in the way.
    var tracking: String?
    var trackingStuck: Bool
    /// What the map calls it: the client's own dot, and its copy on Standby.
    var nodes: [String] = []
    /// This stay on Standby: since when, and Jarvis's name for it.
    var standbySince: Date?
    var standbyID = ""
}

struct JarvisMeeting: Equatable, Sendable {
    var code: String
    var caseID: String
    var name: String
    var title: String
    var day: String
    var time: String
    var starts: Date?
    var key: String { "\(day)|\(time)|\(code.isEmpty ? name : code)" }
}

struct JarvisArrival: Equatable, Sendable {
    var caseID: String
    var name: String
    var stage: String
    var hex: String
    var at: Date?
    /// Jarvis's name for this arrival, which is not the client's.
    var id = ""

    var key: String { "\(id.isEmpty ? caseID : id)|\(stage)|\(at?.timeIntervalSince1970 ?? 0)" }
    var noticeID: String { "\(JarvisKind.arrival.rawValue)|\(key)" }
}

struct JarvisFault: Equatable, Sendable {
    var id: String
    var origin: String
    var tool: String
    var code: String
    var message: String
    var client: String
    var last: Double
    var seen: Bool
    /// Everyone it is about, the first of them in `client`.
    var clients: [String] = []
    var times = 1
    var phase = ""
    /// What the tool was given, as written.
    var arguments = ""
}

struct JarvisMask: Equatable, Sendable {
    var client: String
    var at: Date?

    /// This draft and no later one of the same client's.
    var key: String { "\(client)|\(at?.timeIntervalSince1970 ?? 0)" }
    var noticeID: String { "\(JarvisKind.mask.rawValue)|\(key)" }
}

/// One reading of Jarvis. Nil: that question got no answer, so nothing is
/// concluded from its absence.
struct JarvisReading: Equatable, Sendable {
    var cases: [JarvisCase] = []
    var meetings: [JarvisMeeting] = []
    var arrivals: [JarvisArrival]?
    var faults: [JarvisFault]?
    var masks: [JarvisMask]?
    var comments: [JarvisComment]?
    var tracks: [JarvisTrack]?
    /// Case ids with today's follow-up marked.
    var contacted: Set<String>?

    func named(_ code: String) -> JarvisCase? {
        guard !code.isEmpty else { return nil }
        return cases.first { $0.codes.contains(code) }
    }
}

enum JarvisParse {
    private typealias Obj = [String: Any]

    private static func object(_ data: Data) -> Obj { (try? JSONSerialization.jsonObject(with: data)) as? Obj ?? [:] }
    private static func text(_ v: Any?) -> String { (v as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
    private static func list(_ v: Any?) -> [Obj] { v as? [Obj] ?? [] }
    private static func texts(_ v: Any?) -> [String] { (v as? [Any])?.map(text).filter { !$0.isEmpty } ?? [] }

    /// Nil when the answer is not the map at all.
    static func graph(_ data: Data, calendar: Calendar) -> (cases: [JarvisCase], meetings: [JarvisMeeting])? {
        let root = object(data)
        guard root["nodes"] is [Any] else { return nil }
        // A client on Standby is on the map twice under one `painel_id`: where
        // they really are, and a copy in the Standby band. Read as two, they
        // leave and enter Standby at every poll. They are one, and on Standby.
        let nodes = list(root["nodes"])
        func isCopy(_ n: Obj) -> Bool { n["standby_faixa"] as? Bool ?? false }
        let real = Set(nodes.filter { !isCopy($0) }.map { text($0["painel_id"]) })
        let copies = Dictionary(nodes.filter(isCopy).map { (text($0["painel_id"]), $0) }, uniquingKeysWith: { a, _ in a })
        let dots = Dictionary(grouping: nodes) { text($0["painel_id"]) }.mapValues { $0.map { text($0["id"]) }.filter { !$0.isEmpty } }
        var listed: Set<String> = []
        let cases = nodes.compactMap { n -> JarvisCase? in
            let id = text(n["painel_id"])
            guard !id.isEmpty, !isCopy(n) || !real.contains(id), listed.insert(id).inserted else { return nil }
            let place = copies[id] ?? n
            let ids = list(n["ids"]), records = list(n["registros"])
            let main = records.first { $0["primario"] as? Bool == true } ?? records.first ?? ids.first ?? [:]
            var profile = text(main["perfil"])
            if profile.isEmpty {
                profile = text(ids.first { text($0["id"]) == text(main["id"]) && text($0["sistema"]) == text(main["sistema"]) }?["link"])
            }
            let toletusRecord = (records + ids).first { text($0["sistema"]).lowercased() == "toletus" }
            let toletus = text(toletusRecord?["perfil"]).isEmpty ? text(toletusRecord?["link"]) : text(toletusRecord?["perfil"])
            let owners = list(n["responsaveis"]).flatMap { [text($0["nome"]), text($0["dono"])] }.filter { !$0.isEmpty }

            var audit: JarvisAudit?
            if let a = n["auditoria"] as? Obj, ["aprovado", "reprovado"].contains(text(a["veredito"])) {
                let approved = text(a["veredito"]) == "aprovado"
                let failing = (a["escopos"] as? Obj ?? [:]).filter { text($0.value) == "reprovado" }.keys.sorted()
                audit = JarvisAudit(approved: approved, when: text(a["quando"]), reasons: texts(a["motivos"]),
                                    brand: failing.first ?? text(main["sistema"]))
            }
            let name = text(n["titulo"]).isEmpty ? text(n["title"]) : text(n["titulo"])
            let tracking = n["rastreio"] as? Obj, standby = n["standby"] as? Obj
            return JarvisCase(id: id, name: name, stage: text(place["type"]),
                              hex: text(place["color"]).isEmpty ? JarvisStage.gray : text(place["color"]),
                              codes: ids.map { text($0["id"]) }.filter { !$0.isEmpty },
                              system: text(main["sistema"]), code: text(main["id"]),
                              profile: profile.isEmpty ? nil : profile, toletus: toletus.isEmpty ? nil : toletus,
                              toletusCode: toletusRecord.map { text($0["id"]) }.flatMap { $0.isEmpty ? nil : $0 },
                              owners: owners, audit: audit,
                              returnsAt: JarvisTime.date(text(standby?["retorno_previsto"]), calendar),
                              tracking: tracking.map { text($0["estado"]) },
                              trackingStuck: tracking?["travado"] as? Bool ?? false,
                              nodes: dots[id] ?? [], standbySince: JarvisTime.date(text(standby?["desde"]), calendar),
                              standbyID: text(standby?["periodo_id"]))
        }
        let byNode = Dictionary(nodes.map { (text($0["id"]), text($0["painel_id"])) }, uniquingKeysWith: { a, _ in a })
        let meetings = list(root["agenda"]).compactMap { a -> JarvisMeeting? in
            // An hour somebody blocked is on the agenda too, and nobody is met in it.
            guard JarvisRules.normal(text(a["titulo"])) != "indisponivel" else { return nil }
            return JarvisMeeting(code: text(a["id"]), caseID: byNode[text(a["node"])] ?? "",
                          name: text(a["nome"]).isEmpty ? text(a["titulo"]) : text(a["nome"]),
                          title: text(a["titulo"]), day: text(a["dia"]), time: text(a["hora"]),
                          starts: JarvisTime.date(text(a["inicio"]), calendar)
                              ?? JarvisTime.date(text(a["dia"]) + "T" + text(a["hora"]), calendar))
        }
        return (cases, meetings)
    }

    /// An arrival names the client by its dot on the map, so it takes the map to
    /// know who came.
    static func arrivals(_ data: Data, cases: [JarvisCase], calendar: Calendar) -> [JarvisArrival]? {
        let root = object(data)
        // With no source he has not looked yet, which is not "nobody came".
        guard root["chegadas"] is [Any], !(root["fonte"] is NSNull) else { return nil }
        let owner = Dictionary(cases.flatMap { c in c.nodes.map { ($0, c.id) } }, uniquingKeysWith: { a, _ in a })
        return list(root["chegadas"]).map { a in
            JarvisArrival(caseID: owner[text(a["no"])] ?? "", name: text(a["titulo"]).isEmpty ? text(a["nome"]) : text(a["titulo"]),
                          stage: text(a["etapa"]), hex: text(a["cor"]).isEmpty ? JarvisStage.hex(text(a["etapa"])) : text(a["cor"]),
                          at: JarvisTime.date(text(a["em"]), calendar), id: text(a["id"]).isEmpty ? text(a["chave"]) : text(a["id"]))
        }
    }

    static func faults(_ data: Data) -> [JarvisFault]? {
        let root = object(data)
        guard root["itens"] is [Any] else { return nil }
        return list(root["itens"]).map { e in
            let given = e["args"] as? Obj ?? [:], clients = texts(e["clientes"])
            let client = clients.first ?? text(given["cliente"])
            let written = given.isEmpty ? nil : try? JSONSerialization.data(withJSONObject: given, options: [.sortedKeys, .withoutEscapingSlashes])
            return JarvisFault(id: text(e["id"]), origin: text(e["origem"]), tool: text(e["ferramenta"]), code: text(e["codigo"]),
                               message: text(e["mensagem"]), client: client,
                               last: (e["ultima"] as? NSNumber ?? e["em"] as? NSNumber)?.doubleValue ?? 0,
                               seen: e["visto"] as? Bool ?? false, clients: clients,
                               times: max(1, (e["vezes"] as? NSNumber)?.intValue ?? 1), phase: text(e["fase"]),
                               arguments: written.map { String(decoding: $0, as: UTF8.self) } ?? "")
        }
    }

    static func masks(_ data: Data, calendar: Calendar) -> [JarvisMask]? {
        let root = object(data)
        guard root["mascaras"] is [Any] else { return nil }
        return list(root["mascaras"]).map { JarvisMask(client: text($0["cliente"]), at: JarvisTime.date(text($0["criado_em"]), calendar)) }
            .filter { !$0.client.isEmpty }
    }

    /// The comments still waiting for the panel, out of the tool that lists them.
    static func comments(_ data: Data, calendar: Calendar) -> [JarvisComment]? {
        guard let card = object(data)["card"] as? Obj, card["itens"] is [Any] else { return nil }
        return list(card["itens"]).map { c in
            JarvisComment(id: text(c["id"]), client: text(c["cliente"]), text: text(c["texto"]), reason: text(c["motivo"]),
                          at: moment(c["em"], calendar))
        }.filter { !$0.id.isEmpty }
    }

    static func tracks(_ data: Data, calendar: Calendar) -> [JarvisTrack]? {
        let root = object(data)
        // He answers an empty list when he could not look, and says so beside it.
        guard root["itens"] is [Any], text(root["erro"]).isEmpty else { return nil }
        return list(root["itens"]).map { t in
            let split = t["divergencia"] as? Obj
            return JarvisTrack(client: text(t["cliente"]), name: text(t["titulo"]), state: text(t["estado"]), at: moment(t["em"], calendar),
                               carrier: text(t["nomeada"]), field: text(split?["campo"]),
                               sources: list(split?["fontes"]).map { .init(name: text($0["fonte"]), says: text($0["diz"])) })
        }.filter { !$0.client.isEmpty }
    }

    /// Some of his lists write the hour as text and some as seconds.
    private static func moment(_ v: Any?, _ calendar: Calendar) -> Date? {
        if let seconds = v as? NSNumber { return Date(timeIntervalSince1970: seconds.doubleValue) }
        return JarvisTime.date(text(v), calendar)
    }

    /// Case ids marked as followed up today, on the day itself or through a later date.
    static func contacted(_ data: Data) -> Set<String>? {
        let root = object(data)
        guard let cases = root["casos"] as? Obj else { return nil }
        let today = text(root["hoje"])
        return Set(cases.compactMap { id, v in
            guard let c = v as? Obj else { return nil }
            if c["hoje"] is String || (c["hoje"] as? Bool ?? false) { return id }
            let until = text(c["ate"])
            return !until.isEmpty && until >= today ? id : nil
        })
    }
}

// MARK: - A notice

struct JarvisNotice: Codable, Equatable, Identifiable, Sendable {
    var id: String
    var kind: JarvisKind
    var caseID = ""
    var code = ""
    var system = ""
    var name = ""
    /// The stage, the brand, the time or the task: what stands beside the name.
    var about = ""
    var hex = JarvisStage.gray
    /// The stage left behind, or Jarvis's own sentence about what went wrong.
    var detail = ""
    var reasons: [String] = []
    /// A passed audit, a tracking that is ready.
    var good = true
    var count = 0
    var profile: String?
    var minutesURL: String?
    var recordingURL: String?
    var reminded = false
    /// When it reached Notchy. Missing in one saved before the list existed.
    var at: Date?
}

/// What Jarvis told and his panel does not list, newest first: a notice comes in
/// when it is told, or silently when it could not be, and leaves when he acts on
/// it or takes it off. Taking it off changes nothing in Jarvis.
enum JarvisInbox {
    static let most = 50

    static func adding(_ new: [JarvisNotice], to list: [JarvisNotice], now: Date) -> [JarvisNotice] {
        guard !new.isEmpty else { return list }
        let stamped = new.map { n in var n = n; n.at = n.at ?? now; return n }
        let kept = list.filter { old in !stamped.contains { replaces($0, old) } }
        return Array((stamped + kept).prefix(most))
    }

    /// Whether `new` says what `old` said, only later: one client, one matter,
    /// one line.
    static func replaces(_ new: JarvisNotice, _ old: JarvisNotice) -> Bool {
        if new.id == old.id { return true }
        // The recording brings the minutes with it.
        if new.kind == .recording, old.kind == .minutes { return new.subject == old.subject }
        guard new.kind == old.kind else { return false }
        switch new.kind {
        case .arrival, .stage, .audit, .tracking: return !new.caseID.isEmpty && new.caseID == old.caseID
        case .mask:                       return new.code == old.code
        case .standby:                    return true
        case .session:                    return new.about == old.about
        case .task:                       return new.about == old.about && new.code == old.code
        case .minutes, .recording, .ato:  return false
        }
    }
}

private extension JarvisNotice {
    /// The id without its kind.
    var subject: Substring { id.drop { $0 != "|" } }
}

/// What was already told, so a restart tells nothing twice.
struct JarvisSeen: Codable, Equatable, Sendable {
    /// False until the first reading: that one is where counting starts, and
    /// nothing in it is news.
    var started = false
    var stages: [String: String] = [:]
    var audits: [String: String] = [:]
    var tracking: [String: String] = [:]
    var arrivals: Set<String> = []
    var masks: Set<String> = []
    var faults: [String: Double] = [:]
    /// Meetings whose minutes ("a") or minutes and recording ("ag") were told.
    var meetings: [String: String] = [:]
    var faultsStarted = false, masksStarted = false, arrivalsStarted = false
    var standbyDay = ""
    var morningDay = ""
    var eveningDay = ""
    /// Kinds that came outside the hours, waiting for the next summary.
    var held: [String: Int] = [:]
}

enum JarvisRules {
    /// What a reading brought: the cards to put up, and what goes to the list
    /// without opening the island or making a sound.
    struct News: Equatable {
        var cards: [JarvisNotice] = []
        var quiet: [JarvisNotice] = []
    }

    /// A burst — thirty clients moved at once — is not thirty cards.
    static let mostAtOnce = 5
    /// When the overdue Standby is told, on days with one.
    static let standbyMinute = 9 * 60

    static func normal(_ s: String) -> String {
        s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "pt_BR"))
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber }).joined(separator: " ")
    }

    /// Whether a case is `me`'s: the same full name, or the same first name
    /// where one side only has that.
    static func isMine(_ owners: [String], me: String) -> Bool {
        let mine = normal(me).split(separator: " ")
        guard let first = mine.first else { return false }
        return owners.contains {
            let o = normal($0).split(separator: " ")
            guard o.first == first else { return false }
            return o.count == 1 || mine.count == 1 || o.last == mine.last
        }
    }

    static func covers(_ c: JarvisCase?, _ s: JarvisSettings, me: String) -> Bool {
        switch s.clients {
        case .everyone: return true
        case .mine: return c.map { isMine($0.owners, me: me) } ?? false
        case .mineOrNobody: return c.map { $0.owners.isEmpty || isMine($0.owners, me: me) } ?? true
        }
    }

    /// What is new in `reading`, oldest question first, and `seen` moved on to it.
    ///
    /// Everything is marked as seen whether or not it is told: turning a notice
    /// back on must not replay the week it was off.
    static func news(_ reading: JarvisReading, seen: inout JarvisSeen, settings: JarvisSettings, me: String,
                     now: Date, calendar: Calendar) -> News {
        let byID = Dictionary(reading.cases.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var found: [JarvisNotice] = []
        func base(_ kind: JarvisKind, _ id: String, _ c: JarvisCase?) -> JarvisNotice {
            JarvisNotice(id: "\(kind.rawValue)|\(id)", kind: kind, caseID: c?.id ?? "", code: c?.code ?? "",
                         system: c?.system ?? "", name: c?.name ?? "", hex: c?.hex ?? JarvisStage.gray, profile: c?.profile)
        }

        // Arrivals first: a client who just came in is that, not a change of stage.
        var arrived: Set<String> = []
        if let arrivals = reading.arrivals {
            for a in arrivals {
                let key = a.key
                guard seen.arrivals.insert(key).inserted, seen.arrivalsStarted else { continue }
                arrived.insert(a.caseID)
                let c = byID[a.caseID]
                guard !settings.stagesOff.contains(a.stage), covers(c, settings, me: me) else { continue }
                var n = base(.arrival, key, c)
                n.caseID = a.caseID; n.name = c?.name ?? a.name; n.about = a.stage; n.hex = a.hex
                found.append(n)
            }
            seen.arrivalsStarted = true
        }

        for c in reading.cases {
            if let before = seen.stages.updateValue(c.stage, forKey: c.id), before != c.stage, seen.started,
               !arrived.contains(c.id), !settings.stagesOff.contains(c.stage), covers(c, settings, me: me) {
                var n = base(.stage, "\(c.id)|\(c.stage)|\(JarvisTime.day(now, calendar))", c)
                n.about = c.stage; n.detail = before
                found.append(n)
            }
            if let a = c.audit {
                let mark = a.when + (a.approved ? "|ok" : "|no")
                if seen.audits.updateValue(mark, forKey: c.id) != mark, seen.started, covers(c, settings, me: me) {
                    found.append(auditNotice(c, a))
                }
            }
            if let t = c.tracking {
                let mark = t + (c.trackingStuck ? "!" : "")
                if seen.tracking.updateValue(mark, forKey: c.id) != mark, seen.started,
                   t == "pronto" || c.trackingStuck, covers(c, settings, me: me) {
                    var n = base(.tracking, "\(c.id)|\(mark)", c)
                    n.good = !c.trackingStuck; n.detail = t; n.hex = "#FF8A3D"
                    n.system = "Toletus"
                    n.code = c.toletusCode ?? c.code
                    n.profile = c.toletus ?? c.profile
                    found.append(n)
                }
            }
        }

        if let masks = reading.masks {
            for m in masks {
                let key = m.key
                guard seen.masks.insert(key).inserted, seen.masksStarted else { continue }
                let c = reading.named(m.client)
                guard covers(c, settings, me: me) else { continue }
                var n = base(.mask, key, c)
                n.code = m.client; n.name = c?.name ?? m.client; n.hex = "#F5A524"
                found.append(n)
            }
            seen.masks = seen.masks.filter { k in masks.contains { k.hasPrefix($0.client + "|") } }
            seen.masksStarted = true
        }

        if let faults = reading.faults {
            for f in faults {
                let before = seen.faults.updateValue(f.last, forKey: f.id)
                guard seen.faultsStarted, !f.seen, before.map({ f.last > $0 }) ?? true else { continue }
                if f.code.hasPrefix("sessao_caiu") {
                    var n = base(.session, "\(f.id)|\(f.last)", nil)
                    let target = f.code.split(separator: ":", maxSplits: 1).dropFirst().first.map(String.init) ?? ""
                    n.about = target.prefix(1).uppercased() + target.dropFirst(); n.hex = "#F5A524"
                    found.append(n)
                } else if f.origin == "corrente" || f.origin == "ferramenta" {
                    let c = reading.named(f.client)
                    guard f.client.isEmpty || covers(c, settings, me: me) else { continue }
                    var n = base(.task, "\(f.id)|\(f.last)", c)
                    n.code = f.client; n.name = c?.name ?? f.client; n.about = f.tool; n.detail = f.message; n.hex = "#F4505E"
                    found.append(n)
                }
            }
            let live = Set(faults.map(\.id))
            seen.faults = seen.faults.filter { live.contains($0.key) }
            seen.faultsStarted = true
        }

        // Once a day, from nine.
        let today = JarvisTime.day(now, calendar)
        if seen.standbyDay != today, JarvisTime.minute(now, calendar) >= max(standbyMinute, settings.from),
           settings.isOpenHour(now, calendar: calendar) {
            let late = overdue(reading, settings, me: me, now: now, calendar: calendar).count
            if !reading.cases.isEmpty { seen.standbyDay = today }
            if late > 0 {
                var n = JarvisNotice(id: "standby|\(today)", kind: .standby)
                n.count = late; n.hex = JarvisStage.hex(JarvisStage.standby)
                found.append(n)
            }
        }
        if !reading.cases.isEmpty { seen.started = true }

        let wanted = found.filter { settings.tells($0.kind, at: now) }
        guard settings.isOpenHour(now, calendar: calendar), !settings.isPaused(at: now) else {
            for n in wanted { seen.held[n.kind.rawValue, default: 0] += 1 }
            return News(quiet: wanted)
        }
        // What is over the most goes to the list and the summary with the rest.
        for n in wanted.dropFirst(mostAtOnce) { seen.held[n.kind.rawValue, default: 0] += 1 }
        return News(cards: Array(wanted.prefix(mostAtOnce)), quiet: Array(wanted.dropFirst(mostAtOnce)))
    }

    static func auditNotice(_ c: JarvisCase, _ a: JarvisAudit) -> JarvisNotice {
        JarvisNotice(id: "audit|\(c.id)|\(a.when)", kind: .audit, caseID: c.id, code: c.code,
                     system: a.brand.isEmpty ? c.system : a.brand, name: c.name, about: a.brand,
                     hex: a.approved ? "#49B47F" : "#F4505E", reasons: a.reasons, good: a.approved, profile: c.profile)
    }

    static func overdue(_ r: JarvisReading, _ s: JarvisSettings, me: String, now: Date, calendar: Calendar) -> [JarvisCase] {
        let today = calendar.startOfDay(for: now)
        return r.cases.filter { c in
            c.stage == JarvisStage.standby && (c.returnsAt.map { $0 < today } ?? false) && covers(c, s, me: me)
        }
    }

    /// Clients waiting for contact with no follow-up marked today. Nil when
    /// Jarvis did not say.
    static func uncontacted(_ r: JarvisReading, _ s: JarvisSettings, me: String) -> [JarvisCase]? {
        guard let done = r.contacted else { return nil }
        return r.cases.filter { $0.stage == JarvisStage.contact && !done.contains($0.id) && covers($0, s, me: me) }
    }

    /// Meetings of today that should have ended, with a client Jarvis can look
    /// up, and still short of their minutes or their recording.
    static func meetingsToCheck(_ r: JarvisReading, seen: JarvisSeen, now: Date, calendar: Calendar) -> [JarvisMeeting] {
        let today = JarvisTime.day(now, calendar)
        return r.meetings.filter { m in
            guard m.day == today, !m.code.isEmpty, seen.meetings[m.key] != "ag", let starts = m.starts else { return false }
            return now.timeIntervalSince(starts) >= 40 * 60
        }
    }

    // MARK: The summaries

    /// Which summary is due. Late by up to three hours — the Mac was asleep —
    /// it still comes; later than that it is not a summary of the morning.
    static func summaryDue(_ s: JarvisSettings, seen: JarvisSeen, now: Date, calendar: Calendar) -> (morning: Bool, evening: Bool) {
        guard s.isWorkday(now, calendar: calendar), !s.isPaused(at: now) else { return (false, false) }
        let m = JarvisTime.minute(now, calendar), today = JarvisTime.day(now, calendar)
        let evening = s.eveningOn && seen.eveningDay != today && m >= s.eveningAt && m < s.eveningAt + 180
        let morning = s.morningOn && seen.morningDay != today && m >= s.morningAt && m < s.morningAt + 180
        return (morning && !evening, evening)
    }

    /// Whose message this is: the client's stage, by the code in their name or,
    /// failing that, by the whole name.
    static func stage(of names: [String], in cases: [JarvisCase]) -> (name: String, hex: String)? {
        for name in names {
            for code in codes(in: name) {
                if let c = cases.first(where: { $0.codes.contains(code) }) { return (c.stage, c.hex) }
            }
        }
        for name in names {
            let n = normal(name)
            guard n.count >= 4 else { continue }
            let same = cases.filter { normal($0.name) == n }
            // Two clients under one name: which of them wrote is not known.
            if same.count == 1 { return (same[0].stage, same[0].hex) }
        }
        return nil
    }

    static func codes(in s: String) -> [String] {
        s.uppercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init).filter { w in
            let u = Array(w.unicodeScalars)
            return u.count == 6 && u[0...1].allSatisfy { ("A"..."Z").contains($0) } && u[2...5].allSatisfy { ("0"..."9").contains($0) }
        }
    }

    /// The tab a failure says was missing, among those Jarvis can open.
    static func tab(in message: String, tool: String) -> String? {
        let m = normal(message + " " + tool)
        let known: [(String, [String])] = [
            ("gem", ["gemini", "gem"]), ("facilfit", ["facil fit", "facilfit"]), ("actuar", ["actuar", "toletus"]),
            ("ediz", ["ediz"]), ("ato", ["ato", "whatsapp"]), ("painel", ["painel"]), ("drive", ["drive"]), ("zoho", ["zoho", "email"]),
        ]
        let words = " \(m) "
        return known.first { $0.1.contains { words.contains(" \($0) ") } }?.0
    }

    /// Tasks that only read, and so may be repeated from a card. Anything that
    /// writes or sends opens in Jarvis.
    static let readOnlyTools: Set<String> = ["auditoria_comercial", "rastreio_cliente", "mascara_pendente", "reunioes_descricao"]
}
