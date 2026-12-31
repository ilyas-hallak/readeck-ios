import Foundation

extension AnnotationMarkup {
    /// JavaScript body that applies `restyledHighlights`, passed as the JSON argument `styles`.
    static let restyleCall = "window.restyleHighlights(JSON.parse(styles));"

    static func scriptArgument(for styles: [HighlightStyle]) -> String? {
        (try? JSONEncoder().encode(styles)).flatMap { String(bytes: $0, encoding: .utf8) }
    }

    /// Reports taps on saved highlights and lets the app restyle them without a reload.
    /// `report` is a JS function expression that receives the highlight ID.
    static func highlightScript(report: String) -> String {
        """
        (function() {
            const report = \(report);
            const bindTap = el => {
                el.addEventListener('click', (event) => {
                    const id = el.getAttribute('data-annotation-id-value');
                    // Links keep working, and a running text selection wins over the tap.
                    if (event.target.closest('a') || !window.getSelection().isCollapsed) return;
                    // Fresh highlights carry a temporary ID until the article reloads.
                    if (!id || id.startsWith('temp-')) return;
                    report(id);
                });
            };
            const savedHighlights = () => [...document.querySelectorAll('rd-annotation[data-annotation-id-value]')];
            savedHighlights().forEach(bindTap);

            window.restyleHighlights = styles => styles.forEach(({ id, color, noteMarker }) => {
                const tags = savedHighlights().filter(el => el.getAttribute('data-annotation-id-value') === id);
                const parts = tags.filter(el => !el.hasAttribute('data-annotation-note'));
                tags.filter(el => el.hasAttribute('data-annotation-note')).forEach(el => el.remove());
                parts.forEach(el => el.setAttribute('data-annotation-color', color));
                const last = parts[parts.length - 1];
                if (!noteMarker || !last) return;
                last.insertAdjacentHTML('afterend', noteMarker);
                bindTap(last.nextElementSibling);
            });
        })();
        """
    }

    /// Styles shared by both readers. A color the app does not know, like the web's "none",
    /// only gets an underline.
    static var highlightCSS: String {
        """
        rd-annotation {
            --highlight-rgb: 142, 142, 147;
            display: inline;
            border-radius: 3px;
            padding: 2px 0;
            border-bottom: 1px solid rgba(var(--highlight-rgb), 0.8);
            transition: background-color 0.3s ease, box-shadow 0.3s ease;
            -webkit-box-decoration-break: clone;
            box-decoration-break: clone;
        }
        \(AnnotationColor.allCases.map(colorRule).joined(separator: "\n"))
        rd-annotation.selected {
            background-color: rgba(var(--highlight-rgb), 0.5);
            box-shadow: 0 0 0 2px rgba(var(--highlight-rgb), 0.6);
        }
        rd-annotation[data-annotation-note] {
            display: inline-block;
            width: 1em;
            height: 1em;
            margin-left: 2px;
            padding: 0;
            border: none;
            border-radius: 0;
            vertical-align: -0.15em;
            background-color: rgb(var(--highlight-rgb));
            -webkit-mask: url('\(noteIcon)') left center / 0.9em no-repeat;
            mask: url('\(noteIcon)') left center / 0.9em no-repeat;
        }
        """
    }

    private static func colorRule(for color: AnnotationColor) -> String {
        """
        rd-annotation[data-annotation-color="\(color.rawValue)"] {
            --highlight-rgb: \(color.cssRGB);
            border-bottom: none;
            background-color: rgba(var(--highlight-rgb), 0.3);
        }
        """
    }

    /// The same sticky note Readeck shows on the web.
    private static let noteIcon = "data:image/svg+xml;charset=utf-8,"
        + "%3Csvg xmlns=%22http://www.w3.org/2000/svg%22 viewBox=%220 0 24 24%22%3E"
        + "%3Cpath d=%22M19 3H5a2 2 0 0 0-2 2v14a2 2 0 0 0 2 2h8l8-8V5a2 2 0 0 0-2-2m-7 16v-7h7z%22/%3E%3C/svg%3E"
}
