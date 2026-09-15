import SwiftUI
import AppKit

/// A notes field that keeps the shape of what you pasted.
///
/// Release notes are usually copied from somewhere they were already rendered -
/// a chat reply, a Notion page, a browser. The clipboard carries several
/// flavours of that copy, and a plain text view takes the flattened one, in
/// which a bullet list is just lines with the markers thrown away:
///
///     rendered:  • Mark leave. Set a half or full day.
///     plain:       Mark leave. Set a half or full day.
///
/// Nothing downstream can recover that - by the time the text is in the field
/// the list is gone. So this reads the rich flavour instead, where the list
/// structure survives, and writes it back as Markdown the store already renders.
struct MarkdownEditor: View {
    @Binding var text: String
    var height: CGFloat

    var body: some View {
        MarkdownTextView(text: $text).frame(height: height)
    }
}

private struct MarkdownTextView: NSViewRepresentable {
    @Binding var text: String

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = PastingTextView.scrollableTextView()
        guard let view = scroll.documentView as? NSTextView else { return scroll }

        view.delegate = context.coordinator
        view.isRichText = false
        view.font = .systemFont(ofSize: 12.5)
        // .labelColor, not white: this is an NSTextView and so keeps whatever
        // colour it is handed. Hardcoded white left the changelog field an
        // invisible white-on-white box for anyone on a Mac set to Light.
        view.textColor = .labelColor
        view.drawsBackground = false
        view.textContainerInset = NSSize(width: 4, height: 6)
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? NSTextView,
              view.string != text else { return }
        view.string = text
    }

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    final class Coordinator: NSObject, NSTextViewDelegate {
        private let text: Binding<String>
        init(text: Binding<String>) { self.text = text }

        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? NSTextView else { return }
            text.wrappedValue = view.string
        }
    }
}

/// The only reason this subclass exists: paste.
private final class PastingTextView: NSTextView {
    override func paste(_ sender: Any?) {
        if let markdown = NSPasteboard.general.asMarkdown() {
            insertText(markdown, replacementRange: selectedRange())
            return
        }
        // No rich flavour to read - an ordinary text copy, already what we want.
        super.pasteAsPlainText(sender)
    }
}

extension NSPasteboard {
    /// The clipboard's rich flavour, rewritten as Markdown. Nil when there is no
    /// rich flavour, or nothing in it worth keeping.
    func asMarkdown() -> String? {
        guard let rich = richAttributedString() else { return nil }

        var lines: [String] = []
        let whole = rich.string as NSString

        whole.enumerateSubstrings(in: NSRange(location: 0, length: whole.length),
                                  options: .byParagraphs) { _, range, _, _ in
            let style = rich.attribute(.paragraphStyle, at: range.location,
                                       effectiveRange: nil) as? NSParagraphStyle
            let depth = style?.textLists.count ?? 0
            var line = whole.substring(with: range)
                .trimmingCharacters(in: .whitespacesAndNewlines)

            if depth > 0 {
                line = Self.withoutMarker(line)
                if line.isEmpty { return }
                // Nested lists keep their depth as indentation.
                lines.append(String(repeating: "  ", count: depth - 1) + "- " + line)
            } else {
                lines.append(line)
            }
        }

        // Collapse the runs of blank lines that rendered HTML tends to carry.
        var out: [String] = []
        for line in lines {
            if line.isEmpty && out.last?.isEmpty != false { continue }
            out.append(line)
        }
        while out.last?.isEmpty == true { out.removeLast() }

        let text = out.joined(separator: "\n")
        return text.isEmpty ? nil : text
    }

    /// Take off the marker the list already carries in its text - "•\t",
    /// "◦\t", "1.\t" - before we add our own.
    ///
    /// Written out rather than as a regular expression: the pattern used Swift's
    /// \u{2022} escape, which ICU does not read, so the class silently matched
    /// nothing and every line arrived as "- •\tMark leave".
    fileprivate static func withoutMarker(_ line: String) -> String {
        var rest = Substring(line)
        if let first = rest.first, "•◦▪‣–—-*".contains(first) {
            rest = rest.dropFirst()
        } else {
            let digits = rest.prefix(while: \.isNumber)
            if !digits.isEmpty,
               let after = rest.dropFirst(digits.count).first, ".)".contains(after) {
                rest = rest.dropFirst(digits.count + 1)
            }
        }
        return rest.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func richAttributedString() -> NSAttributedString? {
        if let data = data(forType: .rtf),
           let value = NSAttributedString(rtf: data, documentAttributes: nil) {
            return value
        }
        if let data = data(forType: .html),
           let value = try? NSAttributedString(
                data: data,
                options: [.documentType: NSAttributedString.DocumentType.html,
                          .characterEncoding: String.Encoding.utf8.rawValue],
                documentAttributes: nil) {
            return value
        }
        return nil
    }
}
