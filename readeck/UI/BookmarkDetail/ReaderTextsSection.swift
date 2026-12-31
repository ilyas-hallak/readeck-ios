import SwiftUI

/// The bookmark's description and the user's own note in the reader's header.
struct ReaderTextsSection: View {
    let description: String?
    let note: String
    let theme: ReaderTheme
    /// Called before a text gets shorter, because the reading progress is measured by the content's height.
    let onShrink: () -> Void

    var body: some View {
        if let description {
            CollapsibleText(text: description, color: theme.secondaryTextColor, onShrink: onShrink)
                .id(description)
        }
        if !note.isEmpty {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "note.text")
                    .foregroundStyle(theme.secondaryTextColor)
                    .accessibilityLabel("Note".localized)
                CollapsibleText(text: note, color: theme.textColor, onShrink: onShrink)
                    .id(note)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(theme.surfaceColor, in: RoundedRectangle(cornerRadius: 12))
        }
    }
}

private struct CollapsibleText: View {
    let text: String
    let color: Color
    let onShrink: () -> Void

    @State private var isExpanded = false
    @State private var isTruncated = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(shownText)
                .lineLimit(isExpanded ? nil : 3)
                // The legacy reader squeezes its header, which would cut lines off.
                .fixedSize(horizontal: false, vertical: true)
                .foregroundStyle(color)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background { truncationProbe }

            if isTruncated || isExpanded {
                Button(isExpanded ? "Show Less".localized : "Show More".localized) {
                    if isExpanded { onShrink() }
                    isExpanded.toggle()
                }
                .buttonStyle(.plain)
                .fontWeight(.medium)
                .foregroundStyle(Color.accentColor)
            }
        }
        .font(.subheadline)
    }

    /// Blank lines would waste the few lines a shortened text has.
    private var shownText: String {
        isTruncated && !isExpanded
            ? text.replacingOccurrences(of: "\\n\\s*\\n", with: "\n", options: .regularExpression)
            : text
    }

    /// Falls back to the clear color when the whole text does not fit into the lines shown.
    private var truncationProbe: some View {
        ViewThatFits(in: .vertical) {
            Text(text).hidden()
            Color.clear
                .onAppear { isTruncated = true }
                .onDisappear { isTruncated = false }
        }
        .accessibilityHidden(true)
    }
}
