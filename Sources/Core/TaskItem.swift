import Foundation

/// A user-editable category (Work, PR and Alert by default). Shown in array order.
struct TaskCategory: Codable, Equatable, Identifiable {
    var id: UUID
    var name: String

    init(id: UUID = UUID(), name: String) {
        self.id = id
        self.name = name
    }

    static let defaultNames = ["Work", "PR", "Alert"]
}

struct TaskItem: Codable, Equatable, Identifiable {
    var id: UUID
    var categoryID: UUID
    var text: String
    var done: Bool
    var createdAt: Date
    var completedAt: Date?

    init(id: UUID = UUID(),
         categoryID: UUID,
         text: String,
         done: Bool = false,
         createdAt: Date,
         completedAt: Date? = nil) {
        self.id = id
        self.categoryID = categoryID
        self.text = text
        self.done = done
        self.createdAt = createdAt
        self.completedAt = completedAt
    }
}
