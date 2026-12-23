import SwiftUI

/// The files a message came with, on the message card: an icon for what the
/// first one is, its name, its type and size, and how many more came with it.
///
/// What used to be the single line "📎 Sent a file" — true, and nothing to
/// look at. A click copies the files, as a click on a photo or a voice
/// message does; Open beside Copy still takes you to the conversation.
///
/// `MessageBodyMetrics.fileRowHeight` tall, which is what the card is grown by.
struct InboxFileRow: View {
    let files: [InboxFile]
    var onCopy: (() -> Void)? = nil

    private var first: InboxFile? { files.first }

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color.white.opacity(0.09))
                Image(systemName: InboxFileRow.symbol(for: first))
                    .font(.system(size: 13))
                    .foregroundColor(Color(hex: "#F1F2F4"))
            }
            .frame(width: 28, height: 28)

            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: InboxFileRow.displayName(first))
                    .font(.system(size: 12))
                    .foregroundColor(Color(hex: "#F1F2F4"))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(verbatim: InboxFileRow.detail(first, more: max(0, files.count - 1)))
                    .font(.system(size: 10).monospacedDigit())
                    .foregroundColor(Color(hex: "#6B7079"))
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .frame(height: MessageBodyMetrics.fileRowHeight)
        .contentShape(Rectangle())
        .copiesOnClick(onCopy)
        .help(onCopy == nil ? "" : L("Click to copy"))
    }

    /// The name it was sent under, without any folder a sender's machine put
    /// in front of it.
    static func displayName(_ file: InboxFile?) -> String {
        let name = (file?.name ?? "") as NSString
        let last = name.lastPathComponent
        return last.isEmpty ? "📎" : last
    }

    /// "PDF · 1.2 MB", and "+2" when more files came with it.
    static func detail(_ file: InboxFile?, more: Int) -> String {
        var parts: [String] = []
        if let file {
            let ext = (file.name as NSString).pathExtension
            if !ext.isEmpty {
                parts.append(ext.uppercased())
            } else if let sub = file.mimeType.split(separator: "/").last, !sub.isEmpty {
                parts.append(sub.uppercased())
            }
            if file.byteCount > 0 {
                parts.append(ByteCountFormatter.string(fromByteCount: Int64(file.byteCount),
                                                       countStyle: .file))
            }
        }
        if more > 0 { parts.append("+\(more)") }
        return parts.joined(separator: " · ")
    }

    /// An SF Symbol for the kind of file, by its type or its extension.
    static func symbol(for file: InboxFile?) -> String {
        guard let file else { return "doc" }
        let ext = (file.name as NSString).pathExtension.lowercased()
        let mime = file.mimeType.lowercased()
        if ext == "pdf" || mime == "application/pdf" { return "doc.richtext" }
        if ["xls", "xlsx", "csv", "numbers", "ods"].contains(ext) { return "tablecells" }
        if ["zip", "rar", "7z", "gz", "tar"].contains(ext) { return "doc.zipper" }
        if mime.hasPrefix("image/") { return "photo" }
        if mime.hasPrefix("video/") || ["mp4", "mov", "m4v", "webm", "avi"].contains(ext) { return "film" }
        if InboxAudio.isAudio(contentType: file.mimeType, fileName: file.name) { return "waveform" }
        return "doc.text"
    }
}
