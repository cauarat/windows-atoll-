/*
 * Notchy
 *
 * The message model and inbox behind the Mattermost and Ato pills.
 * Adapted from Atoll (DynamicIsland), GPL v3, whose AppNotification and
 * NotificationBridgeManager this replaces in much smaller form. See NOTICE.
 *
 * Copyright (C) 2024-2026 Atoll Contributors
 * Copyright (C) 2026 Notchy Contributors
 *
 * This program is free software: you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation, either version 3 of the License, or
 * (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the
 * GNU General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License
 * along with this program. If not, see <https://www.gnu.org/licenses/>.
 */

import Foundation

// MARK: - Source


// MARK: - Message

struct InboxMessage: Identifiable, Equatable, Sendable {
    enum Kind: String, Sendable {
        case directMessage
        case mention
        case channel
        case generic
    }

    let id: String
    let source: MessageSource
    let kind: Kind
    let sender: String
    /// Nil for a direct message, where the sender is the conversation.
    let channel: String?
    /// What a reply is addressed to — a Mattermost channel, an Ato conversation.
    let conversationID: String?
    /// Variable for one reason: a voice message's transcript arrives after it.
    var body: String
    let timestamp: Date
    let link: URL?
    var isRead: Bool = false
    /// A voice message, when that is what this was. `body` then holds its
    /// transcript, or says it is a voice message while there is none, so the
    /// list, the pill and the banner need to know nothing about audio.
    var audio: InboxAudio? = nil
    /// A photo, when one came. `body` then says so — with what was written
    /// beside it, if anything — for the list, the pill and the banner; the
    /// card draws the photo itself and the caption from here.
    var photo: InboxPhoto? = nil
    /// What the sender wrote, exactly as they wrote it — nil when they wrote
    /// nothing: a voice message, a photo alone, a file. What Copy puts on the
    /// clipboard. `body` cannot stand in for it: it is what the card *says*,
    /// and for those it says "📷 Photo" or "📎 Sent a file".
    var text: String? = nil
    /// Every file that came with it, in the order the service lists them —
    /// the photo and the voice note among them when there is one. The card
    /// draws only those two; Copy hands on all of them, which for a PDF or a
    /// spreadsheet is the only thing the app does with it. Empty when nothing
    /// came, or when the service has not said yet.
    var files: [InboxFile] = []

    /// What Copy hands on for this message, or nil when there is nothing the
    /// sender sent that the app holds.
    var copyContent: MessageCopy? {
        MessageCopy.content(text: text, photo: photo, audio: audio, files: files)
    }

    /// How long ago this arrived.
    ///
    /// Anything inside a minute reads as "now", on either side of it: a server
    /// whose clock runs milliseconds ahead of the Mac stamps a message in the
    /// future, and a formatter reports that faithfully as "in 0 seconds".
    func timeAgo(relativeTo reference: Date = Date()) -> String {
        Self.ago(timestamp, relativeTo: reference)
    }

    /// In the island's language, not the Mac's: they are two settings.
    static func ago(_ date: Date, relativeTo reference: Date = Date()) -> String {
        guard reference.timeIntervalSince(date) >= 60 else { return L("now") }
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = AppLanguage.current.locale
        formatter.unitsStyle = .abbreviated
        return formatter.localizedString(for: date, relativeTo: reference)
    }
}

// MARK: - Inbox

/// What has arrived, from either source.
///
/// Deliberately much smaller than Atoll's NotificationBridgeManager: no disk
/// persistence, no popup styles, no freshness window. Notchy's island already
/// owns how things are presented, so this only has to hold the messages and
/// keep the pills honest.
@MainActor
final class MessageInbox: ObservableObject {
    static let shared = MessageInbox()

    /// Enough to scroll, not enough to grow without bound.
    private static let maxMessages = 50

    @Published private(set) var messages: [InboxMessage] = []
    @Published private(set) var unreadCount = 0

    /// The newest from each source, kept whether or not it has been read.
    ///
    /// `active` is `unread.first`, so the card empties the moment a message is
    /// answered. Home needs the opposite: the last thing each source said, still
    /// there after the notification has folded away. That is what this is for.
    @Published private(set) var lastBySource: [MessageSource: InboxMessage] = [:]

    /// Who spoke most recently — what "take turns" resolves to.
    @Published private(set) var lastSource: MessageSource?

    /// The message the card is on when one was picked out of a list.
    ///
    /// Nil means "whatever is newest and unread", which is how the card behaved
    /// before the list existed and how it still behaves for a message that
    /// arrives on its own.
    @Published private(set) var activeID: String?

    /// The source whose list is open, nil when nobody is in one.
    ///
    /// What tells the card where to go back to: a reply sent from the list
    /// returns to the list, a reply to a message that announced itself does not.
    @Published private(set) var listSource: MessageSource?

    /// True while the list is showing every source at once.
    ///
    /// Not the same as `listSource == nil`, which means no list is open at
    /// all. The card has to tell "nobody is in a list" from "somebody is in
    /// the list of everything", or leaving the combined one would look like
    /// never having opened it.
    @Published private(set) var listShowsAll = false

    /// True while the first-run welcome is up, where a service can already be
    /// signed in to: what arrives is taken in and counted, and announced by
    /// nothing — no sound and no island behind the welcome, no question about
    /// notifications on top of it.
    var isQuiet = false

    private init() {}

    // MARK: - Ingest

    /// Accepts a message. Safe to call with one already held: duplicates are
    /// dropped by id, so a reconnect that replays history cannot re-announce it.
    ///
    /// `announcing` is false for all but the last message of one post that
    /// carried several voice messages, and of the ones missed while nobody was
    /// listening: they are all here and all waiting, and the sound, the island
    /// and the banner say it once.
    func ingest(_ message: InboxMessage, announcing: Bool = true) {
        guard !messages.contains(where: { $0.id == message.id }) else { return }

        messages.insert(message, at: 0)
        if messages.count > Self.maxMessages {
            messages.removeLast(messages.count - Self.maxMessages)
        }
        // One that came while nobody was listening is told late, and may be
        // older than what is here already: it waits its turn, and is not the
        // last thing its source said.
        if (lastBySource[message.source]?.timestamp ?? .distantPast) <= message.timestamp {
            // Set before the cap trims anything: these two outlive the history.
            lastBySource[message.source] = message
            lastSource = message.source

            // What arrives takes the card, the way it did before the list
            // existed — but not out from under someone reading one they picked
            // themselves.
            if listSource == nil { activeID = message.id }
        }
        recount()
        syncPill(for: message.source)

        // Asked for now rather than when the card draws, so the photo is
        // usually here by the time the island has finished opening onto it.
        if let photo = message.photo { InboxPhotoStore.shared.load(photo, from: message.source) }
        // And what was said, for a voice message: written out by the time
        // anyone looks, or as soon after as it takes.
        VoiceTranscripts.shared.consider(message)

        guard announcing, !isQuiet else { return }
        NotificationCenter.default.post(name: .inboxMessageArrived, object: nil)
        // The card is what answers a message; the banner is what makes sure it
        // was seen. Posted after the island has been told, so the notch is
        // already showing the card by the time Notification Center draws.
        MessageNotifier.shared.present(message)
    }

    /// Changes a message already held, without announcing it again — what a
    /// transcript arriving after its voice message does to the card.
    ///
    /// The id cannot change: it is what deduplication and the card key on.
    func update(_ id: String, _ change: (inout InboxMessage) -> Void) {
        guard let index = messages.firstIndex(where: { $0.id == id }) else { return }
        var message = messages[index]
        change(&message)
        guard message.id == id, message != messages[index] else { return }
        messages[index] = message
        if lastBySource[message.source]?.id == id { lastBySource[message.source] = message }
        syncPill(for: message.source)
        if let photo = message.photo { InboxPhotoStore.shared.load(photo, from: message.source) }
        VoiceTranscripts.shared.consider(message)
    }

    /// The size of a photo whose service did not say it, on every message that
    /// has it: known once it has been fetched, and the card then takes its
    /// shape.
    func measured(photo fileID: String, width: Int, height: Int) {
        for message in messages where message.photo?.fileID == fileID && message.photo?.isMeasured == false {
            update(message.id) {
                $0.photo?.pixelWidth = width
                $0.photo?.pixelHeight = height
            }
        }
    }

    func markAllRead() {
        for index in messages.indices where !messages[index].isRead {
            messages[index].isRead = true
            MessageNotifier.shared.withdraw(messages[index].id)
        }
        activeID = nil
        recount()
        for source in MessageSource.allCases { syncPill(for: source) }
    }

    func markRead(_ id: String) {
        guard let index = messages.firstIndex(where: { $0.id == id }) else { return }
        messages[index].isRead = true
        // Answering the one on the card hands on to the next thing waiting —
        // inside the same source while a list is open, so a reply never drops
        // someone into another service's messages.
        if activeID == id {
            activeID = messages.first {
                !$0.isRead && (listSource == nil || $0.source == listSource)
            }?.id
        }
        recount()
        syncPill(for: messages[index].source)
        // Answered here, so the banner must stop offering its own Reply box.
        MessageNotifier.shared.withdraw(id)
    }

    /// Marks everything from one conversation read — what answering it, or
    /// reading it, somewhere other than Notchy does to the notifications
    /// here: a reply from the Ato console or the Mattermost app, a channel
    /// opened on the phone. Only what arrived at or before `date`, when the
    /// service says when it was read: a message that came after the read is
    /// still waiting.
    ///
    /// Returns how many were cleared, so a caller can log when something
    /// actually happened and stay quiet otherwise.
    @discardableResult
    func markRead(conversation conversationID: String, from source: MessageSource,
                  through date: Date? = nil) -> Int {
        let key = conversationID.lowercased()
        let ids = messages.filter { message in
            guard message.source == source, !message.isRead,
                  message.conversationID?.lowercased() == key
            else { return false }
            guard let date else { return true }
            return message.timestamp <= date
        }.map(\.id)
        for id in ids { markRead(id) }
        return ids.count
    }

    func messages(from source: MessageSource) -> [InboxMessage] {
        messages.filter { $0.source == source }
    }

    /// Everything still waiting from one source, newest first.
    ///
    /// Sorted rather than trusted in array order: ``ingest`` always inserts at
    /// the front, so a reconnect replaying its history would otherwise stack
    /// older messages above newer ones.
    func unread(from source: MessageSource) -> [InboxMessage] {
        messages
            .filter { $0.source == source && !$0.isRead }
            .sorted { $0.timestamp > $1.timestamp }
    }

    func unreadCount(for source: MessageSource) -> Int {
        messages.filter { $0.source == source && !$0.isRead }.count
    }

    // MARK: - What the card shows

    /// Everything still waiting, newest first.
    var unread: [InboxMessage] { messages.filter { !$0.isRead } }

    /// A message being answered, kept on its card until the card has said that
    /// it went (`SendGlow`). Answering marks it read, and a read message is
    /// otherwise off the card at once.
    @Published private(set) var answered: InboxMessage?

    func keepOnCard(_ message: InboxMessage) { answered = message }
    /// The card is free for whatever is next. Called often, so it says nothing
    /// when there was nothing to let go of.
    func letCardGo() { if answered != nil { answered = nil } }

    /// The message somebody is writing an answer to, on the card on screen:
    /// the cursor is in it, or there is something on it not sent yet.
    ///
    /// The card stays on it whatever arrives. The next message used to take its
    /// place there and then, and what had been typed went with the old one, or
    /// would have gone to whoever had just written.
    @Published private(set) var answeringID: String?

    /// Told by the reply box on screen, `last` being what it said before: a box
    /// that is done does not let go of one another card has taken up since.
    func answering(_ id: String?, after last: String?) {
        guard id != nil || answeringID == last else { return }
        if answeringID != id { answeringID = id }
    }
    /// The island folded, and what was not sent went with it.
    func letAnswerGo() { if answeringID != nil { answeringID = nil } }

    private func held(on view: IslandView) -> InboxMessage? {
        guard let answeringID, AppState.shared.view == view else { return nil }
        return messages.first { $0.id == answeringID }
    }

    /// The one the card is showing: the message being answered, the one picked
    /// out of a list, or the newest thing not yet answered.
    var active: InboxMessage? {
        if let answered { return answered }
        if let held = held(on: .message) { return held }
        if let activeID, let picked = messages.first(where: { $0.id == activeID }) {
            return picked
        }
        return unread.first
    }

    // MARK: - The list

    /// Puts the card on one particular message, chosen from a list.
    func select(_ id: String) {
        guard messages.contains(where: { $0.id == id }) else { return }
        letCardGo()
        letAnswerGo()
        activeID = id
    }

    /// Opens a source's list. Nothing is picked out of it yet.
    func openList(_ source: MessageSource) {
        letCardGo()
        listSource = source
        listShowsAll = false
        activeID = nil
    }

    /// Opens one list over every source — what the notifications pill shows.
    ///
    /// `listSource` stays nil on purpose: every filter already reads nil as
    /// "any source", so answering walks on through the whole queue instead of
    /// stopping at the end of whichever service it started in.
    func openAllSources() {
        letCardGo()
        listSource = nil
        listShowsAll = true
        activeID = nil
    }

    /// Everything still waiting, whoever it is from, newest first.
    func unreadFromAnySource() -> [InboxMessage] {
        messages
            .filter { !$0.isRead }
            .sorted { $0.timestamp > $1.timestamp }
    }

    /// Leaves the list, so the card goes back to announcing what arrives.
    ///
    /// Called on every collapse, so it has to be free when no list was open:
    /// clearing the selection then would drop the card someone left mid-read.
    func closeList() {
        guard listSource != nil || listShowsAll else { return }
        listSource = nil
        listShowsAll = false
        activeID = nil
    }

    // MARK: - Replying

    /// Sends a reply to wherever the message came from.
    ///
    /// Marking it read is part of answering it, so the card can hand straight on
    /// to whatever else is waiting.
    func reply(to message: InboxMessage,
               text: String,
               attachments: [ReplyAttachment] = []) async throws {
        guard let conversationID = message.conversationID, !conversationID.isEmpty else {
            throw ReplyError.noConversation
        }
        #if DEBUG
        if try await SendGlowRehearsal.answers(message.id) { settle(message); return }
        #endif
        guard attachments.isEmpty || message.source.supportsAttachments else {
            throw ReplyError.noAttachments(message.source.displayName)
        }

        switch message.source {
        case .mattermost:
            try await MattermostClient.shared.sendMessage(
                channelID: conversationID,
                message: text,
                attachments: attachments.map(\.url)
            )
        case .ato:
            try await AtoClient.shared.sendMessage(conversationID: conversationID,
                                                   message: text,
                                                   attachments: attachments.map(\.url))
        case .whatsapp:
            try await WhatsAppWebController.shared.sendMessage(
                chat: conversationID,
                key: WhatsAppRules.key(fromMessageID: message.id),
                text: text,
                attachments: attachments.map(\.url)
            )
        }

        Recap.shared.answered(message.source.pillID)
        settle(message)
    }

    /// Answered. An answer is to a person and not to one line of theirs, so
    /// what they had written before it is done with too, as it is when the
    /// answer is sent from anywhere else. Anything that came since is new.
    private func settle(_ message: InboxMessage) {
        if answeringID == message.id { letAnswerGo() }
        markRead(message.id)
        guard let conversation = message.conversationID else { return }
        markRead(conversation: conversation, from: message.source, through: message.timestamp)
    }

    /// Why a reply could not be sent, in words the card can show as they are.
    enum ReplyError: LocalizedError {
        case noConversation
        case noAttachments(String)

        var errorDescription: String? {
            switch self {
            case .noConversation:
                return "There is nowhere to reply to this one."
            case .noAttachments(let source):
                // Reachable only if a card offered the clip for a source that
                // cannot take one — a bug, but one worth saying out loud
                // rather than dropping the files silently.
                return "\(source) can't take files."
            }
        }
    }

    private func recount() {
        unreadCount = messages.filter { !$0.isRead }.count
    }

    /// Puts what is waiting on the pill: who it is from, and what they said.
    ///
    /// The sender alone was not enough. Once the card folds away, the pill is
    /// all that is left of a message, and a name with no text says only that
    /// something happened. The ticker already scrolls two lines for every other
    /// pill in the island, so the message goes there -- the same shape the
    /// Windows build gives it, so the two do not drift apart.
    private func syncPill(for source: MessageSource) {
        guard let index = AppState.shared.tasks.firstIndex(where: { $0.id == source.pillID })
        else { return }

        let fallback = PillCatalog.definition(for: source.pillID)?.name ?? source.displayName

        guard let latest = messages.first(where: { $0.source == source && !$0.isRead }) else {
            AppState.shared.tasks[index].name = fallback
            AppState.shared.tasks[index].state = .idle
            AppState.shared.tasks[index].steps = []
            AppState.shared.tasks[index].stepIndex = 0
            AppState.shared.tasks[index].pillBadge = nil
            return
        }

        let channel = latest.channel?.trimmed ?? ""
        let origin = channel.isEmpty ? source.displayName : L("in \(channel)")
        AppState.shared.tasks[index].name = latest.sender.isEmpty ? fallback : latest.sender
        AppState.shared.tasks[index].state = .question
        AppState.shared.tasks[index].steps = [origin, latest.body]
        AppState.shared.tasks[index].stepIndex = 1
        // The badge is the pill saying "this one, not the one you are looking
        // at" -- pointless on the pill already in focus.
        AppState.shared.tasks[index].pillBadge =
            AppState.shared.focusId == source.pillID ? nil : .approval
    }
}

extension MessageInbox {
    /// The message Home should show for a choice, or nil when that source has
    /// never said anything.
    ///
    /// Pure over the two stored values, so the rule is testable without an app.
    static func resolveHomeMessage(for content: HomeContent,
                                   last: [MessageSource: InboxMessage],
                                   lastSource: MessageSource?) -> InboxMessage? {
        guard let source = content.source(lastSource: lastSource) else { return nil }
        return last[source]
    }

    var homeMessage: InboxMessage? {
        held(on: .overview)
            ?? Self.resolveHomeMessage(for: AppState.shared.homeContent,
                                       last: lastBySource, lastSource: lastSource)
    }

    /// The message an open reply box is addressed to, or nil when no reply
    /// surface is showing.
    ///
    /// The two surfaces draw different messages on purpose — the pop-up shows
    /// the newest unread, Home shows the last thing a chosen source said — so
    /// the answer depends on which one is up.
    func replyTarget(for view: IslandView) -> InboxMessage? {
        switch view {
        case .message:  return active
        case .overview: return homeMessage
        default:        return nil
        }
    }

    /// Whether a file dropped right now would have somewhere to go.
    ///
    /// Both halves matter: a message with no `conversationID` cannot be
    /// replied to at all, and a source that cannot carry files must not take
    /// a drop it would then have to refuse at send time.
    func replyAcceptsFiles(for view: IslandView) -> Bool {
        // A new message has no message it answers: who it is for decides.
        if view == .compose || view == .direct {
            let composer = MessageComposer.shared
            return composer.recipient != nil && composer.source.supportsAttachments
        }
        guard let message = replyTarget(for: view),
              let conversation = message.conversationID, !conversation.isEmpty
        else { return false }
        return message.source.supportsReply && message.source.supportsAttachments
    }
}

extension Notification.Name {
    /// Posted when any source delivers a message, for the island to react to.
    static let inboxMessageArrived = Notification.Name("notchy.inboxMessageArrived")
    /// Somebody asked to see a source's messages, rather than one arriving.
    static let showMessageCard = Notification.Name("notchy.showMessageCard")
}

extension String {
    /// Whitespace-trimmed, for validating settings fields before a sign-in.
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}

// MARK: - Why the list is empty

/// Deliberately here and not beside the enum in MessageSource.swift. That file
/// is compiled by the test runners, which take a short closed list of sources,
/// and this reaches for the two clients — which are not on that list and drag
/// in the rest of the app behind them. The enum stays testable; this does not
/// need to be.
extension MessageSource {

    /// Why nothing is waiting, when the reason is the connection rather than a
    /// quiet morning. Nil while connected, because then an empty list means
    /// exactly what it says.
    ///
    /// The clients publish much the same cases from separate nested enums;
    /// this is the one place that has to know them all.
    @MainActor var connectionProblem: String? {
        switch self {
        case .mattermost:
            switch MattermostClient.shared.state {
            case .connected:    return nil
            case .connecting:   return L("Connecting…")
            case .disconnected: return L("Not connected.")
            case .failed(let reason): return reason
            }
        case .ato:
            switch AtoClient.shared.state {
            case .connected:    return nil
            case .connecting:   return L("Connecting…")
            case .disconnected: return L("Not connected.")
            case .failed(let reason): return reason
            }
        case .whatsapp:
            switch WhatsAppWebController.shared.state {
            case .connected:    return nil
            case .connecting:   return L("Connecting…")
            case .needsQR:      return L("Scan the QR code in Settings to connect WhatsApp.")
            case .disconnected:
                return WhatsAppSettings.isLinked ? L("Not connected.") : L("Connect WhatsApp in Settings.")
            case .failed(let reason): return reason
            }
        }
    }
}
