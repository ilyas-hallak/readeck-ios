/// How far the height a web view reports for an article can be trusted.
enum ContentHeightState {
    /// Guessed from the length of the text, the page itself could not be measured.
    case estimated
    /// Measured, but images can still make the article taller.
    case loading
    /// Measured with everything in place.
    case settled

    /// JavaScript expression, true once nothing can change the height any more. Lazy images
    /// don't hold back the load event, those with a known size already take up their space.
    static let isSettledScript = """
    (document.readyState === 'complete' && Array.from(document.images).every(img => \
    img.complete || (img.hasAttribute('width') && img.hasAttribute('height'))))
    """
}
