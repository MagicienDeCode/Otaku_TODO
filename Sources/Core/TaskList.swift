import Foundation

/// Pure task model: holds the categories and tasks and applies the ordering and editing rules.
///
/// Ordering inside a category:
/// - open tasks first, in the order they were created;
/// - completed tasks at the bottom, in the order they were completed.
/// Restoring a task clears its completion, so it moves back among the open tasks.
struct TaskList: Equatable {
    private(set) var categories: [TaskCategory]
    private(set) var items: [TaskItem]
    var now: () -> Date = Date.init

    /// A new list starts with the default categories (Work, PR, Alert).
    init(items: [TaskItem] = [], categories: [TaskCategory]? = nil) {
        self.categories = categories ?? TaskCategory.defaultNames.map { TaskCategory(name: $0) }
        self.items = items
    }

    static func == (lhs: TaskList, rhs: TaskList) -> Bool {
        lhs.items == rhs.items && lhs.categories == rhs.categories
    }

    // MARK: Queries

    func tasks(in categoryID: UUID) -> [TaskItem] {
        let indexed = items.enumerated().filter { $0.element.categoryID == categoryID }
        let open = indexed
            .filter { !$0.element.done }
            .sorted { ($0.element.createdAt, $0.offset) < ($1.element.createdAt, $1.offset) }
        let done = indexed
            .filter { $0.element.done }
            .sorted {
                ($0.element.completedAt ?? .distantPast, $0.offset)
                    < ($1.element.completedAt ?? .distantPast, $1.offset)
            }
        return (open + done).map(\.element)
    }

    func task(_ id: UUID) -> TaskItem? {
        items.first { $0.id == id }
    }

    func category(_ id: UUID) -> TaskCategory? {
        categories.first { $0.id == id }
    }

    /// First category with this name (case-insensitive).
    func category(named name: String) -> TaskCategory? {
        categories.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }
    }

    var openCount: Int { items.filter { !$0.done }.count }
    var doneCount: Int { items.filter { $0.done }.count }

    // MARK: Task changes

    /// Saves a draft. Returns nil (and saves nothing) when the trimmed text is empty
    /// or the category no longer exists.
    @discardableResult
    mutating func add(_ text: String, to categoryID: UUID) -> TaskItem? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, category(categoryID) != nil else { return nil }
        let item = TaskItem(categoryID: categoryID, text: trimmed, createdAt: now())
        items.append(item)
        return item
    }

    /// Live edit while typing. Empty text is allowed here so a row never vanishes mid-edit.
    @discardableResult
    mutating func updateText(_ id: UUID, to text: String) -> Bool {
        guard let index = index(of: id), items[index].text != text else { return false }
        items[index].text = text
        return true
    }

    enum FinishResult: Equatable {
        case kept
        case deleted
        case missing
    }

    /// Called when editing ends (Return, Escape or leaving the field).
    /// Trims the text; a task whose text is now empty is deleted.
    @discardableResult
    mutating func finishEditing(_ id: UUID) -> FinishResult {
        guard let index = index(of: id) else { return .missing }
        let trimmed = items[index].text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            items.remove(at: index)
            return .deleted
        }
        items[index].text = trimmed
        return .kept
    }

    /// Completes an open task or restores a completed one.
    @discardableResult
    mutating func toggle(_ id: UUID) -> Bool {
        guard let index = index(of: id) else { return false }
        if items[index].done {
            items[index].done = false
            items[index].completedAt = nil
        } else {
            items[index].done = true
            items[index].completedAt = now()
        }
        return true
    }

    @discardableResult
    mutating func delete(_ id: UUID) -> Bool {
        guard let index = index(of: id) else { return false }
        items.remove(at: index)
        return true
    }

    // MARK: Category changes

    /// Adds a category at the end. Returns nil when the trimmed name is empty.
    @discardableResult
    mutating func addCategory(_ name: String) -> TaskCategory? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let category = TaskCategory(name: trimmed)
        categories.append(category)
        return category
    }

    /// Live rename while typing (empty allowed until editing ends).
    @discardableResult
    mutating func renameCategory(_ id: UUID, to name: String) -> Bool {
        guard let index = categoryIndex(of: id), categories[index].name != name else { return false }
        categories[index].name = name
        return true
    }

    /// Called when renaming ends: trims the name, and puts back `fallback` if it is empty,
    /// so a category is never removed by clearing its name.
    mutating func finishRenaming(_ id: UUID, fallback: String) {
        guard let index = categoryIndex(of: id) else { return }
        let trimmed = categories[index].name.trimmingCharacters(in: .whitespacesAndNewlines)
        categories[index].name = trimmed.isEmpty ? fallback : trimmed
    }

    /// Removes a category and all of its tasks. Returns how many tasks were removed,
    /// or nil if the category doesn't exist.
    @discardableResult
    mutating func deleteCategory(_ id: UUID) -> Int? {
        guard let index = categoryIndex(of: id) else { return nil }
        categories.remove(at: index)
        let before = items.count
        items.removeAll { $0.categoryID == id }
        return before - items.count
    }

    private func index(of id: UUID) -> Int? {
        items.firstIndex { $0.id == id }
    }

    private func categoryIndex(of id: UUID) -> Int? {
        categories.firstIndex { $0.id == id }
    }
}
