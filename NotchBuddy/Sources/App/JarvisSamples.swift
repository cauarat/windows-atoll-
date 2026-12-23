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
        case "inbox", "empty", "down":
            var failed = n(.audit, gym, "Toletus", "#F4505E"); failed.good = false
            failed.reasons = ["2 parcelas vencidas, somando R$ 780,00", "Contrato ainda sem assinatura"]
            var stage = n(.stage, studio, "Aguardando despacho", "#9776C6"); stage.detail = "Aguardando contato"
            let list = [(failed, 12), (mask, 44), (stage, 185), (n(.arrival, "Clube Teste", "Aguardando contato", "#5ACBE2"), 310)]
            store.previewList(scene != "inbox" ? [] : list.map { sample, minutes in
                var one = sample; one.id = "sample|\(sample.kind.rawValue)"; one.at = Date(timeIntervalSinceNow: -60 * Double(minutes)); return one
            }, down: scene == "down")
        case "evening": store.preview(nil, day: day(evening: true))
        default: store.preview(nil, day: day(evening: false))
        }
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
