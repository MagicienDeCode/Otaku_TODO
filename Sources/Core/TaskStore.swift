import Foundation

/// On-disk format of `tasks.json` (version 2: categories are data).
struct TaskFile: Codable {
    static let currentVersion = 2
    var version: Int
    var categories: [TaskCategory]
    var tasks: [TaskItem]

    init(version: Int = TaskFile.currentVersion, categories: [TaskCategory], tasks: [TaskItem]) {
        self.version = version
        self.categories = categories
        self.tasks = tasks
    }

    init(_ list: TaskList) {
        self.init(categories: list.categories, tasks: list.items)
    }
}

/// Version 1 format: fixed categories stored as "work" / "pr" / "alert".
struct LegacyTaskFileV1: Codable {
    struct Item: Codable {
        var id: UUID
        var category: String
        var text: String
        var done: Bool
        var createdAt: Date
        var completedAt: Date?
    }
    var version: Int
    var tasks: [Item]

    /// Work, PR and Alert become ordinary categories; any other value gets its own category.
    func migrated() -> (categories: [TaskCategory], tasks: [TaskItem]) {
        var categories = TaskCategory.defaultNames.map { TaskCategory(name: $0) }
        var byKey: [String: UUID] = [:]
        for c in categories { byKey[c.name.lowercased()] = c.id }
        var tasks: [TaskItem] = []
        for item in self.tasks {
            let key = item.category.lowercased()
            let categoryID: UUID
            if let id = byKey[key] {
                categoryID = id
            } else {
                let c = TaskCategory(name: item.category.isEmpty ? "Other" : item.category.capitalized)
                categories.append(c)
                byKey[key] = c.id
                categoryID = c.id
            }
            tasks.append(TaskItem(id: item.id, categoryID: categoryID, text: item.text, done: item.done,
                                  createdAt: item.createdAt, completedAt: item.completedAt))
        }
        return (categories, tasks)
    }
}

private struct VersionHeader: Codable { var version: Int }

/// Owns the task list and persists it.
///
/// - Every change restarts a short timer; when it fires, one atomic write runs on a
///   background queue, so rapid changes are combined into a single write.
/// - `flush()` writes pending changes synchronously (used when quitting).
/// - A file that cannot be decoded is moved aside as `tasks.corrupt-<timestamp>.json`
///   and the app starts empty.
///
/// All mutations happen on the caller's thread (the main thread in the app).
final class TaskStore {
    let fileURL: URL
    let debounceInterval: TimeInterval
    private(set) var list: TaskList
    /// Set when loading found a corrupt file; holds the backup location.
    private(set) var corruptBackupURL: URL?
    /// Set when an older file format was upgraded; holds the copy of the old file.
    private(set) var migrationBackupURL: URL?

    /// Called after every change, on the thread that made it.
    var onChange: (() -> Void)?

    private let ioQueue = DispatchQueue(label: "otaku.taskstore.io", qos: .utility)
    private var pending: DispatchWorkItem?
    private var generation = 0
    private var writtenGeneration = 0   // guarded by ioQueue
    private var writes = 0               // guarded by ioQueue

    init(fileURL: URL, debounceInterval: TimeInterval = 0.4, now: @escaping () -> Date = Date.init) {
        self.fileURL = fileURL
        self.debounceInterval = debounceInterval
        self.list = TaskList()
        self.list.now = now
        load()
    }

    // MARK: Changes

    /// Applies a change and schedules a save if anything changed.
    @discardableResult
    func mutate<T>(_ body: (inout TaskList) -> T) -> T {
        let before = list
        let result = body(&list)
        if list != before {
            scheduleSave()
            onChange?()
        }
        return result
    }

    /// True while a change has not reached the disk yet.
    var hasPendingChanges: Bool {
        let gen = generation
        return ioQueue.sync { writtenGeneration < gen }
    }

    /// Number of completed disk writes (for tests).
    var writeCount: Int { ioQueue.sync { writes } }

    /// Blocks until queued background work has finished (for tests).
    func waitForBackgroundWrites() { ioQueue.sync {} }

    /// Writes any pending change now, synchronously.
    func flush() {
        pending?.cancel()
        pending = nil
        guard generation > 0 else { return }
        let snapshot = TaskFile(list)
        let gen = generation
        ioQueue.sync { self.write(snapshot, generation: gen) }
    }

    // MARK: Loading

    private func load() {
        let fm = FileManager.default
        guard fm.fileExists(atPath: fileURL.path) else { return }
        do {
            let data = try Data(contentsOf: fileURL)
            let version = try Self.decoder.decode(VersionHeader.self, from: data).version
            var loaded: TaskList
            if version <= 1 {
                let legacy = try Self.decoder.decode(LegacyTaskFileV1.self, from: data).migrated()
                loaded = TaskList(items: legacy.tasks, categories: legacy.categories)
                keepCopyOfOldFormat(data, version: version)
            } else {
                let file = try Self.decoder.decode(TaskFile.self, from: data)
                loaded = TaskList(items: file.tasks, categories: file.categories)
            }
            loaded.now = list.now
            list = loaded
            if version < TaskFile.currentVersion { scheduleSave() }   // rewrite in the new format
        } catch {
            backUpCorruptFile()
        }
    }

    /// Before upgrading, keep the old file as `tasks.v<N>-backup.json` (never overwritten).
    private func keepCopyOfOldFormat(_ data: Data, version: Int) {
        let backup = fileURL.deletingLastPathComponent().appendingPathComponent("tasks.v\(version)-backup.json")
        if FileManager.default.fileExists(atPath: backup.path) {
            migrationBackupURL = backup
            return
        }
        do {
            try data.write(to: backup, options: [.atomic])
            migrationBackupURL = backup
        } catch {
            NSLog("OTAKU: could not keep a copy of the old task file: \(error)")
        }
    }

    private func backUpCorruptFile() {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let stamp = formatter.string(from: Date())
        let dir = fileURL.deletingLastPathComponent()
        var backup = dir.appendingPathComponent("tasks.corrupt-\(stamp).json")
        var n = 1
        while FileManager.default.fileExists(atPath: backup.path) {
            n += 1
            backup = dir.appendingPathComponent("tasks.corrupt-\(stamp)-\(n).json")
        }
        do {
            try FileManager.default.moveItem(at: fileURL, to: backup)
            corruptBackupURL = backup
        } catch {
            NSLog("OTAKU: could not back up corrupt task file: \(error)")
        }
    }

    // MARK: Saving

    private func scheduleSave() {
        pending?.cancel()
        generation += 1
        let gen = generation
        let snapshot = TaskFile(list)
        let work = DispatchWorkItem { [weak self] in
            self?.write(snapshot, generation: gen)
        }
        pending = work
        ioQueue.asyncAfter(deadline: .now() + debounceInterval, execute: work)
    }

    /// Runs on `ioQueue`. Never lets an older snapshot overwrite a newer one.
    private func write(_ file: TaskFile, generation gen: Int) {
        guard gen > writtenGeneration else { return }
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            let data = try Self.encoder.encode(file)
            try data.write(to: fileURL, options: [.atomic])
            writtenGeneration = gen
            writes += 1
        } catch {
            NSLog("OTAKU: could not save tasks: \(error)")
        }
    }

    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601WithFractions
        return e
    }()

    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601Flexible
        return d
    }()
}

// ISO-8601 with fractional seconds keeps ordering exact for tasks made in the same second.
private let fractionalFormatter: ISO8601DateFormatter = {
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return f
}()

private let plainFormatter: ISO8601DateFormatter = {
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime]
    return f
}()

extension JSONEncoder.DateEncodingStrategy {
    static var iso8601WithFractions: JSONEncoder.DateEncodingStrategy {
        .custom { date, encoder in
            var c = encoder.singleValueContainer()
            try c.encode(fractionalFormatter.string(from: date))
        }
    }
}

extension JSONDecoder.DateDecodingStrategy {
    static var iso8601Flexible: JSONDecoder.DateDecodingStrategy {
        .custom { decoder in
            let c = try decoder.singleValueContainer()
            let s = try c.decode(String.self)
            if let d = fractionalFormatter.date(from: s) ?? plainFormatter.date(from: s) { return d }
            throw DecodingError.dataCorruptedError(in: c, debugDescription: "Invalid date: \(s)")
        }
    }
}
