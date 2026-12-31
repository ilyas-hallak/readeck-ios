import SwiftUI
import WebKit

// MARK: - iOS 26+ Native SwiftUI WebView Implementation
// This implementation is available but not currently used
// To activate: Replace WebView usage with hybrid approach using #available(iOS 26.0, *)

@available(iOS 26.0, *)
struct NativeWebView: View {
    let htmlContent: String
    let settings: Settings
    let onHeightChange: (Double, ContentHeightState) -> Void
    var onScroll: ((Double) -> Void)?
    var selectedAnnotationId: String?
    var onAnnotationCreated: ((String, String, Int, Int, String, String) -> Void)?
    var onAnnotationTapped: ((String) -> Void)?
    var onScrollToPosition: ((Double) -> Void)?

    @State private var pageHolder = ReaderWebPageHolder()
    @State private var annotationPollingTask: Task<Void, Never>?
    @State private var scrollPollingTask: Task<Void, Never>?
    @State private var heightTask: Task<Void, Never>?
    @Environment(\.colorScheme) private var colorScheme

    private var webPage: WebPage { pageHolder.page }

    /// Effective reader colors, shared with the surrounding SwiftUI chrome.
    private var theme: ReaderTheme {
        ReaderTheme.resolve(settings: settings, isDarkMode: colorScheme == .dark)
    }

    var body: some View {
        WebKit.WebView(webPage)
            .scrollDisabled(true) // Disable internal scrolling
            // Keeps the themed color behind the page while it is still loading, so
            // no white or gray sliver flashes before the CSS applies.
            .background(theme.backgroundColor)
            .onAppear {
                pageHolder.decider.openExternally = openExternally
                loadStyledContent()
                setupAnnotationMessageHandler()
                setupScrollToPositionHandler()
            }
            .onChange(of: settings.urlOpener) { _, _ in
                pageHolder.decider.openExternally = openExternally
            }
            .onChange(of: htmlContent) { _, _ in
                loadStyledContent()
            }
            .onChange(of: colorScheme) { _, _ in
                loadStyledContent()
            }
            .onChange(of: webPage.isLoading) { _, isLoading in
                if !isLoading {
                    // Update height when content finishes loading
                    measureContentHeight(after: 0.2)
                }
            }
            .onDisappear {
                // Cancel polling tasks to prevent memory leaks
                annotationPollingTask?.cancel()
                scrollPollingTask?.cancel()
                heightTask?.cancel()
            }
    }

    /// Hands a tapped link to the browser, matching the reader's "open original page"
    /// button, which honours the user's in-app vs. default browser preference.
    private func openExternally(_ url: URL) {
        if ReaderLinkPolicy.supportsInAppBrowser(url) {
            URLUtil.open(url: url.absoluteString, urlOpener: settings.urlOpener ?? .inAppBrowser)
        } else {
            // mailto:, tel: and friends cannot be shown in SFSafariViewController.
            URLUtil.openUrlInDefaultBrowser(url: url.absoluteString)
        }
    }

    private func setupAnnotationMessageHandler() {
        // Cancel any existing polling task
        annotationPollingTask?.cancel()

        guard onAnnotationCreated != nil || onAnnotationTapped != nil else { return }

        // Poll for annotation messages from JavaScript
        annotationPollingTask = Task { @MainActor in
            let page = webPage

            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 100_000_000) // Check every 0.1s

                let script = """
                return (function() {
                    const created = window.__pendingAnnotation;
                    const tappedId = window.__pendingAnnotationTap;
                    window.__pendingAnnotation = null;
                    window.__pendingAnnotationTap = null;
                    if (!created && !tappedId) return null;
                    return { created: created || null, tappedId: tappedId || null };
                })();
                """

                do {
                    if let result = try await page.callJavaScript(script) as? [String: Any] {
                        handleAnnotationMessage(result)
                    }
                } catch {
                    // Silently continue polling
                }
            }
        }
    }

    private func handleAnnotationMessage(_ message: [String: Any]) {
        if let tappedId = message["tappedId"] as? String {
            onAnnotationTapped?(tappedId)
        }
        if let created = message["created"] as? [String: Any],
           let color = created["color"] as? String,
           let text = created["text"] as? String,
           let startOffset = created["startOffset"] as? Int,
           let endOffset = created["endOffset"] as? Int,
           let startSelector = created["startSelector"] as? String,
           let endSelector = created["endSelector"] as? String {
            onAnnotationCreated?(color, text, startOffset, endOffset, startSelector, endSelector)
        }
    }

    private func setupScrollToPositionHandler() {
        // Cancel any existing polling task
        scrollPollingTask?.cancel()

        guard let onScrollToPosition else { return }

        // Poll for scroll position messages from JavaScript
        scrollPollingTask = Task { @MainActor in
            let page = webPage

            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 100_000_000) // Check every 0.1s

                let script = """
                return (function() {
                    if (window.__pendingScrollPosition !== undefined) {
                        const position = window.__pendingScrollPosition;
                        window.__pendingScrollPosition = undefined;
                        return position;
                    }
                    return null;
                })();
                """

                do {
                    if let position = try await page.callJavaScript(script) as? Double {
                        onScrollToPosition(Double(position))
                    }
                } catch {
                    // Silently continue polling
                }
            }
        }
    }

    private func measureContentHeight(after delay: Double) {
        heightTask?.cancel()
        heightTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(delay))
            await updateContentHeightWithJS()
        }
    }

    private func updateContentHeightWithJS() async {
        var lastHeight: Double = 0
        var lastState = ContentHeightState.estimated

        // The later attempts are for images that take their time.
        let delays = [0.1, 0.2, 0.5, 1.0, 1.5, 2.0, 3.0, 5.0, 10.0, 15.0, 20.0]
        let attemptsBeforeFallback = 6

        for (index, delay) in delays.enumerated() {
            let attempt = index + 1
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }

            if let (height, state) = await measuredHeight() {
                if abs(height - lastHeight) > 5 || state != lastState {
                    Logger.ui.debug("NativeWebView - JavaScript height updated: \(height)px on attempt \(attempt)")
                    onHeightChange(height, state)
                    lastHeight = height
                    lastState = state
                }

                if attempt >= 2, state == .settled {
                    Logger.ui.debug("NativeWebView - Height stabilized at \(lastHeight)px after \(attempt) attempts")
                    return
                }
            }

            if attempt == attemptsBeforeFallback, lastHeight == 0 {
                Logger.ui.error("NativeWebView - No valid JavaScript height found, using fallback")
                updateContentHeightFallback()
            }
        }
    }

    /// Nil until the whole article is there: the blank page shown before and a half loaded
    /// article have a height as well.
    private func measuredHeight() async -> (Double, ContentHeightState)? {
        let script = """
        if (!window.getContentHeight || document.readyState === 'loading') return null;
        return { height: document.body.scrollHeight, isSettled: \(ContentHeightState.isSettledScript) };
        """
        do {
            guard let result = try await webPage.callJavaScript(script) as? [String: Any],
                  let height = result["height"] as? Double, height > 0 else { return nil }
            return (height, result["isSettled"] as? Bool == true ? .settled : .loading)
        } catch {
            Logger.ui.warning("NativeWebView - Measuring the height failed: \(error)")
            return nil
        }
    }

    private func updateContentHeightFallback() {
        // Simplified fallback calculation
        let fontSize = settings.fontSizeNumeric.map { Int($0) } ?? getFontSize(from: settings.fontSize ?? .extraLarge)
        let lineHeightValue = settings.lineHeight ?? 1.4
        let plainText = htmlContent.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        let characterCount = plainText.count
        let estimatedLines = max(1, characterCount / 80)
        let textHeight = Double(estimatedLines) * Double(fontSize) * lineHeightValue
        let finalHeight = max(400, min(textHeight + 100, 3000))

        Logger.ui.warning("NativeWebView - Using fallback height: \(finalHeight)px")
        onHeightChange(finalHeight, .estimated)
    }

    private func loadStyledContent() {
        let isDarkMode = colorScheme == .dark
        let fontSize = settings.fontSizeNumeric.map { Int($0) } ?? getFontSize(from: settings.fontSize ?? .extraLarge)
        let horizontalMargin = Int(settings.horizontalMargin ?? 16)
        let lineHeightValue = settings.lineHeight ?? 1.4
        let selectedFontFamily = settings.fontFamily ?? .serif

        // Resolve color theme (same source the SwiftUI chrome uses)
        let readerTheme = theme
        let resolvedBgColor = readerTheme.backgroundHex
        let resolvedTextColor = readerTheme.textHex
        let resolvedHeadingColor = readerTheme.headingHex
        let themeIsDark = readerTheme.isDark
        let fontCSS = ReaderFontCSSBuilder.build(fontFamily: selectedFontFamily)
        let codeFontFamily = selectedFontFamily == .monospace
            ? "var(--font-family)"
            : "'SF Mono', Menlo, Monaco, Consolas, monospace"
        Logger.ui.debug("NativeWebView font '\(selectedFontFamily.rawValue)' embedded: \(fontCSS.embedded)")

        // Clean up problematic HTML that kills performance
        let cleanedHTML = ArticleHTMLSanitizer.sanitize(htmlContent)

        let styledHTML = """
        <html>
        <head>
            <meta name="viewport" content="width=device-width, initial-scale=1.0, maximum-scale=1.0, user-scalable=no">
            <meta name="color-scheme" content="\(isDarkMode ? "dark" : "light")">
            <style>
                /* Load selected custom font from app bundle */
                \(fontCSS.fontFaceCSS)

                * {
                    max-width: 100%;
                    box-sizing: border-box;
                }

                html {
                    overflow-x: hidden;
                    width: 100%;
                    background-color: \(resolvedBgColor);
                }

                body {
                    font-family: \(fontCSS.fontStackCSS);
                    line-height: \(lineHeightValue);
                    margin: 0;
                    padding: 16px \(horizontalMargin)px 100px;
                    background-color: \(resolvedBgColor);
                    color: \(resolvedTextColor);
                    font-size: \(fontSize)px;
                    -webkit-text-size-adjust: 100%;
                    -webkit-user-select: text;
                    user-select: text;
                    overflow-x: hidden;
                    width: 100%;
                    word-wrap: break-word;
                    overflow-wrap: break-word;
                }

                body, article, p, li, td, th, blockquote, h1, h2, h3, h4, h5, h6, span, div, a {
                    font-family: \(fontCSS.fontStackCSS) !important;
                }

                h1, h2, h3, h4, h5, h6 {
                    color: \(resolvedHeadingColor);
                    margin-top: 24px;
                    margin-bottom: 12px;
                    font-weight: 600;
                }

                h1 { font-size: \(fontSize * 3 / 2)px; }
                h2 { font-size: \(fontSize * 5 / 4)px; }
                h3 { font-size: \(fontSize * 9 / 8)px; }

                p { margin-bottom: 16px; }

                img {
                    max-width: 100%;
                    height: auto;
                    border-radius: 8px;
                    margin: 16px 0;
                }
                a { color: \(themeIsDark ? "#0A84FF" : "#007AFF"); text-decoration: none; }
                a:hover { text-decoration: underline; }

                blockquote {
                    border-left: 4px solid \(themeIsDark ? "#0A84FF" : "#007AFF");
                    margin: 16px 0;
                    padding: 12px 16px;
                    font-style: italic;
                    background-color: \(themeIsDark ? "rgba(58, 58, 60, 0.3)" : "rgba(0, 122, 255, 0.05)");
                    border-radius: 4px;
                }

                code, pre, kbd, samp {
                    font-family: \(codeFontFamily) !important;
                }

                code {
                    background-color: \(themeIsDark ? "#1C1C1E" : "#f5f5f5");
                    color: \(themeIsDark ? "#ffffff" : "#000000");
                    padding: 2px 6px;
                    border-radius: 4px;
                }

                pre {
                    background-color: \(themeIsDark ? "#1C1C1E" : "#f5f5f5");
                    color: \(themeIsDark ? "#ffffff" : "#000000");
                    padding: 16px;
                    border-radius: 8px;
                    overflow-x: auto;
                    max-width: 100%;
                    white-space: pre-wrap;
                    word-wrap: break-word;
                }

                pre code {
                    font-family: inherit !important;
                }

                ul, ol { padding-left: 20px; margin-bottom: 16px; }
                li { margin-bottom: 4px; }

                table { width: 100%; border-collapse: collapse; margin: 16px 0; }
                th, td { border: 1px solid #ccc; padding: 8px 12px; text-align: left; }
                th { font-weight: 600; }

                hr { border: none; height: 1px; background-color: #ccc; margin: 24px 0; }

                /* Annotation Highlighting - for rd-annotation tags */
                rd-annotation {
                    display: inline;
                    border-radius: 3px;
                    padding: 2px 0;
                    transition: background-color 0.3s ease, box-shadow 0.3s ease;
                    -webkit-box-decoration-break: clone;
                    box-decoration-break: clone;
                }

                /* Yellow annotations */
                rd-annotation[data-annotation-color="yellow"] {
                    background-color: \(AnnotationColor.yellow.cssColor(isDark: isDarkMode));
                }
                rd-annotation[data-annotation-color="yellow"].selected {
                    background-color: \(AnnotationColor.yellow.cssColorWithOpacity(0.5));
                    box-shadow: 0 0 0 2px \(AnnotationColor.yellow.cssColorWithOpacity(0.6));
                }

                /* Green annotations */
                rd-annotation[data-annotation-color="green"] {
                    background-color: \(AnnotationColor.green.cssColor(isDark: isDarkMode));
                }
                rd-annotation[data-annotation-color="green"].selected {
                    background-color: \(AnnotationColor.green.cssColorWithOpacity(0.5));
                    box-shadow: 0 0 0 2px \(AnnotationColor.green.cssColorWithOpacity(0.6));
                }

                /* Blue annotations */
                rd-annotation[data-annotation-color="blue"] {
                    background-color: \(AnnotationColor.blue.cssColor(isDark: isDarkMode));
                }
                rd-annotation[data-annotation-color="blue"].selected {
                    background-color: \(AnnotationColor.blue.cssColorWithOpacity(0.5));
                    box-shadow: 0 0 0 2px \(AnnotationColor.blue.cssColorWithOpacity(0.6));
                }

                /* Red annotations */
                rd-annotation[data-annotation-color="red"] {
                    background-color: \(AnnotationColor.red.cssColor(isDark: isDarkMode));
                }
                rd-annotation[data-annotation-color="red"].selected {
                    background-color: \(AnnotationColor.red.cssColorWithOpacity(0.5));
                    box-shadow: 0 0 0 2px \(AnnotationColor.red.cssColorWithOpacity(0.6));
                }
                /* Custom user CSS */
                \(settings.customCSS ?? "")
            </style>
        </head>
        <body>
            \(cleanedHTML)
            <script>
                function measureHeight() {
                    return Math.max(
                        document.body.scrollHeight || 0,
                        document.body.offsetHeight || 0,
                        document.documentElement.clientHeight || 0,
                        document.documentElement.scrollHeight || 0,
                        document.documentElement.offsetHeight || 0
                    );
                }

                // Make function globally available
                window.getContentHeight = measureHeight;

                // Auto-measure when everything is ready
                function scheduleHeightCheck() {
                    // Multiple timing strategies
                    if (document.readyState === 'loading') {
                        document.addEventListener('DOMContentLoaded', delayedHeightCheck);
                    } else {
                        delayedHeightCheck();
                    }

                    // Also check after images load
                    window.addEventListener('load', delayedHeightCheck);

                    // Force check after layout
                    setTimeout(delayedHeightCheck, 50);
                    setTimeout(delayedHeightCheck, 100);
                    setTimeout(delayedHeightCheck, 200);
                    setTimeout(delayedHeightCheck, 500);
                }

                function delayedHeightCheck() {
                    // Force layout recalculation
                    document.body.offsetHeight;
                    const height = measureHeight();
                    console.log('NativeWebView height check:', height);
                }

                scheduleHeightCheck();

                // Scroll to selected annotation
                \(generateScrollToAnnotationJS())

                // Text Selection and Annotation Overlay
                \(generateAnnotationOverlayJS(isDarkMode: isDarkMode, textColor: resolvedTextColor))

                \(AnnotationMarkup.tapHandlerScript(report: "id => { window.__pendingAnnotationTap = id; }"))
            </script>
        </body>
        </html>
        """
        // Loading with an explicit base URL keeps in-document anchors recognisable
        // for the navigation decider.
        webPage.load(html: styledHTML, baseURL: ReaderWebPageHolder.baseURL)

        // Update height after content loads
        measureContentHeight(after: 0.5)
    }

    private func getFontSize(from fontSize: FontSize) -> Int {
        switch fontSize {
        case .small: return 14
        case .medium: return 16
        case .large: return 18
        case .extraLarge: return 20
        case .custom: return 20
        }
    }

    private func generateAnnotationOverlayJS(isDarkMode: Bool, textColor: String) -> String {
        let highlightLabel = NSLocalizedString("Highlight", comment: "")

        return """
        // Create annotation color overlay
        (function() {
            let currentSelection = null;
            let currentRange = null;
            let selectionTimeout = null;

            // Create overlay container with arrow
            const overlay = document.createElement('div');
            overlay.id = 'annotation-overlay';
            overlay.style.cssText = `
                display: none;
                position: absolute;
                z-index: 10000;
            `;

            // Create arrow/triangle pointing up with glass effect
            const arrow = document.createElement('div');
            arrow.style.cssText = `
                position: absolute;
                width: 20px;
                height: 20px;
                background: rgba(255, 255, 255, 0.15);
                backdrop-filter: blur(20px) saturate(180%);
                -webkit-backdrop-filter: blur(20px) saturate(180%);
                border: 1px solid rgba(255, 255, 255, 0.2);
                border-right: none;
                border-bottom: none;
                top: -11px;
                left: 50%;
                transform: translateX(-50%) rotate(45deg);
                box-shadow: 0 4px 6px rgba(0, 0, 0, 0.1);
            `;
            overlay.appendChild(arrow);

            // Create the actual content container with glass morphism effect
            const content = document.createElement('div');
            content.style.cssText = `
                display: flex;
                background: rgba(255, 255, 255, 0.15);
                backdrop-filter: blur(20px) saturate(180%);
                -webkit-backdrop-filter: blur(20px) saturate(180%);
                border: 1px solid rgba(255, 255, 255, 0.2);
                border-radius: 24px;
                padding: 12px 16px;
                box-shadow: 0 8px 32px rgba(0, 0, 0, 0.3),
                            0 2px 8px rgba(0, 0, 0, 0.15),
                            inset 0 1px 0 rgba(255, 255, 255, 0.3);
                gap: 12px;
                flex-direction: row;
                align-items: center;
            `;
            overlay.appendChild(content);

            // Add localized label
            const label = document.createElement('span');
            label.textContent = '\(highlightLabel)';
            label.style.cssText = `
                color: \(textColor);
                font-size: 16px;
                font-weight: 500;
                margin-right: 4px;
            `;
            content.appendChild(label);

            // Create color buttons with solid colors
            const colors = [
                { name: 'yellow', color: '\(AnnotationColor.yellow.hexColor)' },
                { name: 'red', color: '\(AnnotationColor.red.hexColor)' },
                { name: 'blue', color: '\(AnnotationColor.blue.hexColor)' },
                { name: 'green', color: '\(AnnotationColor.green.hexColor)' }
            ];

            colors.forEach(({ name, color }) => {
                const btn = document.createElement('button');
                btn.dataset.color = name;
                btn.style.cssText = `
                    width: 40px;
                    height: 40px;
                    border-radius: 50%;
                    background: ${color};
                    border: 3px solid rgba(255, 255, 255, 0.3);
                    cursor: pointer;
                    padding: 0;
                    margin: 0;
                    transition: transform 0.2s, border-color 0.2s;
                `;
                btn.addEventListener('mouseenter', () => {
                    btn.style.transform = 'scale(1.1)';
                    btn.style.borderColor = 'rgba(255, 255, 255, 0.6)';
                });
                btn.addEventListener('mouseleave', () => {
                    btn.style.transform = 'scale(1)';
                    btn.style.borderColor = 'rgba(255, 255, 255, 0.3)';
                });
                btn.addEventListener('click', () => handleColorSelection(name));
                content.appendChild(btn);
            });

            document.body.appendChild(overlay);

            // Selection change listener
            document.addEventListener('selectionchange', () => {
                clearTimeout(selectionTimeout);
                selectionTimeout = setTimeout(() => {
                    const selection = window.getSelection();
                    const text = selection.toString().trim();

                    if (text.length > 0) {
                        currentSelection = text;
                        currentRange = selection.getRangeAt(0).cloneRange();
                        showOverlay(selection.getRangeAt(0));
                    } else {
                        hideOverlay();
                    }
                }, 150);
            });

            function showOverlay(range) {
                const rect = range.getBoundingClientRect();
                const scrollY = window.scrollY || window.pageYOffset;

                overlay.style.display = 'block';

                // Center horizontally under selection
                const overlayWidth = 320; // Approximate width with label + 4 buttons
                const centerX = rect.left + (rect.width / 2);
                const leftPos = Math.max(8, Math.min(centerX - (overlayWidth / 2), window.innerWidth - overlayWidth - 8));

                // Position with extra space below selection (55px instead of 70px) to bring it closer
                const topPos = rect.bottom + scrollY + 55;

                overlay.style.left = leftPos + 'px';
                overlay.style.top = topPos + 'px';
            }

            function hideOverlay() {
                overlay.style.display = 'none';
                currentSelection = null;
                currentRange = null;
            }

            function calculateOffset(container, offset) {
                const preRange = document.createRange();
                preRange.selectNodeContents(document.body);
                preRange.setEnd(container, offset);
                return preRange.toString().length;
            }

            function getXPathSelector(node) {
                // If node is text node, use parent element
                const element = node.nodeType === Node.TEXT_NODE ? node.parentElement : node;
                if (!element || element === document.body) return 'body';

                const path = [];
                let current = element;

                while (current && current !== document.body) {
                    const tagName = current.tagName.toLowerCase();

                    // Count position among siblings of same tag (1-based index)
                    let index = 1;
                    let sibling = current.previousElementSibling;
                    while (sibling) {
                        if (sibling.tagName === current.tagName) {
                            index++;
                        }
                        sibling = sibling.previousElementSibling;
                    }

                    // Format: tagname[index] (1-based)
                    path.unshift(tagName + '[' + index + ']');

                    current = current.parentElement;
                }

                const selector = path.join('/');
                console.log('Generated selector:', selector);
                return selector || 'body';
            }

            function calculateOffsetInElement(container, offset) {
                // Calculate offset relative to the parent element (not document.body)
                const element = container.nodeType === Node.TEXT_NODE ? container.parentElement : container;
                if (!element) return offset;

                // Create range from start of element to the position
                const range = document.createRange();
                range.selectNodeContents(element);
                range.setEnd(container, offset);

                return range.toString().length;
            }

            function generateTempId() {
                return 'temp-' + Date.now() + '-' + Math.random().toString(36).substr(2, 9);
            }

            function getTextNodesInRange(range) {
                const textNodes = [];
                const startContainer = range.startContainer;
                const endContainer = range.endContainer;

                // If start and end are the same text node, just return it
                if (startContainer === endContainer && startContainer.nodeType === Node.TEXT_NODE) {
                    return [startContainer];
                }

                const walker = document.createTreeWalker(
                    range.commonAncestorContainer,
                    NodeFilter.SHOW_TEXT,
                    null
                );

                let foundStart = false;
                let node;

                while (node = walker.nextNode()) {
                    if (node === startContainer) {
                        foundStart = true;
                    }
                    if (foundStart && node.textContent.trim().length > 0) {
                        textNodes.push(node);
                    }
                    if (node === endContainer) {
                        break;
                    }
                }

                return textNodes;
            }

            function handleColorSelection(color) {
                if (!currentRange || !currentSelection) return;

                // Generate XPath-like selectors for start and end containers
                const startSelector = getXPathSelector(currentRange.startContainer);
                const endSelector = getXPathSelector(currentRange.endContainer);

                // Calculate offsets relative to the element (not document.body)
                const startOffset = calculateOffsetInElement(currentRange.startContainer, currentRange.startOffset);
                const endOffset = calculateOffsetInElement(currentRange.endContainer, currentRange.endOffset);

                const tempId = generateTempId();

                // Wrap selection in annotation
                try {
                    // Try surroundContents for simple single-element selections
                    const annotation = document.createElement('rd-annotation');
                    annotation.setAttribute('data-annotation-color', color);
                    annotation.setAttribute('data-annotation-id-value', tempId);
                    currentRange.surroundContents(annotation);
                } catch (e) {
                    // For complex selections spanning multiple elements: wrap each text node individually
                    const textNodes = getTextNodesInRange(currentRange);
                    textNodes.forEach((node, index) => {
                        const wrapper = document.createElement('rd-annotation');
                        wrapper.setAttribute('data-annotation-color', color);
                        wrapper.setAttribute('data-annotation-id-value', tempId);
                        if (index > 0) {
                            wrapper.setAttribute('data-annotation-continued', 'true');
                        }

                        const parent = node.parentNode;
                        parent.insertBefore(wrapper, node);
                        wrapper.appendChild(node);
                    });
                }

                // For NativeWebView: use global variable for polling
                window.__pendingAnnotation = {
                    color: color,
                    text: currentSelection,
                    startOffset: startOffset,
                    endOffset: endOffset,
                    startSelector: startSelector,
                    endSelector: endSelector
                };

                // Clear selection and hide overlay
                window.getSelection().removeAllRanges();
                hideOverlay();
            }
        })();
        """
    }

    private func generateScrollToAnnotationJS() -> String {
        guard let selectedId = selectedAnnotationId else {
            return ""
        }

        return """
        // Scroll to selected annotation and add selected class
                function scrollToAnnotation() {
                    // Remove 'selected' class from all annotations
                    document.querySelectorAll('rd-annotation.selected').forEach(el => {
                        el.classList.remove('selected');
                    });

                    // Find and highlight selected annotation
                    const selectedElement = document.querySelector('rd-annotation[data-annotation-id-value="\(selectedId)"]');
                    if (selectedElement) {
                        selectedElement.classList.add('selected');

                        // Get the element's position relative to the document
                        const rect = selectedElement.getBoundingClientRect();
                        const scrollTop = window.pageYOffset || document.documentElement.scrollTop;
                        const elementTop = rect.top + scrollTop;

                        // Send position to Swift via polling mechanism
                        setTimeout(() => {
                            window.__pendingScrollPosition = elementTop;
                        }, 100);
                    }
                }

                if (document.readyState === 'loading') {
                    document.addEventListener('DOMContentLoaded', scrollToAnnotation);
                } else {
                    setTimeout(scrollToAnnotation, 300);
                }
        """
    }
}

// MARK: - Navigation Handling

/// Intercepts navigations in the native reader so that tapping a link opens the
/// browser instead of replacing the article inside the web view.
@available(iOS 26.0, *)
@MainActor
final class ReaderNavigationDecider: WebPage.NavigationDeciding {
    /// Base URL the article HTML is loaded with, used to recognise in-document anchors.
    private let documentURL: URL

    /// Set by the view, so the link opens the way the user configured it.
    var openExternally: (URL) -> Void = { _ in }

    init(documentURL: URL) {
        self.documentURL = documentURL
    }

    func decidePolicy(
        for action: WebPage.NavigationAction,
        preferences: inout WebPage.NavigationPreferences
    ) async -> WKNavigationActionPolicy {
        let decision = ReaderLinkPolicy.decide(
            for: action.request.url,
            navigationType: action.navigationType,
            documentURL: documentURL
        )

        switch decision {
        case .allowInPage:
            return .allow
        case .openExternally(let url):
            openExternally(url)
            return .cancel
        case .cancel:
            return .cancel
        }
    }
}

/// Keeps the `WebPage` and its navigation decider together, because the decider has
/// to be handed to `WebPage` at initialisation time.
@available(iOS 26.0, *)
@MainActor
final class ReaderWebPageHolder {
    static let baseURL = URL(string: "about:blank")!

    let decider: ReaderNavigationDecider
    let page: WebPage

    init() {
        let decider = ReaderNavigationDecider(documentURL: Self.baseURL)
        self.decider = decider
        self.page = WebPage(navigationDecider: decider)
    }
}

// MARK: - Hybrid WebView (Not Currently Used)
// This would be the implementation to use both native and legacy WebViews
// Currently commented out - the app uses only the crash-resistant WebView

/*
struct HybridWebView: View {
    let htmlContent: String
    let settings: Settings
    let onHeightChange: (CGFloat) -> Void
    var onScroll: ((Double) -> Void)? = nil
    
    var body: some View {
        if #available(iOS 26.0, *) {
            // Use new native SwiftUI WebView on iOS 26+
            NativeWebView(
                htmlContent: htmlContent,
                settings: settings,
                onHeightChange: onHeightChange,
                onScroll: onScroll
            )
        } else {
            // Fallback to crash-resistant WebView for older iOS
            WebView(
                htmlContent: htmlContent,
                settings: settings,
                onHeightChange: onHeightChange,
                onScroll: onScroll
            )
        }
    }
}
*/
