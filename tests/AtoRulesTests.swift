import Foundation

/// Which Ato updates reach the notch.
///
/// The frames below were captured off the real `SupportHub` on 2026-11-15,
/// during one test conversation (#323): a customer writing in, the bot
/// answering, the customer picking a queue, the AI's internal summary, and
/// the out-of-hours reply. Ids are the real shapes; the contact's name and
/// number are not in them. Get this rule wrong and the notch is either silent
/// or shows the whole company's WhatsApp.
@main
enum AtoRulesTests {
    static var failures = 0

    static func check(_ label: String, _ got: String, _ expected: String) {
        if got == expected { print("  ✓ \(label)") }
        else {
            print("  ✗ \(label)")
            print("    got:      \(got)")
            print("    expected: \(expected)")
            failures += 1
        }
    }

    static let workspace = "019fcd42-9db6-7e62-88b1-ffa24983e487"
    static let me = "01a17db4-ee0d-7819-b69a-0569e6ab2c67"
    static let myQueue = "01a1d1ba-c280-73ae-b633-e87c4460c83d"      // Backoffice
    static let otherQueue = "01a1d1bb-0619-7fee-928a-8d114ad49c8e"   // Sistema
    static let colleague = "01a17db4-f2ee-7929-88e7-d5fc396a50bd"

    static let memberships = [
        AtoMembership(AgentId: me, WorkspaceId: workspace, WorkspaceName: "Atendimento WhatsApp",
                      DisplayName: "Caua Toledo", QueueIds: [myQueue]),
    ]

    /// An `onConversationUpdated` argument, trimmed to the fields that decide.
    static func frame(status: Int = 1, assigned: String? = nil, queue: String? = nil,
                      sender: Int = 1, at: String = "2026-11-15T19:33:53Z",
                      preview: String? = "Oi", workspace: String = workspace,
                      senderId: String = "6b31de8c-a7f2-4789-a3f2-3956090a830e") -> AtoConversationUpdate {
        var object: [String: Any] = [
            "conversationId": "052278c9-80c1-4b5c-8b16-35ad0966cb14",
            "number": 323,
            "workspaceId": workspace,
            "contactId": "6b31de8c-a7f2-4789-a3f2-3956090a830e",
            "channelType": 2,
            "statusType": status,
            "lastMessageOnUtc": at,
            "lastMessageSenderType": sender,
            "lastMessageSenderId": senderId,
            // Fields the client does not read, present as they are on the wire.
            "unansweredCount": 82, "inAutomation": false, "windowIsOpen": true,
            "validationResult": ["isValid": true, "errors": []],
        ]
        object["assignedToAgentId"] = assigned ?? NSNull()
        object["queueId"] = queue ?? NSNull()
        object["lastMessagePreview"] = preview ?? NSNull()
        let data = try! JSONSerialization.data(withJSONObject: object)
        return try! JSONDecoder().decode(AtoConversationUpdate.self, from: data)
    }

    static func notifies(_ update: AtoConversationUpdate) -> String {
        AtoRules.shouldNotify(update, memberships: memberships) ? "notify" : "quiet"
    }

    static func main() {
        print("Ato — which messages are yours")

        check("a customer on a conversation assigned to you",
              notifies(frame(assigned: me, queue: otherQueue)), "notify")
        check("a customer waiting unassigned in your queue",
              notifies(frame(queue: myQueue)), "notify")
        check("a customer waiting in someone else's queue (the captured #323)",
              notifies(frame(queue: otherQueue)), "quiet")
        check("a customer on a colleague's conversation, even in your queue",
              notifies(frame(assigned: colleague, queue: myQueue)), "quiet")
        check("a customer still in the bot's triage, no queue yet",
              notifies(frame(queue: nil)), "quiet")
        check("ids compare without regard to case",
              notifies(frame(assigned: me.uppercased())), "notify")

        print("Ato — a conversation you are answering")
        // #323 on 2026-11-16: unassigned, in Sistema, and answered by you.
        let answering: Set<String> = ["052278c9-80c1-4b5c-8b16-35ad0966cb14"]
        check("the customer writing back after your reply, unassigned in another queue",
              AtoRules.shouldNotify(frame(queue: otherQueue), memberships: memberships,
                                    engaged: answering) ? "notify" : "quiet", "notify")
        check("the same conversation without your reply stays quiet",
              notifies(frame(queue: otherQueue)), "quiet")
        check("a colleague taking it wins over your reply",
              AtoRules.shouldNotify(frame(assigned: colleague, queue: otherQueue), memberships: memberships,
                                    engaged: answering) ? "notify" : "quiet", "quiet")
        check("your own reply engages you",
              "\(AtoRules.engagement(after: frame(queue: otherQueue, sender: 2, senderId: me), memberships: memberships))",
              "engage")
        check("a colleague's reply does not",
              "\(AtoRules.engagement(after: frame(queue: otherQueue, sender: 2, senderId: colleague), memberships: memberships))",
              "keep")
        check("a colleague being assigned releases you",
              "\(AtoRules.engagement(after: frame(assigned: colleague), memberships: memberships))", "release")
        check("closing releases you",
              "\(AtoRules.engagement(after: frame(status: 4), memberships: memberships))", "release")
        check("the customer writing changes nothing",
              "\(AtoRules.engagement(after: frame(queue: otherQueue), memberships: memberships))", "keep")
        func lookup(_ u: AtoConversationUpdate, engaged: Set<String> = [], checked: Set<String> = []) -> String {
            AtoRules.needsAnswererLookup(u, memberships: memberships, engaged: engaged, checked: checked) ? "ask" : "skip"
        }
        let c323: Set<String> = ["052278c9-80c1-4b5c-8b16-35ad0966cb14"]
        check("an unclaimed customer message outside your queues is worth asking about",
              lookup(frame(queue: otherQueue)), "ask")
        check("not once it has been asked", lookup(frame(queue: otherQueue), checked: c323), "skip")
        check("not when it is already yours", lookup(frame(queue: otherQueue), engaged: c323), "skip")
        check("not in your own queue", lookup(frame(queue: myQueue)), "skip")
        check("not when someone is assigned", lookup(frame(assigned: colleague)), "skip")
        check("not for the bot or an agent", lookup(frame(queue: otherQueue, sender: 3)), "skip")
        check("not when it is closed", lookup(frame(status: 4, queue: otherQueue)), "skip")
        let old = Date(timeIntervalSinceNow: -8 * 24 * 3600), fresh = Date(timeIntervalSinceNow: -3600)
        check("a week without a reply forgets it",
              AtoRules.pruned(["a": old, "b": fresh]).keys.sorted().joined(), "b")

        print("Ato — the lists you chose")
        let c = "052278c9-80c1-4b5c-8b16-35ad0966cb14"
        func with(_ u: AtoConversationUpdate, _ enabled: Set<AtoInboxView>,
                  engaged: Set<String> = [], following: Set<String> = []) -> String {
            AtoRules.shouldNotify(u, memberships: memberships, engaged: engaged,
                                  following: following, enabled: enabled) ? "notify" : "quiet"
        }
        func views(_ u: AtoConversationUpdate, engaged: Set<String> = [], following: Set<String> = []) -> String {
            AtoRules.views(of: u, memberships: memberships, engaged: engaged, following: following)
                .map(\.rawValue).sorted().joined(separator: ",")
        }
        check("someone who never chose gets Minha caixa and Menções",
              AtoInboxView.defaults.map(\.rawValue).sorted().joined(separator: ","), "mentions,mine")
        check("assigned to you is Minha caixa", views(frame(assigned: me, queue: myQueue)), "mine")
        check("unassigned in your team is Pendentes", views(frame(queue: myQueue)), "pending")
        check("one you are answering is Minha caixa", views(frame(queue: otherQueue), engaged: [c]), "mine")
        check("a colleague's that you follow is Acompanhando",
              views(frame(assigned: colleague, queue: myQueue), following: [c]), "following")
        check("yours and followed is both", views(frame(assigned: me), following: [c]),
              "following,mine")
        check("a colleague's you do not follow is nothing", views(frame(assigned: colleague, queue: myQueue)), "")
        check("assigned to you, Minha caixa on", with(frame(assigned: me), [.mine]), "notify")
        check("assigned to you, Minha caixa off", with(frame(assigned: me), [.pending, .following]), "quiet")
        // The report that started this: a team's queue ringing for everyone in it.
        check("your team's queue with Pendentes off stays quiet",
              with(frame(queue: myQueue), AtoInboxView.defaults), "quiet")
        check("your team's queue with Pendentes on", with(frame(queue: myQueue), [.pending]), "notify")
        check("one you are answering, Minha caixa off",
              with(frame(queue: otherQueue), [.pending], engaged: [c]), "quiet")
        check("a colleague's you follow, Acompanhando on",
              with(frame(assigned: colleague), [.following], following: [c]), "notify")
        check("a colleague's you follow, Acompanhando off",
              with(frame(assigned: colleague), AtoInboxView.defaults, following: [c]), "quiet")
        check("following never makes the bot's turn a customer's",
              with(frame(assigned: colleague, sender: 3), [.following], following: [c]), "quiet")
        check("nothing chosen is nothing", with(frame(assigned: me), []), "quiet")
        check("no answerer lookup while Minha caixa is off",
              AtoRules.needsAnswererLookup(frame(queue: otherQueue), memberships: memberships,
                                           engaged: [], checked: [], mineEnabled: false) ? "ask" : "skip", "skip")

        print("Ato — mentions")
        func mention(_ json: String) -> AtoMentionCreated {
            try! JSONDecoder().decode(AtoMentionCreated.self, from: Data(json.utf8))
        }
        check("a note naming you",
              AtoRules.isForMe(mention(#"{"conversationId":"\#(c)","workspaceId":"\#(workspace)","mentionedAgentId":"\#(me.uppercased())","messageId":"m9"}"#),
                               memberships: memberships) ? "yours" : "not", "yours")
        check("a note naming a colleague",
              AtoRules.isForMe(mention(#"{"conversationId":"\#(c)","mentionedAgentId":"\#(colleague)"}"#),
                               memberships: memberships) ? "yours" : "not", "not")
        check("a note in another workspace",
              AtoRules.isForMe(mention(#"{"conversationId":"\#(c)","workspaceId":"11111111-1111-1111-1111-111111111111","mentionedAgentId":"\#(me)"}"#),
                               memberships: memberships) ? "yours" : "not", "not")
        check("a mention that names nobody is nobody's",
              AtoRules.isForMe(mention(#"{"conversationId":"\#(c)"}"#), memberships: memberships) ? "yours" : "not",
              "not")
        let mentionPage = Data(#"""
        {"value":[{"MessageMentionId":"MM-1","MessageId":"m9","MentionedAgentId":"x","StatusType":"Unseen",
          "Message":{"Body":"@Caua pode ver esse?","SenderId":"\#(colleague)"},
          "Conversation":{"ContactId":"6b31de8c-a7f2-4789-a3f2-3956090a830e"}}]}
        """#.utf8)
        let mentionRow = AtoRules.firstMention(inPage: mentionPage)
        check("the note comes with the mention", mentionRow?.Message?.Body ?? "nil", "@Caua pode ver esse?")
        check("and who wrote it", mentionRow?.Message?.SenderId ?? "nil", colleague)
        check("and whose conversation it is", mentionRow?.Conversation?.ContactId ?? "nil",
              "6b31de8c-a7f2-4789-a3f2-3956090a830e")
        check("one card per mention",
              AtoRules.mentionMessageID(mention(#"{"conversationId":"\#(c)","messageId":"m9"}"#), row: mentionRow),
              "ato-mention:mm-1")
        check("the note is found the console's way",
              AtoRules.mentionQuery(agentID: me, conversationID: c).map { "\($0.name)=\($0.value ?? "")" }
                  .joined(separator: "&"),
              "$filter=MentionedAgentId eq \(me) and ConversationId eq \(c)"
                  + "&$orderby=AddedOnUtc desc&$top=1&$expand=Message($select=Body,SenderId),Conversation($select=ContactId)")

        print("Ato — Reclame AQUI")
        func bell(_ type: Int, agent: String = me, details: String? = #"{\"externalId\":151234}"#) -> AtoNotificationEvent {
            let detailsField = details.map { #","detailsJson":"\#($0)""# } ?? ""
            return try! JSONDecoder().decode(AtoNotificationEvent.self, from: Data(
                #"{"notificationId":"n1","workspaceId":"\#(workspace)","agentId":"\#(agent)","type":\#(type),"conversationId":"\#(c)"\#(detailsField)}"#.utf8))
        }
        func notice(_ e: AtoNotificationEvent) -> String {
            AtoRules.complaintNotice(e, memberships: memberships)
                .map { "\($0.kind.rawValue) RA \($0.externalID ?? "-")" } ?? "none"
        }
        check("a new complaint for you", notice(bell(17)), "17 RA 151234")
        check("the consumer's rejoinder", notice(bell(23)), "23 RA 151234")
        check("a deadline at risk and one missed",
              notice(bell(20)) + " / " + notice(bell(21)), "20 RA 151234 / 21 RA 151234")
        check("back to triage", notice(bell(19, details: nil)), "19 RA -")
        check("someone else's bell", notice(bell(17, agent: colleague)), "none")
        check("an assignment is not a complaint", notice(bell(2)), "none")
        check("nor is a mention on the bell — that comes as onMentionCreated", notice(bell(1)), "none")
        check("the case number may come as text",
              AtoRules.externalID(inDetails: #"{"externalId":" 99 "}"#) ?? "nil", "99")
        check("a bell entry's repeat keeps its id",
              AtoRules.complaintMessageID(bell(17)) == AtoRules.complaintMessageID(bell(17)) ? "same" : "different",
              "same")

        print("Ato — conversations you follow")
        func followers(_ json: String) -> AtoFollowersChanged {
            try! JSONDecoder().decode(AtoFollowersChanged.self, from: Data(json.utf8))
        }
        check("you among the followers",
              AtoRules.follows(followers(#"{"conversationId":"\#(c)","followers":[{"agentId":"\#(colleague)"},{"agentId":"\#(me)"}]}"#),
                               memberships: memberships) ? "following" : "not", "following")
        check("you no longer among them",
              AtoRules.follows(followers(#"{"conversationId":"\#(c)","followers":[{"agentId":"\#(colleague)"}]}"#),
                               memberships: memberships) ? "following" : "not", "not")
        check("nobody left following",
              AtoRules.follows(followers(#"{"conversationId":"\#(c)","followers":[]}"#),
                               memberships: memberships) ? "following" : "not", "not")
        check("the list you follow is found the console's way",
              AtoRules.followingQuery(workspaceID: workspace, agentID: me).map { "\($0.name)=\($0.value ?? "")" }
                  .joined(separator: "&"),
              "$filter=WorkspaceId eq \(workspace) and StatusType ne 'Closed' and StatusType ne 'Archived'"
                  + " and AgentStates/any(s: s/AgentId eq \(me) and s/FollowingSinceUtc ne null)"
                  + "&$select=ConversationId&$top=500")

        print("Ato — who spoke last")
        check("the bot (System) answering in your queue",
              notifies(frame(queue: myQueue, sender: 3)), "quiet")
        check("you or a colleague (Agent)",
              notifies(frame(assigned: me, sender: 2)), "quiet")
        check("the AI's internal note",
              notifies(frame(assigned: me, sender: 4)), "quiet")

        print("Ato — conversations that are over, or not ours")
        check("closed", notifies(frame(status: 4, assigned: me)), "quiet")
        check("archived", notifies(frame(status: 5, assigned: me)), "quiet")
        check("waiting on the agent is still open",
              notifies(frame(status: 3, assigned: me)), "notify")
        check("another workspace entirely",
              notifies(frame(assigned: me, workspace: "11111111-1111-1111-1111-111111111111")), "quiet")
        check("nobody signed in means nothing is mine",
              AtoRules.shouldNotify(frame(assigned: me), memberships: []) ? "notify" : "quiet", "quiet")

        print("Ato — one card per message")
        check("repeats of the same message share an id",
              AtoRules.messageID(frame(queue: myQueue)) == AtoRules.messageID(frame(assigned: me))
                  ? "same" : "different", "same")
        check("the next message gets its own",
              AtoRules.messageID(frame(at: "2026-11-15T19:33:53Z"))
                  == AtoRules.messageID(frame(at: "2026-11-15T19:40:00Z")) ? "same" : "different",
              "different")

        print("Ato — what the card says")
        check("the preview is the text", AtoRules.body(frame(preview: "  Oi  ")) ?? "nil", "Oi")
        check("no preview means a file", AtoRules.body(frame(preview: nil)) ?? "nil", "nil")
        check("WhatsApp's tilde is dropped", AtoRules.displayName("~cato") ?? "nil", "cato")
        check("a blank name is no name", AtoRules.displayName(" ~ ") ?? "nil", "nil")
        check(".NET's seven fractional digits still parse",
              AtoRules.date("2026-11-15T19:33:54.8855382Z").map { String(Int($0.timeIntervalSince1970)) } ?? "nil",
              "1794771234")
        check("whole seconds parse too",
              AtoRules.date("2026-11-15T19:33:53Z").map { String(Int($0.timeIntervalSince1970)) } ?? "nil",
              "1794771233")

        print("Ato — tokens and addresses")
        // header.payload.signature, payload {"exp":1794778000}
        let jwt = "eyJhbGciOiJIUzI1NiJ9." + "eyJleHAiOjE3OTQ3NzgwMDB9" + ".sig"
        check("a token's expiry comes from its exp claim",
              AtoRules.expiry(ofJWT: jwt).map { String(Int($0.timeIntervalSince1970)) } ?? "nil",
              "1794778000")
        check("something that is not a JWT has none", AtoRules.expiry(ofJWT: "opaque") == nil ? "nil" : "date", "nil")
        check("the hub carries the token in the query",
              AtoEndpoints.hubURL(token: "abc")?.absoluteString ?? "nil",
              "wss://supportservice-api.prd.o.actuar.cloud/SupportHub?access_token=abc")
        check("a conversation opens in the console",
              AtoEndpoints.conversationLink("052278c9").absoluteString,
              "https://novo.actuar.com/support/workspace?conversation=052278c9")

        print("Ato — sending a file, the console's way")
        check("an upload answers the id a message names",
              AtoRules.storageObjectID(fromUpload: Data(#"{"StorageObjectId":"0f3c-9a","Url":null}"#.utf8)) ?? "nil",
              "0f3c-9a")
        check("an upload that answers no id has failed",
              AtoRules.storageObjectID(fromUpload: Data(#"{"StorageObjectId":""}"#.utf8)) ?? "nil", "nil")
        check("nor does one that answers something else",
              AtoRules.storageObjectID(fromUpload: Data("<html>".utf8)) ?? "nil", "nil")
        let entry = AtoRules.attachment(storageFileID: "0f3c-9a", fileName: "Voice message.m4a",
                                        contentType: "audio/mp4", sizeBytes: 4096)
        check("the attachment entry carries the four fields the console posts",
              entry.keys.sorted().joined(separator: ","),
              "ContentType,FileName,SizeBytes,StorageFileId")
        check("the upload goes to the chat folder",
              AtoEndpoints.storageService.appendingPathComponent("FileUpload/Upload").absoluteString
                  + "?folder=" + AtoEndpoints.chatUploadFolder,
              "https://storageservice-api.prd.o.actuar.cloud/FileUpload/Upload?folder=19")

        print("Ato — voice messages")
        check("[anexo] stands in for a file", AtoRules.isAttachmentPreview("[anexo]") ? "file" : "words", "file")
        check("so does no preview at all", AtoRules.isAttachmentPreview(nil) ? "file" : "words", "file")
        check("words are words", AtoRules.isAttachmentPreview("Oi, tudo bem?") ? "file" : "words", "words")
        check("a sentence in brackets is still words",
              AtoRules.isAttachmentPreview("[urgente] o sistema caiu e ninguém consegue entrar") ? "file" : "words",
              "words")
        check("[anexo] with the file's name after it is a file",
              AtoRules.isAttachmentPreview("[anexo] 5511999990000 - Cliente Exemplo - BV0000 - 2026-11-30 16-14.mp3")
                  ? "file" : "words", "file")
        check("[anexo] with a name that has no extension is a file",
              AtoRules.isAttachmentPreview("[anexo] comprovante") ? "file" : "words", "file")
        check("another tag before a file's name is a file",
              AtoRules.isAttachmentPreview("[imagem] IMG_2026.jpeg") ? "file" : "words", "file")
        check("a tag before a sentence with a full stop is words",
              AtoRules.isAttachmentPreview("[urgente] o sistema caiu de novo.") ? "file" : "words", "words")
        check("a tag before a version number is words",
              AtoRules.isAttachmentPreview("[dúvida] isso mudou na 2.0") ? "file" : "words", "words")
        check("a line that only opens a bracket is words",
              AtoRules.isAttachmentPreview("[sem fechar o colchete") ? "file" : "words", "words")
        // Shared with the Rust twin: the same rows, the same answers.
        let shared = try! JSONSerialization.jsonObject(
            with: Data(contentsOf: URL(fileURLWithPath: "tests/fixtures/ato-announced-row.json"))) as! [String: Any]
        for c in shared["cases"] as! [[String: Any]] {
            let rows = try! JSONDecoder().decode([AtoMessageRow].self,
                                                 from: JSONSerialization.data(withJSONObject: c["rows"]!))
            let update = frame(at: shared["announcedAt"] as! String, preview: c["preview"] as? String)
            check(c["what"] as! String,
                  AtoRules.announcedRow(in: rows, for: update, settled: c["settled"] as! Bool)?.MessageId ?? "none",
                  c["expect"] as? String ?? "none")
        }
        for p in shared["previews"] as! [[String: Any]] {
            let preview = p["preview"] as? String
            check("the file named by \(preview ?? "no preview")", AtoRules.previewedFileName(preview) ?? "none",
                  p["file"] as? String ?? "none")
            check("and whether it is a voice message", "\(AtoRules.previewsVoice(preview))", "\(p["voice"] as! Bool)")
        }
        check("Ato and Mattermost share one rule for audio",
              ["nota.mp3", "x.ogg", "a.pdf"].map { "\(AtoRules.isAudio(contentType: nil, fileName: $0) == InboxAudio.isAudio(contentType: nil, fileName: $0))" }
                  .joined(separator: ","), "true,true,true")
        check("the lookup is the last few customer messages, with their files",
              AtoRules.latestCustomerMessageQuery(conversationID: "052278c9")
                  .map { "\($0.name)=\($0.value ?? "")" }.joined(separator: "&"),
              "$filter=ConversationId eq 052278c9 and SenderType eq 'Customer'"
                  + "&$orderby=AddedOnUtc desc&$top=5&$expand=Attachments")
        check("audio/ogg is audio", AtoRules.isAudio(contentType: "audio/ogg; codecs=opus", fileName: "x") ? "audio" : "not", "audio")
        check("an image is not", AtoRules.isAudio(contentType: "image/jpeg", fileName: "a.ogg") ? "audio" : "not", "not")
        check("octet-stream goes by the name",
              AtoRules.isAudio(contentType: "application/octet-stream", fileName: "PTT-2026.opus") ? "audio" : "not", "audio")
        check("no type goes by the name", AtoRules.isAudio(contentType: nil, fileName: "voz.mp3") ? "audio" : "not", "audio")
        check("a pdf with no type is not", AtoRules.isAudio(contentType: nil, fileName: "nota.pdf") ? "audio" : "not", "not")

        // The OData shape the console reads, enums spelled out.
        let page = Data(#"""
        {"value":[{"MessageId":"m1","Body":null,"AddedOnUtc":"2026-11-19T12:00:00Z","Attachments":[
          {"MessageAttachmentId":"a0","FileName":"foto.jpg","ContentType":"image/jpeg","StorageFileId":"s0"},
          {"MessageAttachmentId":"a1","FileName":"audio.ogg","ContentType":"audio/ogg","SizeBytes":5120,
           "StorageFileId":"s1","DurationSeconds":12.4,"TranscriptionStatusType":"Completed",
           "TranscriptText":"  Oi, meu acesso não abre  ","TranscriptionFailureReason":null}]}]}
        """#.utf8)
        let row = AtoRules.messages(inPage: page)?.first
        check("a page that is not one is not an empty one",
              "\(AtoRules.messages(inPage: Data("nope".utf8))?.count ?? -1)", "-1")
        let note = row.flatMap(AtoRules.voiceNote(in:))
        check("the voice note is the audio file, not the photo", note?.storageFileID ?? "nil", "s1")
        check("its transcript is the trimmed text", note?.transcript.text ?? "nil", "Oi, meu acesso não abre")
        check("its length comes along", note?.duration.map { String($0) } ?? "nil", "12.4")
        check("a message with no audio has no voice note",
              AtoRules.voiceNote(in: AtoMessageRow(MessageId: "m", Body: "x", AddedOnUtc: nil, Attachments: [])) == nil
                  ? "nil" : "note", "nil")

        print("Ato — a message's files")
        let pdfPage = Data(#"""
        {"value":[{"MessageId":"m2","Body":null,"Attachments":[
          {"MessageAttachmentId":"a5","FileName":"boleto.pdf","ContentType":"application/pdf","SizeBytes":80213,
           "StorageFileId":"s5"},
          {"MessageAttachmentId":"a6","FileName":"lost.pdf","ContentType":"application/pdf","StorageFileId":""}]}]}
        """#.utf8)
        let pdfs = AtoRules.messages(inPage: pdfPage)?.first.map(AtoRules.files(in:)) ?? []
        check("a PDF is a file, under its own name, by its storage id",
              pdfs.map { "\($0.fileID) \($0.name) \($0.mimeType) \($0.byteCount)" }.joined(separator: ", "),
              "s5 boleto.pdf application/pdf 80213")
        check("…and is no voice note",
              AtoRules.messages(inPage: pdfPage)?.first.flatMap(AtoRules.voiceNote(in:)) == nil ? "nil" : "note", "nil")
        check("every file comes along, the photo and the voice note too",
              (row.map(AtoRules.files(in:)) ?? []).map(\.fileID).joined(separator: ","), "s0,s1")
        check("a size Ato did not give is zero",
              "\((row.map(AtoRules.files(in:)) ?? []).first?.byteCount ?? -1)", "0")

        print("Ato — a photo on the card")
        // Shared with the Rust twin: the same files, the same photo.
        for c in shared["photos"] as! [[String: Any]] {
            let files = try! JSONDecoder().decode([AtoMessageAttachment].self,
                                                  from: JSONSerialization.data(withJSONObject: c["attachments"]!))
            let row = AtoMessageRow(MessageId: "m", Body: nil, AddedOnUtc: nil, Attachments: files)
            let update = frame(at: shared["announcedAt"] as! String, preview: c["preview"] as? String)
            let photo = AtoRules.photo(in: row, caption: AtoRules.words(update))
            let expect = c["expect"] as? [String: Any]
            func told(_ file: String, _ name: String, _ mime: String, _ bytes: Int, _ caption: String?,
                      _ more: Int, _ gif: Bool) -> String {
                "\(file) “\(name)” \(mime) \(bytes) \(caption ?? "no caption") +\(more)\(gif ? " gif" : "")"
            }
            check(c["what"] as! String,
                  photo.map { told($0.fileID, $0.name, $0.mimeType, $0.byteCount, $0.caption, $0.more, $0.isGIF) } ?? "none",
                  expect.map {
                      told($0["file"] as! String, $0["name"] as? String ?? "", $0["mime"] as? String ?? "",
                           $0["bytes"] as? Int ?? 0, $0["caption"] as? String, $0["more"] as? Int ?? 0,
                           $0["gif"] as? Bool ?? false)
                  } ?? "none")
            if let photo {
                check("…with no size until it is here to be measured, and no smaller copy to ask for",
                      "\(photo.isMeasured) \(photo.cardShowsOriginal) \(photo.canShowInline)", "false true true")
            }
        }

        func status(_ json: String) -> String {
            let file = try! JSONDecoder().decode(AtoMessageAttachment.self, from: Data(json.utf8))
            switch AtoRules.transcript(status: file.TranscriptionStatusType, text: file.TranscriptText) {
            case .none: return "none"
            case .pending: return "pending"
            case .ready(let text): return "ready:\(text)"
            case .failed: return "failed"
            case .skipped: return "skipped"
            case .noSpeech: return "noSpeech"
            }
        }
        check("the hub's number reads the same as OData's name",
              status(#"{"TranscriptionStatusType":2,"TranscriptText":"oi"}"#), "ready:oi")
        check("pending is pending", status(#"{"TranscriptionStatusType":"Pending"}"#), "pending")
        check("a completed transcript with no words is none",
              status(#"{"TranscriptionStatusType":"Completed","TranscriptText":"  "}"#), "none")
        check("an unknown status is none", status(#"{"TranscriptionStatusType":"Later"}"#), "none")
        check("transcription off is none", status(#"{"TranscriptionStatusType":null}"#), "none")

        let pending = InboxAudio(attachmentID: "A1", storageFileID: "s1", fileName: "audio.ogg",
                                 contentType: "audio/ogg", duration: nil, transcript: .pending)
        let event = try! JSONDecoder().decode(AtoMessageTranscribed.self, from: Data(#"""
        {"conversationId":"c","messageId":"m1","messageAttachmentId":"a1",
         "transcriptionStatusType":2,"transcriptText":"Pode me ligar?","durationSeconds":7}
        """#.utf8))
        let applied = AtoRules.applying(event, to: pending)
        check("a transcript event lands on its attachment, whatever the case of the id",
              applied?.transcript.text ?? "nil", "Pode me ligar?")
        check("and brings the length", applied?.duration.map { String($0) } ?? "nil", "7.0")
        let other = InboxAudio(attachmentID: "a2", storageFileID: "s2", fileName: "", contentType: "",
                               duration: nil, transcript: .pending)
        check("but not on another one", AtoRules.applying(event, to: other) == nil ? "nil" : "applied", "nil")

        check("the storage service answers where the file is",
              AtoRules.objectURL(fromStorageObject: Data(#"{"Url":"https://cdn.example/x.ogg?sig=1"}"#.utf8))?
                  .absoluteString ?? "nil", "https://cdn.example/x.ogg?sig=1")
        check("an answer without a url has none",
              AtoRules.objectURL(fromStorageObject: Data(#"{"Url":null}"#.utf8)) == nil ? "nil" : "url", "nil")
        check("nor one that is not a web address",
              AtoRules.objectURL(fromStorageObject: Data(#"{"Url":"file:///etc/passwd"}"#.utf8)) == nil ? "nil" : "url",
              "nil")
        // payload {"TenantId":"t-1","exp":1}
        check("the tenant comes from the token when it says",
              AtoRules.tenantID(ofJWT: "x." + "eyJUZW5hbnRJZCI6InQtMSIsImV4cCI6MX0" + ".s") ?? "nil", "t-1")
        check("and is nil when it does not", AtoRules.tenantID(ofJWT: jwt) ?? "nil", "nil")
        check("the profile names the tenant",
              AtoRules.tenantID(fromProfile: Data(#"{"PersonId":"p","TenantId":"t-9","Name":"x"}"#.utf8)) ?? "nil", "t-9")
        check("a profile without one names none",
              AtoRules.tenantID(fromProfile: Data(#"{"TenantId":""}"#.utf8)) ?? "nil", "nil")

        print("Ato — answered or read somewhere else")
        func settles(_ u: AtoConversationUpdate) -> String { AtoRules.settles(u) ? "done" : "waiting" }
        check("your reply from the console settles what was waiting",
              settles(frame(sender: 2, senderId: me)), "done")
        check("so does a colleague's", settles(frame(sender: 2, senderId: colleague)), "done")
        check("and closing the conversation", settles(frame(status: 4)), "done")
        check("or archiving it", settles(frame(status: 5)), "done")
        check("not the bot answering", settles(frame(sender: 3)), "waiting")
        check("nor the AI", settles(frame(sender: 4)), "waiting")
        check("nor the customer writing again", settles(frame()), "waiting")
        check("nor a colleague merely being assigned", settles(frame(assigned: colleague)), "waiting")
        let readQuery = AtoRules.readStateQuery(agentIDs: [me], conversationIDs: ["c1", "c2"])
        check("the read query is the console's agent-state one, for every conversation at once",
              readQuery?.first { $0.name == "$filter" }?.value ?? "nil",
              "(AgentId eq \(me)) and (ConversationId eq c1 or ConversationId eq c2) and LastReadOnUtc ne null")
        check("asking only for when",
              readQuery?.first { $0.name == "$select" }?.value ?? "nil", "ConversationId,LastReadOnUtc")
        check("nothing waiting, nothing asked",
              AtoRules.readStateQuery(agentIDs: [me], conversationIDs: []) == nil ? "nil" : "query", "nil")
        check("nor without knowing who you are",
              AtoRules.readStateQuery(agentIDs: [], conversationIDs: ["c1"]) == nil ? "nil" : "query", "nil")
        let statesPage = Data(#"""
        {"value":[{"ConversationId":"C1","LastReadOnUtc":"2026-11-15T19:40:00Z"},
                  {"ConversationId":"c2","LastReadOnUtc":null},
                  {"ConversationId":"c1","LastReadOnUtc":"2026-11-15T19:35:00.1234567Z"},
                  {"LastReadOnUtc":"2026-11-15T19:35:00Z"}]}
        """#.utf8)
        let states = AtoRules.readStates(inPage: statesPage)
        check("a never-opened conversation is left out, ids compare lowercased",
              states.keys.sorted().joined(separator: ","), "c1")
        check("of several rows the latest read wins",
              states["c1"].map { ISO8601DateFormatter().string(from: $0) } ?? "nil", "2026-11-15T19:40:00Z")
        check("a page that is not one reads as nothing",
              AtoRules.readStates(inPage: Data("nope".utf8)).isEmpty ? "empty" : "rows", "empty")

        print("Ato — writing to somebody")
        func said(_ q: [URLQueryItem]) -> String {
            q.map { "\($0.name)=\($0.value ?? "")" }.joined(separator: "&")
        }
        check("your own open conversations, the console's \"Minha caixa\", newest first",
              said(AtoRules.mineQuery(workspaceID: workspace, agentID: me, top: 10)),
              "$filter=WorkspaceId eq \(workspace) and StatusType ne 'Closed' and StatusType ne 'Archived'"
                  + " and AssignedToAgentId eq \(me)"
                  + " and SnoozedUntilUtc eq null and SnoozedUntilCustomerReplies eq false"
                  + "&$orderby=LastMessageOnUtc desc,ConversationId desc"
                  + "&$select=ConversationId,ContactId,AssignedToAgentId,LastMessageOnUtc"
                  + "&$expand=Contact($select=DisplayName,PhoneE164)&$top=10")
        check("a contact is found by a piece of their name, whatever its case",
              said(AtoRules.contactSearchQuery(term: "MaRia", top: 20)),
              "$filter=contains(tolower(DisplayName),'maria')&$orderby=DisplayName"
                  + "&$select=ContactId,DisplayName,PhoneE164&$top=20")
        check("a quote in what was typed cannot end the string",
              AtoRules.odataString("d'avila"), "'d''avila'")
        let ana = "11111111-1111-7111-8111-111111111111"
        let bia = "22222222-2222-7222-8222-222222222222"
        let caio = "33333333-3333-7333-8333-333333333333"
        check("the open conversations of several contacts, in one question",
              said(AtoRules.openConversationsQuery(workspaceID: workspace, contactIDs: [ana, bia])),
              "$filter=WorkspaceId eq \(workspace) and (ContactId eq \(ana) or ContactId eq \(bia))"
                  + " and StatusType ne 'Closed' and StatusType ne 'Archived'"
                  + "&$orderby=LastMessageOnUtc desc&$select=ConversationId,ContactId,AssignedToAgentId")

        typealias Open = AtoRules.OpenConversation
        let reach = AtoRules.reach(
            contactIDs: [ana, bia, caio],
            conversations: [
                Open(id: "c-colleague", contactID: ana, assignedTo: colleague),   // newest, not yours
                Open(id: "c-mine", contactID: ana.uppercased(), assignedTo: me.uppercased()),
                Open(id: "c-waiting", contactID: bia, assignedTo: nil),
                Open(id: "c-stranger", contactID: "99999999-9999-7999-8999-999999999999", assignedTo: me),
            ],
            myAgentIDs: [me])
        func way(_ id: String) -> String {
            switch reach[id.lowercased()] {
            case .write(let c)?: return "write \(c)"
            case .open(let c)?:  return "open \(c)"
            case .start?:        return "start"
            case nil:            return "nobody"
            }
        }
        check("a conversation of yours is written into, even behind a colleague's newer one",
              way(ana), "write c-mine")
        check("somebody else's or nobody's is opened in the console, not written into",
              way(bia), "open c-waiting")
        check("no open conversation: one has to be started, in the console",
              way(caio), "start")
        check("a conversation of a contact nobody asked about is ignored",
              String(reach.count), "3")
        check("the console's own new-conversation page, with the contact chosen",
              AtoEndpoints.newConversationLink(contactID: ana).absoluteString,
              "https://novo.actuar.com/support/workspace?newConversation=1&contact=\(ana)")

        print("Ato — what came while nobody was listening")
        // Shared with the Rust twin: the same cases, the same answers.
        let missed = (try! JSONSerialization.jsonObject(
            with: Data(contentsOf: URL(fileURLWithPath: "tests/fixtures/missed-messages.json"))) as! [String: Any])["ato"]
            as! [String: Any]
        let missedSince = AtoRules.date(missed["since"] as? String)!
        check("the open conversations with something newer, newest first",
              said(AtoRules.missedConversationsQuery(workspaceID: workspace, since: missedSince)),
              "$filter=WorkspaceId eq \(workspace) and StatusType ne 'Closed' and StatusType ne 'Archived'"
                  + " and LastMessageOnUtc gt \(missed["queryAfter"] as! String)"
                  + "&$orderby=LastMessageOnUtc desc"
                  + "&$select=ConversationId,Number,ContactId,StatusType,AssignedToAgentId,QueueId,"
                  + "LastMessageOnUtc,LastMessagePreview,LastMessageSenderType&$top=200")
        check("the same, for a service that will not filter by time",
              said(AtoRules.missedConversationsQuery(workspaceID: workspace, since: nil)).contains(" gt ") ? "filtered" : "all",
              "all")
        check("a conversation's last messages, whoever wrote them",
              said(AtoRules.missedMessagesQuery(conversationID: "c-1")),
              "$filter=ConversationId eq c-1&$orderby=AddedOnUtc desc&$top=30&$expand=Attachments")
        let found = AtoRules.missedConversations(
            inPage: try! JSONSerialization.data(withJSONObject: missed["conversations"]!), workspaceID: workspace)!
        check("the ones still waiting: not answered, not closed, not from before",
              found.filter { AtoRules.asItArrived($0, since: missedSince) != nil }.map(\.conversationId)
                  .joined(separator: " "),
              (missed["arrived"] as! [String]).joined(separator: " "))
        check("one the bot answered counts as the customer's, so the same rules choose it",
              "\(AtoRules.asItArrived(found[1], since: missedSince)?.lastMessageSenderType ?? -1)",
              "\(AtoSenderType.customer.rawValue)")
        check("a page that is not one is not an empty one",
              AtoRules.missedConversations(inPage: Data("nope".utf8), workspaceID: workspace) == nil ? "nil" : "list",
              "nil")
        for c in missed["missed"] as! [[String: Any]] {
            let rows = AtoRules.messages(inPage: try! JSONSerialization.data(withJSONObject: ["value": c["rows"]!]))!
            let conversation = found.first { $0.conversationId == c["conversation"] as! String }!
            check(c["what"] as! String,
                  AtoRules.missedMessages(in: conversation, rows: rows, since: missedSince,
                                          readAt: AtoRules.date(c["readAt"] as? String))
                      .map { "\($0.row.MessageId ?? "?") \($0.update.lastMessageOnUtc ?? "?") \($0.update.lastMessagePreview ?? "-")" }
                      .joined(separator: " | "),
                  (c["expect"] as! [String]).joined(separator: " | "))
        }
        func named(_ ids: Any?) -> [InboxFile] {
            (ids as! [String]).map { InboxFile(fileID: $0, name: "", mimeType: "", byteCount: 0) }
        }
        for c in missed["told"] as! [[String: Any]] {
            let held = c["held"] as! [String: Any], later = c["update"] as! [String: Any]
            let update = AtoConversationUpdate(
                conversationId: "c-1", number: nil, workspaceId: workspace, contactId: nil, channelType: nil,
                statusType: nil, assignedToAgentId: nil, queueId: nil, lastMessageOnUtc: later["at"] as? String,
                lastMessagePreview: later["preview"] as? String, lastMessageSenderType: 1, lastMessageSenderId: nil)
            check("already told — " + (c["what"] as! String),
                  "\(AtoRules.isTold(.init(conversationID: held["conversation"] as? String, at: AtoRules.date(held["at"] as? String)!, text: held["text"] as? String, files: named(held["files"])), update, files: named(later["files"])))",
                  "\(c["is"] as! Bool)")
        }
        check("a stamp is the same moment however it is written",
              "\(AtoRules.sameStamp("2026-12-28T13:00:00.5Z", "2026-12-28T13:00:00.500Z")) \(AtoRules.sameStamp("2026-12-28T13:00:00Z", "2026-12-28T13:00:01Z")) \(AtoRules.sameStamp(nil, "2026-12-28T13:00:00Z"))",
              "true false false")

        print("Ato — SignalR records")
        check("a frame splits on the record separator",
              SignalRConnection.records(in: "{}\u{1E}{\"type\":6}\u{1E}").joined(separator: "|"),
              "{}|{\"type\":6}")

        print("")
        if failures == 0 { print("All Ato tests passed.") }
        else { print("\(failures) failure(s)."); exit(1) }
    }
}
