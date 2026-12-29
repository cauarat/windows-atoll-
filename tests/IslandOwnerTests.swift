import Foundation

/// The reported bug, written down: clicking Mattermost and then Now Playing
/// left Now Playing's character — a red heart with a sprout, which reads as an
/// apple — sitting inside Mattermost's message list. Focus had moved and the
/// view had not, and the one Mochi took his position from one and his face
/// from the other.
@main
enum IslandOwnerTests {
    static var failures = 0

    static func checkTrue(_ label: String, _ value: Bool) {
        if value { print("  ✓ \(label)") }
        else { print("  ✗ \(label)"); failures += 1 }
    }

    static func check(_ label: String, _ got: CGFloat, _ expected: CGFloat) {
        if got == expected { print("  ✓ \(label)") }
        else {
            print("  ✗ \(label)")
            print("    got:      \(got)")
            print("    expected: \(expected)")
            failures += 1
        }
    }

    static func check(_ label: String, _ got: IslandOwner.Owner, _ expected: IslandOwner.Owner) {
        if got == expected { print("  ✓ \(label)") }
        else {
            print("  ✗ \(label)")
            print("    got:      \(got)")
            print("    expected: \(expected)")
            failures += 1
        }
    }

    static let mattermost = "integration_mattermost"
    static let ato = "integration_ato"
    static let music = "integration_music"

    /// The message card's heights, for the TypeScript twin to check itself
    /// against. `core/layout.ts` carries a hand-kept copy of every number in
    /// here, the cap included — and a cap that drifts is an island that grows
    /// past the window it is drawn in on one platform and not the other.
    /// Every combination worth asking, for windows/src/core/owner.ts to answer
    /// the same way: on Windows an Ato card has to wear Ato as it does here.
    static func dumpOwner() {
        let views: [IslandView] = [.overview, .messages, .message, .prompt, .approval]
        let ids: [String?] = [nil, mattermost, ato, music]
        for view in views {
            for list in ids { for all in [false, true] { for active in ids { for focus in ids {
                let owner = IslandOwner.owner(view: view, listSource: list, listShowsAll: all,
                                              activeMessageSource: active, focusID: focus)
                let said: String
                switch owner {
                case .pill(let id):  said = id
                case .everyService:  said = "*"
                case .none:          said = "-"
                }
                print([view.rawValue, list ?? "-", all ? "1" : "0", active ?? "-", focus ?? "-", said]
                        .joined(separator: "\t"))
            } } } }
        }
    }

    /// Where the one Mochi sleeps with his pill, for the TypeScript twin.
    static func dumpWears() {
        for view in IslandView.allCases {
            for expanded in [false, true] {
                print([view.rawValue, expanded ? "1" : "0",
                       IslandOwner.wearsPresence(view: view, expanded: expanded) ? "1" : "0"]
                        .joined(separator: "\t"))
            }
        }
    }

    static func dump() {
        for (canReply, open) in [(false, false), (false, true), (true, false), (true, true)] {
            let tray = IslandView.emojiTrayHeight(canReply: canReply, open: open)
            for attachments in [0, 1, 3] {
                for notice in [false, true] {
                    for overflow in [CGFloat(0), 40, 200, 10_000] {
                        let h = IslandView.messageHeight(attachmentCount: attachments,
                                                         notice: notice,
                                                         bodyOverflow: overflow + tray)
                        print("\(attachments)\t\(notice)\t\(Int(overflow))\t\(canReply)\t\(open)\t\(Int(h))")
                    }
                }
            }
        }
    }

    /// The card for writing to somebody, the same way: how tall it is, and how
    /// much of what is written it shows before the words scroll.
    static func dumpWriting() {
        for open in [false, true] {
            for attachments in [0, 1] {
                for notice in [false, true] {
                    for draft in [CGFloat(-20), 0, 52, 300, 10_000] {
                        let h = IslandView.messageHeight(
                            attachmentCount: attachments, notice: notice,
                            bodyOverflow: IslandView.writingOverflow(draft: draft, emojisOpen: open))
                        let room = IslandView.writingRoom(draft: draft, emojisOpen: open,
                                                          attachmentCount: attachments, notice: notice)
                        print("\(attachments)\t\(notice)\t\(Int(draft))\t\(open)\t\(Int(h))\t\(Int(room))")
                    }
                }
            }
        }
    }

    static func main() {
        if CommandLine.arguments.contains("--dump-writing") { dumpWriting(); return }
        if CommandLine.arguments.contains("--dump-owner") { dumpOwner(); return }
        if CommandLine.arguments.contains("--dump-wears") { dumpWears(); return }
        if CommandLine.arguments.contains("--dump") { dump(); return }

        print("")
        print("He sleeps with his pill at rest, and only in the pill's own cards when open")
        checkTrue("at rest he is his pill's mascot, whatever view is underneath",
                  IslandView.allCases.allSatisfy { IslandOwner.wearsPresence(view: $0, expanded: false) })
        checkTrue("Home, open", IslandOwner.wearsPresence(view: .overview, expanded: true))
        checkTrue("a message card", IslandOwner.wearsPresence(view: .message, expanded: true))
        checkTrue("a message list", IslandOwner.wearsPresence(view: .messages, expanded: true))
        checkTrue("never beside an approval", !IslandOwner.wearsPresence(view: .approval, expanded: true))
        checkTrue("never beside a question", !IslandOwner.wearsPresence(view: .question, expanded: true))
        checkTrue("never in the chat", !IslandOwner.wearsPresence(view: .prompt, expanded: true))
        checkTrue("never on the timer", !IslandOwner.wearsPresence(view: .timer, expanded: true))
        checkTrue("never while he greets", !IslandOwner.wearsPresence(view: .greeting, expanded: true))

        print("")
        print("A message list wears the service it is showing")
        check("Mattermost's list is Mattermost's, whoever holds focus",
              IslandOwner.owner(view: .messages, listSource: mattermost,
                                listShowsAll: false, activeMessageSource: nil,
                                focusID: music),
              .pill(mattermost))
        check("and Ato's is Ato's",
              IslandOwner.owner(view: .messages, listSource: ato,
                                listShowsAll: false, activeMessageSource: nil,
                                focusID: music),
              .pill(ato))
        check("focus agreeing with the list changes nothing",
              IslandOwner.owner(view: .messages, listSource: mattermost,
                                listShowsAll: false, activeMessageSource: nil,
                                focusID: mattermost),
              .pill(mattermost))

        print("")
        print("The queue over both services wears its own face")
        check("listShowsAll belongs to nobody in particular",
              IslandOwner.owner(view: .messages, listSource: nil,
                                listShowsAll: true, activeMessageSource: nil,
                                focusID: mattermost),
              .everyService)
        check("and it wins even when a list source is somehow still set",
              IslandOwner.owner(view: .messages, listSource: mattermost,
                                listShowsAll: true, activeMessageSource: nil,
                                focusID: music),
              .everyService)

        print("")
        print("A message card wears the sender's service")
        check("the open message decides, not focus",
              IslandOwner.owner(view: .message, listSource: nil,
                                listShowsAll: false, activeMessageSource: ato,
                                focusID: music),
              .pill(ato))
        check("with no message open it falls back to focus",
              IslandOwner.owner(view: .message, listSource: nil,
                                listShowsAll: false, activeMessageSource: nil,
                                focusID: music),
              .pill(music))

        print("")
        print("Views that speak for nobody fall back to focus")
        for view in [IslandView.overview, .timer, .note, .approval] {
            check("\(view.rawValue) follows focus, ignoring any open list",
                  IslandOwner.owner(view: view, listSource: mattermost,
                                    listShowsAll: true, activeMessageSource: ato,
                                    focusID: music),
                  .pill(music))
        }

        print("")
        print("With nothing to go on, nobody owns it")
        check("no list and no focus is the default character",
              IslandOwner.owner(view: .messages, listSource: nil,
                                listShowsAll: false, activeMessageSource: nil,
                                focusID: nil),
              .none)
        check("a list with no source falls back to focus",
              IslandOwner.owner(view: .messages, listSource: nil,
                                listShowsAll: false, activeMessageSource: nil,
                                focusID: ato),
              .pill(ato))
        check("an empty focus id is not a pill",
              IslandOwner.owner(view: .overview, listSource: nil,
                                listShowsAll: false, activeMessageSource: nil,
                                focusID: ""),
              .none)

        print("")
        print("How tall the message card has to be")
        let base = IslandConst.viewLayouts[.message]!.height
        check("nothing staged and a body inside its two lines is the card that ships",
              IslandView.messageHeight(attachmentCount: 0, notice: false), base)
        check("a body that fits needs nothing either",
              IslandView.messageHeight(attachmentCount: 0, notice: false, bodyOverflow: 0), base)
        check("a file adds its chip row",
              IslandView.messageHeight(attachmentCount: 1, notice: false),
              base + IslandView.chipRowHeight)
        check("and a refusal adds its line",
              IslandView.messageHeight(attachmentCount: 1, notice: true),
              base + IslandView.chipRowHeight + IslandView.noticeHeight)
        // The only file dropped, turned away: with no row for its reason the
        // drop looked like nothing had happened.
        check("a refusal with nothing staged has its line too",
              IslandView.messageHeight(attachmentCount: 0, notice: true),
              base + IslandView.loneNoticeHeight)
        check("a longer message grows the card by exactly what it overruns",
              IslandView.messageHeight(attachmentCount: 0, notice: false, bodyOverflow: 40),
              base + 40)
        check("a negative overflow is not a shorter card",
              IslandView.messageHeight(attachmentCount: 0, notice: false, bodyOverflow: -40), base)
        // The island is not allowed to grow into a window, so past the cap the
        // body scrolls instead. Checked here because three files read this
        // number and only one of them computes it.
        check("and it stops at the ChatGPT view's height",
              IslandView.messageHeight(attachmentCount: 0, notice: false, bodyOverflow: 10_000),
              IslandView.fullBodyCap)
        check("files on a capped card do not push it past the cap either",
              IslandView.messageHeight(attachmentCount: 3, notice: true, bodyOverflow: 10_000),
              IslandView.fullBodyCap)

        print("")
        print("The emoji under the reply bar")
        func tray(_ canReply: Bool, _ open: Bool, files: Int = 0, overflow: CGFloat = 0) -> CGFloat {
            IslandView.messageHeight(attachmentCount: files, notice: false,
                                     bodyOverflow: overflow + IslandView.emojiTrayHeight(canReply: canReply, open: open))
        }
        check("a card that can be answered has the row of them", tray(true, false), 204)
        check("and opens to show them all", tray(true, true), 394)
        check("a file's chips go on top of either", tray(true, true, files: 1), 426)
        check("a card nobody can answer has none", tray(false, false), base)
        check("whatever the last card was left at", tray(false, true), base)
        check("a long message with them open stops at the cap",
              tray(true, true, overflow: 10_000), IslandView.fullBodyCap)

        print("")
        print("Writing to somebody is the same card")
        // Ato's and Mattermost's people are written to on this card, and it once
        // kept an older look than the card their messages arrive on: no emoji,
        // and shorter by their row. The two heights are one number now.
        func writing(_ open: Bool, files: Int = 0, draft: CGFloat = 0) -> CGFloat {
            IslandView.messageHeight(attachmentCount: files, notice: false,
                                     bodyOverflow: IslandView.writingOverflow(draft: draft, emojisOpen: open))
        }
        check("as tall at rest as the card a message arrives on", writing(false), tray(true, false))
        check("and as tall with all the emoji open", writing(true), tray(true, true))
        check("a file adds its chips to it as well", writing(false, files: 1), tray(true, false, files: 1))
        check("what is written grows it by what it overruns", writing(false, draft: 52), 256)
        func room(_ draft: CGFloat, _ open: Bool) -> CGFloat {
            IslandView.writingRoom(draft: draft, emojisOpen: open, attachmentCount: 0, notice: false)
        }
        check("words that fit are all shown", room(52, false), 52)
        check("past the cap they get what is left of it", room(10_000, false), IslandView.fullBodyCap - 204)
        check("less with the emoji open, which take their share first",
              room(10_000, true), IslandView.fullBodyCap - 394)

        print("")
        print("When the card has to fill the island")
        // What keeps this honest is not the assertions below — the predicate is
        // written in terms of `messageHeight`, so checking one against the other
        // would only restate it. It is that `IslandRootView` now asks this
        // instead of carrying its own threshold. The two were apart once:
        // `islandSize` grew the panel to `messageHeight` while the view decided
        // separately, never asking about the body, so the island went to 650
        // with a 98 pt card in it and the difference drew as an empty band.
        //
        // These pin the boundary, which is the part a reader needs and the part
        // a change to the base height would have to think about.
        checkTrue("a body inside its two lines leaves the card as it ships",
                  !IslandView.messageBodyFillsIsland(bodyOverflow: 0))
        checkTrue("a negative overflow is not a card that fills either",
                  !IslandView.messageBodyFillsIsland(bodyOverflow: -40))
        checkTrue("one point over is already a card that has to fill",
                  IslandView.messageBodyFillsIsland(bodyOverflow: 1))
        checkTrue("and past the cap it still fills, at the cap",
                  IslandView.messageBodyFillsIsland(bodyOverflow: 10_000))

        print("")
        if failures == 0 { print("All island owner tests passed.") }
        else { print("\(failures) failure(s)."); exit(1) }
    }
}
