import Foundation

struct Annotation: Identifiable, Hashable {
    let id: String
    let text: String
    let created: String
    let startOffset: Int
    let endOffset: Int
    let startSelector: String
    let endSelector: String
    /// The server takes any text here, see `AnnotationColor` for the ones the app offers.
    var color = ""
    var note = ""
}
