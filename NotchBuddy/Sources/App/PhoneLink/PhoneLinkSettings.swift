import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import SwiftUI

#if !APPSTORE

// MARK: - Settings → General → Phone
//
// One box, in the style of the others in General. Off by default: turning the switch on starts the
// listener, turning it off stops everything. The pairing code (a QR code and the link) is shown only
// after a click, because whoever holds it can pair.

enum PhoneLinkQR {
    /// The link as a QR code, black on white with a quiet zone, scaled up without smoothing.
    static func image(for text: String, side: CGFloat = 180) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let scale = max(1, floor(side / output.extent.width))
        let scaled = output.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let padded = scaled.composited(over: CIImage(color: .white).cropped(to: scaled.extent.insetBy(dx: -12, dy: -12)))
        let rep = NSCIImageRep(ciImage: padded)
        let image = NSImage(size: rep.size)
        image.addRepresentation(rep)
        return image
    }
}

struct PhoneLinkSettingsBox: View {
    @ObservedObject private var link = PhoneLinkService.shared
    @AppStorage(PhoneLinkService.enabledKey) private var enabled = false
    @AppStorage(PhoneLinkDefaultsFeatures.detailsKey) private var details = false
    @AppStorage(PhoneLinkDefaultsFeatures.answersKey) private var answers = false
    @AppStorage(PhoneLinkDefaultsFeatures.diffsKey) private var diffs = false
    @AppStorage(PhoneLinkDefaultsFeatures.chatKey) private var chat = false
    @AppStorage(PhoneLinkDefaultsFeatures.nowPlayingKey) private var nowPlaying = false
    @AppStorage(PhoneLinkDefaultsFeatures.inboxKey) private var inbox = false
    @AppStorage(PhoneLinkDefaultsFeatures.repliesKey) private var replies = false
    @AppStorage(PhoneLinkDefaultsFeatures.agendaKey) private var agenda = false
    @State private var showCode = false
    @State private var pairing: String?

    var body: some View {
        GroupBox("Phone") {
            VStack(alignment: .leading, spacing: 6) {
                Toggle("Show my agent sessions on my phone", isOn: $enabled)
                    .onChange(of: enabled) { _, on in
                        showCode = false
                        pairing = nil
                        link.setEnabled(on)
                    }
                note("Notchy for iPhone and Android connects to this Mac over your local network, nothing in between. "
                     + "Your phone sees your agents' state and can allow or deny a permission request. "
                     + "Off, nothing listens and nothing is announced on the network.")
                if enabled {
                    status
                    if link.running {
                        Button(showCode ? "Hide the pairing code" : "Show the pairing code") {
                            showCode.toggle()
                            pairing = showCode ? link.pairingLink() : nil
                        }
                        if showCode { pairingCode }
                    }
                }
                Divider().padding(.vertical, 2)
                Toggle("Show session details on the phone", isOn: $details)
                    .disabled(!enabled)
                    .onChange(of: details) { _, _ in link.switchesChanged() }
                note("The steps of each session, its folder name and its last line. Never a path, a prompt or a command's output.")
                Toggle("Show the files an agent changed on the phone", isOn: $diffs)
                    .disabled(!enabled)
                    .onChange(of: diffs) { _, _ in link.switchesChanged() }
                note("File names and the lines that changed, read from the island when the phone asks. Nothing is stored on the phone.")
                Toggle("Let the phone answer Claude Code's questions", isOn: $answers)
                    .disabled(!enabled)
                    .onChange(of: answers) { _, _ in link.switchesChanged() }
                note("The choices of a question show up on the phone, which asks for Face ID or its screen lock before it answers.")
                Toggle("Let the phone chat with my AI providers", isOn: $chat)
                    .disabled(!enabled)
                    .onChange(of: chat) { _, _ in link.switchesChanged() }
                note("Your phone sends text and gets Mochi's answer back. Your Mac calls the providers set up in Chat, with its own keys: no key ever leaves this Mac.")
                Toggle("Show what is playing on the phone, and let it play, pause and skip", isOn: $nowPlaying)
                    .disabled(!enabled)
                    .onChange(of: nowPlaying) { _, _ in link.switchesChanged() }
                note("The song, its cover and where it is, as the island's player shows them. The phone's buttons press the island's.")
                Toggle("Show my messages on the phone", isOn: $inbox)
                    .disabled(!enabled)
                    .onChange(of: inbox) { _, _ in link.switchesChanged() }
                note("The latest messages from Ato, Mattermost and WhatsApp: who sent them, where, and what they said. Never a link or a file.")
                Toggle("Let the phone reply to my messages", isOn: $replies)
                    .disabled(!enabled || !inbox)
                    .onChange(of: replies) { _, _ in link.switchesChanged() }
                note("A reply typed on the phone is sent by this Mac, exactly as the island's reply box sends one.")
                Toggle("Show today's Agenda on the phone", isOn: $agenda)
                    .disabled(!enabled)
                    .onChange(of: agenda) { _, _ in link.switchesChanged() }
                note("Today's meetings from the commercial panel, with their times and where each one stands.")
            }
            .padding(6)
        }
    }

    @ViewBuilder private var status: some View {
        if let error = link.error {
            plain(L("The phone link could not start: \(error)"))
        } else if link.running {
            let port = Int(link.port)
            plain(link.phones == 0
                  ? L("Listening on port \(port). No phone connected.")
                  : L("Listening on port \(port). Phones connected: \(link.phones)."))
            if link.scanAgain {
                note("Notchy could not use its old pairing code, so it made a new one. Phones paired before have to scan the code again.")
            }
        }
    }

    @ViewBuilder private var pairingCode: some View {
        if let text = pairing {
            note("Open Notchy on your phone and scan this code, or paste the link. Your phone and this Mac must be on the same Wi-Fi.")
            if let image = PhoneLinkQR.image(for: text) {
                Image(nsImage: image)
                    .interpolation(.none)
                    .accessibilityLabel(Text("Pairing code"))
            }
            Text(verbatim: text)
                .font(.system(size: 10, design: .monospaced))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Copy the link") {
                    let pasteboard = NSPasteboard.general
                    pasteboard.clearContents()
                    pasteboard.setString(text, forType: .string)
                    // Concealed and transient, so clipboard managers do not keep the pairing secret.
                    pasteboard.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
                    pasteboard.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.TransientType"))
                }
                Button("Pair again") {
                    link.pairAgain()
                    pairing = link.pairingLink()
                }
            }
            note("Pair again makes a new code: the phone paired with the old one is disconnected and has to scan again.")
        } else {
            note("This Mac has no address on a local network right now. Join a Wi-Fi or plug in a cable, then try again.")
        }
    }

    /// A catalogue key (English), translated where it is drawn.
    private func note(_ key: String) -> some View {
        Text(loc: key)
            .font(.system(size: 11))
            .foregroundColor(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// Text already translated.
    private func plain(_ text: String) -> some View {
        Text(verbatim: text)
            .font(.system(size: 11))
            .foregroundColor(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

#endif
