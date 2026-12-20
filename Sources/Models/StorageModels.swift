import Foundation
import SwiftData

/// A note the user dictated. Nestor's own copy is the source of truth; Apple Notes gets a copy.
@Model
final class Note {
    @Attribute(.unique) var id: UUID
    var title: String
    var text: String
    /// Title the copy in Apple Notes has (it cannot be renamed there without a rewrite).
    var appleTitle: String?
    var createdAt: Date
    var updatedAt: Date

    init(title: String, text: String) {
        self.id = UUID()
        self.title = title
        self.text = text
        self.createdAt = .now
        self.updatedAt = .now
    }
}
