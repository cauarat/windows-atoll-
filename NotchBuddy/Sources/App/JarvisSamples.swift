#if !APPSTORE

import Foundation

/// Made-up notices for `NOTCHY_SEED_JARVIS`. No real client is in here.
@MainActor
enum JarvisSamples {
    static func fill(_ scene: String, _ store: JarvisStore) {
        func n(_ kind: JarvisKind, _ name: String, _ about: String, _ hex: String) -> JarvisNotice {
            JarvisNotice(id: "sample|\(scene)", kind: kind, caseID: "sample", code: "AA0000", system: "Toletus",
                         name: name, about: about, hex: hex, profile: "https://example.invalid/")
        }
        let gym = "Academia Exemplo", studio = "Studio Modelo", box = "Box Fictício"
        var mask = n(.mask, box, "", "#F5A524"); mask.id = "sample|mask"
        var tracking = n(.tracking, gym, "", "#FF8A3D"); tracking.detail = "pronto"
        switch scene {
        case "arrival": store.preview(n(.arrival, gym, "Aguardando contato", "#5ACBE2"))
        case "auditing": store.preview(n(.arrival, gym, "Aguardando contato", "#5ACBE2"), phase: .working(L("Auditing")))
        case "failed", "failed1", "failed4":
            var a = n(.audit, gym, "Toletus", "#F4505E"); a.good = false
            a.reasons = [
                "2 parcela(s) VENCIDA(s), somando R$ 780,00 (e mais 1 a vencer)",
                "sem formalização de assinatura do contrato (ninguém assinou ainda), e nenhum documento assinado anexado em Documentos",
                "3 parcela(s) com mensalidade de R$ 100,00 além do valor inicial — na tabela a mensalidade é R$ 120,00. Corrigir o cadastro antes da implantação",
                "comentário de Ana em 10/12/2026 cita R$ 100,00 — acordo fora do padrão do contrato",
            ]
            a.reasons = Array(a.reasons.prefix(scene == "failed" ? 2 : scene == "failed1" ? 1 : 4))
            store.preview(a)
        case "passed": store.preview(n(.audit, gym, "Toletus", "#49B47F"))
        case "sending": store.preview(n(.audit, gym, "Toletus", "#49B47F"), phase: .sending("procurando o contato no Ato", stops: true))
        case "again":
            store.preview(n(.audit, gym, "Toletus", "#49B47F"),
                          phase: .again(L("A message already went to this client, \("21/12, 09:14"). Send another?")), pinned: true)
        case "sent": store.preview(n(.audit, gym, "Toletus", "#49B47F"), phase: .said("Enviada, senhor. O contato ficou com a equipe de exemplo.", good: true))
        case "unsure":
            store.preview(n(.audit, gym, "Toletus", "#49B47F"), phase: .said(
                "Apertei Iniciar conversa e passei do prazo esperando a confirmação, senhor. NÃO SEI se saiu — confira a conversa antes de repetir.", good: false))
        case "stopped":
            store.preview(n(.audit, gym, "Toletus", "#49B47F"), phase: .stopped("Cancelei antes de enviar, senhor. A conversa ficou montada no Ato."))
        case "stage":
            var s = n(.stage, studio, "Aguardando despacho", "#9776C6"); s.detail = "Aguardando contato"
            store.preview(s)
        case "minutes", "recording":
            var m = n(scene == "minutes" ? .minutes : .recording, studio, L("Today's meeting, \("14h")"), "#49B47F")
            m.minutesURL = "https://example.invalid/ata"
            if scene == "recording" { m.recordingURL = "https://example.invalid/video" }
            store.preview(m)
        case "mask": store.preview(mask)
        case "masktext":
            store.preview(mask, phase: .reading("1ª conexão realizada com a responsável do Box Fictício.\n\nForam apresentados o cadastro de alunos, os planos e a agenda de aulas. A responsável vai enviar a planilha de alunos até sexta.\n\nPróximo passo: conferir a planilha e marcar a 2ª conexão.\n\n(Texto de exemplo)"), pinned: true)
        case "maskconfirm": store.preview(mask, phase: .confirm(.approve), pinned: true)
        case "maskredo": store.preview(mask, phase: .confirm(.redo), pinned: true)
        case "maskfilling": store.preview(mask, phase: .working(L("Filling in the panel"), step: "procurando o caso no painel…"), pinned: true)
        case "maskposted":
            store.preview(mask, phase: .panel(JarvisPanel(
                state: .posted, words: "A máscara foi postada no caso do painel e na ficha Toletus AA0000; reli os dois.")), pinned: true)
        case "maskleft":
            store.preview(mask, phase: .panel(JarvisPanel(
                state: .posted, words: "A máscara foi postada no caso do painel e na ficha Toletus AA0000; reli os dois.",
                left: ["Migração está como Não, e a máscara diz Sim; não troquei",
                       "Protocolo e Telefone são campos do formulário do encontro; sem ele, não foram lançados"])), pinned: true)
        case "maskreview":
            store.preview(mask, phase: .panel(JarvisPanel(
                state: .review, words: "A máscara AINDA NÃO foi postada: o formulário está preenchido, e ela entra no caso e na ficha quando o senhor clicar em Revisar decisão e em Confirmar resultado, no painel. Parei porque a data e a hora da call precisam da sua conferência.")), pinned: true)
        case "maskother":
            store.preview(mask, phase: .panel(JarvisPanel(
                state: .doubt, words: "O caso já tem uma máscara do Backoffice, de 21/12 às 12:22 (equipe de exemplo), com texto diferente desta. Se foi o senhor que a editou, está certo; esta versão NÃO foi postada.")), pinned: true)
        case "maskfailed":
            store.preview(mask, phase: .panel(JarvisPanel(
                state: .failed, words: "A máscara NÃO foi postada: o painel não abriu no Chrome do JARVIS.")), pinned: true)
        case "standby":
            var s = n(.standby, "", "", "#C4705F"); s.count = 32
            store.preview(s)
        case "session": store.preview(n(.session, "", "Toletus", "#F5A524"))
        case "task":
            var t = n(.task, studio, "copiar_mascara", "#F4505E"); t.detail = "Não deu: a aba do Painel estava fechada."
            store.preview(t)
        case "tracking": store.preview(tracking)
        case "opened": store.preview(tracking, phase: .opened, pinned: true)
        case "draft":
            store.preview(tracking, phase: .draft("Olá, Maria! O equipamento da Academia Exemplo foi despachado pela Transportadora Fictícia. Nota 0000, prazo de 5 dias úteis.\n\n(Texto de exemplo)"), pinned: true)
        case "empty", "down": store.previewBoard(JarvisReading(), down: scene == "down")
        case "inbox": store.previewBoard(board())
        case _ where scene.hasPrefix("inbox-"):
            // "inbox-todo" is one colour whole.
            store.previewBoard(board(), color: JarvisColor(rawValue: String(scene.dropFirst(6))))
        case _ where scene.hasPrefix("card-"):
            // "card-mask" is the first mask of it, opened.
            store.previewBoard(board(), opening: String(scene.dropFirst(5)))
        case "evening": store.preview(nil, day: day(evening: true))
        default: store.preview(nil, day: day(evening: false))
        }
    }

    /// A panel with something in every colour, and an error in three of them.
    /// It goes through the same rules as the real one.
    private static func board() -> JarvisReading {
        let now = Date(), hour: TimeInterval = 3600, day = 24 * hour
        var r = JarvisReading()
        func client(_ name: String, _ code: String, _ stage: String, returns: Double? = nil, since: Double = 0, failed: Bool = false) -> JarvisCase {
            var c = JarvisCase(id: "sample-\(code)", name: name, stage: stage, hex: JarvisStage.hex(stage), codes: [code], system: "Toletus", code: code,
                               owners: ["Ana"], trackingStuck: false)
            c.returnsAt = returns.map { now.addingTimeInterval($0 * day) }
            c.standbySince = now.addingTimeInterval(-since * day)
            if failed { c.audit = JarvisAudit(approved: false, when: "", reasons: ["2 parcelas vencidas"], brand: "Toletus") }
            r.cases.append(c)
            return c
        }
        for (i, c) in [("Academia Exemplo", -12.0, 55.0), ("Studio Modelo", -11, 48), ("Box Fictício", -9, 41), ("Clube Teste", -6, 33), ("Espaço Amostra", -3, 27),
                       ("Arena Exemplo", 1, 12), ("Academia Modelo", 2, 9), ("Studio Fictício", 2.9, 6)].enumerated() {
            _ = client(c.0, "AA00\(10 + i)", JarvisStage.standby, returns: c.1, since: c.2)
        }
        r.arrivals = [("Box Teste", "Contrato pendente", 0.35), ("Clube Amostra", "Contrato pendente", 0.75), ("Espaço Exemplo", "Contrato pendente", 2.1),
                      ("Arena Modelo", "Aguardando contato", 3.1), ("Academia Fictícia", "Aguardando contato", 5.1), ("Studio Teste", "Aguardando contato", 6.1),
                      ("Box Amostra", "Aguardando contato", 8.1)].enumerated().map { i, a in
            let c = client(a.0, "BB00\(10 + i)", a.1, failed: i == 0)
            return JarvisArrival(caseID: c.id, name: c.name, stage: a.1, hex: c.hex, at: now.addingTimeInterval(-a.2 * hour), id: c.id)
        }
        let went = [("agendar_reuniao", "Não encontrou horário para a 1ª conexão."), ("auditoria_comercial", "Não conseguiu ler o cadastro do cliente."),
                    ("enviar_whatsapp", "A mensagem não saiu."), ("restaurar_sessoes", "A sessão do painel expirou.")]
        r.faults = [("Academia Exemplo", "AA0010"), ("Clube Teste", "AA0013"), ("Box Fictício", "AA0012"), ("Studio Modelo", "AA0011"), ("Espaço Amostra", "AA0014"),
                    ("Arena Exemplo", "AA0015"), ("Academia Modelo", "AA0016"), ("Studio Fictício", "AA0017")].enumerated().map { i, who in
            let ago = i == 0 ? 0.6 : i < 5 ? Double(i) * 0.9 : 24 + Double(i)
            return JarvisFault(id: "\(i)", origin: "ferramenta", tool: went[i % 4].0, code: "exemplo", message: went[i % 4].1, client: who.1,
                               last: now.addingTimeInterval(-ago * hour).timeIntervalSince1970, seen: false, clients: [who.1], times: i == 0 ? 3 : 1)
        }
        let waiting = [("Studio Amostra", 1.1), ("Arena Fictícia", 3.1), ("Clube Exemplo", 25)].enumerated().map { i, m in
            (client(m.0, "CC00\(10 + i)", "Aguardando contato").code, m.1)
        }
        r.masks = waiting.map { JarvisMask(client: $0.0, at: now.addingTimeInterval(-$0.1 * hour)) }
        r.comments = [JarvisComment(id: "1", client: client("Espaço Fictício", "DD0010", "Aguardando contato").code,
                                    text: "Cliente confirmou a planilha de alunos para sexta.", reason: "", at: now.addingTimeInterval(-4.1 * hour))]
        r.tracks = [JarvisTrack(client: client("Box Exemplo", "EE0010", "Aguardando despacho").code, name: "Box Exemplo", state: "parado", at: now.addingTimeInterval(-2.1 * day))]
        return r
    }

    private static func day(evening: Bool) -> JarvisDay {
        typealias R = JarvisDay.Row
        if evening {
            return JarvisDay(evening: true, clock: "17h30", numbers: [
                (1, L("new client")), (3, L("meetings held")), (1, L("mask to review")), (4, L("need you")),
            ], columns: [
                .init(title: L("Arrived today"), rows: [R(text: "Academia Exemplo, Aguardando contato", side: "Bruno")]),
                .init(title: L("Today's meetings"), rows: [R(text: "10h, Box Fictício", side: L("minutes and recording")),
                                                           R(text: "14h, Studio Modelo", side: L("minutes ready")),
                                                           R(text: "16h30, Clube Teste", side: L("no minutes yet"))]),
                .init(title: L("Masks to review"), rows: [R(text: "Clube Teste", side: L("since \("8h")"))]),
                .init(title: L("Left for tomorrow"), rows: [R(text: L("No contact marked"), side: L("\(3) clients")),
                                                            R(text: L("Audit failed"), side: L("1 client")),
                                                            R(text: L("First meeting"), side: "9h")]),
            ])
        }
        return JarvisDay(evening: false, clock: "8h30", numbers: [
            (2, L("new clients")), (3, L("meetings today")), (2, L("masks to review")), (8, L("need you")),
        ], columns: [
            .init(title: L("New clients"), rows: [R(text: "Academia Exemplo, Aguardando contato", side: "Bruno"),
                                                  R(text: "Studio Modelo, Contrato pendente", side: "Ana")]),
            .init(title: L("Today's meetings"), rows: [R(text: "10h, Box Fictício", side: "Aguardando contato"),
                                                       R(text: "14h, Studio Modelo", side: "Aguardando contato"),
                                                       R(text: "16h30, Clube Teste", side: "1ª mensalidade")]),
            .init(title: L("Masks to review"), rows: [R(text: "Box Fictício", side: L("since yesterday")),
                                                      R(text: "Clube Teste", side: L("since \("8h")"))]),
            .init(title: L("Needs you"), rows: [R(text: L("Standby overdue"), side: L("\(4) clients")),
                                                R(text: L("Audit failed"), side: L("1 client")),
                                                R(text: L("No contact marked"), side: L("\(3) clients"))]),
        ])
    }
}

#endif
