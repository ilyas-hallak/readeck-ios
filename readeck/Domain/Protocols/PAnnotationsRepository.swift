protocol PAnnotationsRepository: Sendable {
    func fetchAnnotations(bookmarkId: String) async throws -> [Annotation]
    /// Without `note` the server keeps the one it has, an empty one deletes it.
    func updateAnnotation(bookmarkId: String, annotationId: String, color: String, note: String?) async throws -> Annotation
    func deleteAnnotation(bookmarkId: String, annotationId: String) async throws
    func createAnnotation(bookmarkId: String, color: String, startOffset: Int, endOffset: Int, startSelector: String, endSelector: String) async throws -> Annotation
}
