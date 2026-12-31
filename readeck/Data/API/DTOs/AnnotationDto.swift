import Foundation

struct AnnotationDto: Codable {
    let id: String
    let text: String
    let created: String
    let startOffset: Int
    let endOffset: Int
    let startSelector: String
    let endSelector: String
    var color: String?
    /// Missing on servers before 0.22.
    var note: String?

    enum CodingKeys: String, CodingKey {
        case id
        case text
        case created
        case startOffset = "start_offset"
        case endOffset = "end_offset"
        case startSelector = "start_selector"
        case endSelector = "end_selector"
        case color
        case note
    }
}

struct UpdateAnnotationRequestDto: Codable {
    let color: String
    /// Left out of the request when nil, which keeps the note on the server.
    let note: String?
}

/// The server answers an update with all highlights of the bookmark.
struct UpdateAnnotationResponseDto: Codable {
    let annotations: [AnnotationDto]
}
