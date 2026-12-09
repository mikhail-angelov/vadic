import Foundation

struct AnnotationDraft {
    private let url: URL
    private(set) var fragments: [String]

    var text: String { fragments.joined(separator: "\n\n") }

    init(url: URL) throws {
        self.url = url
        do {
            fragments = try JSONDecoder().decode([String].self, from: Data(contentsOf: url))
        } catch CocoaError.fileReadNoSuchFile {
            fragments = []
        }
    }

    mutating func append(_ text: String) throws {
        try save(fragments + [text])
    }

    mutating func clear() throws {
        try save([])
    }

    private mutating func save(_ fragments: [String]) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(fragments).write(to: url, options: .atomic)
        self.fragments = fragments
    }
}
