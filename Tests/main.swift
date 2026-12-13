import Foundation
import CoreGraphics

// Minimal test runner (no XCTest needed with Command Line Tools).

var failures = 0
var passed = 0
var currentTest = ""

func check(_ condition: @autoclosure () -> Bool, _ message: String, file: String = #fileID, line: Int = #line) {
    if !condition() {
        failures += 1
        print("  ✗ [\(currentTest)] \(message) (\(file):\(line))")
    }
}

func test(_ name: String, _ body: () throws -> Void) {
    currentTest = name
    let before = failures
    do { try body() } catch {
        failures += 1
        print("  ✗ [\(name)] threw \(error)")
    }
    if failures == before { passed += 1; print("  ✓ \(name)") }
}

let env = ProcessInfo.processInfo.environment
let scratch = URL(fileURLWithPath: env["OTAKU_TEST_DIR"] ?? NSTemporaryDirectory())
    .appendingPathComponent("otaku-tests-\(UUID().uuidString)", isDirectory: true)
try! FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
let publicDir = URL(fileURLWithPath: env["OTAKU_PUBLIC_DIR"] ?? "public", isDirectory: true)

func freshDir(_ name: String) -> URL {
    let d = scratch.appendingPathComponent(name, isDirectory: true)
    try? FileManager.default.removeItem(at: d)
    try! FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
    return d
}

/// A clock that advances one second per call, so ordering never depends on timing.
func steppingClock() -> () -> Date {
    var t = Date(timeIntervalSince1970: 1_800_000_000)
    return { t = t.addingTimeInterval(1); return t }
}

/// Test shorthand for the default categories (looked up by name).
enum Cat: String { case work = "Work", pr = "PR", alert = "Alert" }

extension TaskList {
    func id(_ c: Cat) -> UUID { category(named: c.rawValue)!.id }
    @discardableResult
    mutating func add(_ text: String, to c: Cat) -> TaskItem? { add(text, to: id(c)) }
    func tasks(in c: Cat) -> [TaskItem] { tasks(in: id(c)) }
}

func texts(_ list: TaskList, _ c: Cat) -> [String] { list.tasks(in: c).map(\.text) }
func texts(_ list: TaskList, _ id: UUID) -> [String] { list.tasks(in: id).map(\.text) }

print("Task operations")

test("empty drafts are not saved") {
    var l = TaskList(); l.now = steppingClock()
    check(l.add("", to: .work) == nil, "empty text saved")
    check(l.add("   \n\t ", to: .work) == nil, "whitespace saved")
    check(l.items.isEmpty, "list not empty")
    let item = l.add("  Review PR  ", to: .pr)
    check(item?.text == "Review PR", "text not trimmed: \(String(describing: item?.text))")
}

test("categories are independent and open tasks keep creation order") {
    var l = TaskList(); l.now = steppingClock()
    l.add("w1", to: .work); l.add("p1", to: .pr); l.add("w2", to: .work); l.add("a1", to: .alert); l.add("w3", to: .work)
    check(texts(l, .work) == ["w1", "w2", "w3"], "work order \(texts(l, .work))")
    check(texts(l, .pr) == ["p1"], "pr \(texts(l, .pr))")
    check(texts(l, .alert) == ["a1"], "alert \(texts(l, .alert))")
    check(l.categories.map(\.name) == ["Work", "PR", "Alert"], "default categories \(l.categories.map(\.name))")
}

test("completed tasks go to the bottom in completion order; restore moves back up") {
    var l = TaskList(); l.now = steppingClock()
    let a = l.add("a", to: .work)!, b = l.add("b", to: .work)!, c = l.add("c", to: .work)!
    l.add("d", to: .work)
    l.toggle(c.id); l.toggle(a.id)
    check(texts(l, .work) == ["b", "d", "c", "a"], "after complete \(texts(l, .work))")
    check(l.task(c.id)?.done == true && l.task(c.id)?.completedAt != nil, "c not completed")
    l.toggle(a.id)
    check(texts(l, .work) == ["a", "b", "d", "c"], "after restore \(texts(l, .work))")
    check(l.task(a.id)?.completedAt == nil, "restore keeps completedAt")
    l.toggle(b.id)
    check(texts(l, .work) == ["a", "d", "c", "b"], "second completion \(texts(l, .work))")
    check(l.openCount == 2 && l.doneCount == 2, "counts")
}

test("editing updates live; delete removes permanently") {
    var l = TaskList(); l.now = steppingClock()
    let a = l.add("draft", to: .alert)!
    check(l.updateText(a.id, to: "draft v2"), "update returned false")
    check(l.task(a.id)?.text == "draft v2", "text not updated")
    check(l.updateText(a.id, to: "draft v2") == false, "unchanged update reported change")
    check(l.delete(a.id), "delete returned false")
    check(l.task(a.id) == nil && l.items.isEmpty, "task still present")
    check(l.delete(a.id) == false, "double delete")
    check(l.toggle(UUID()) == false, "toggle unknown id")
}

test("clearing a task's text deletes it when editing ends, not while typing") {
    var l = TaskList(); l.now = steppingClock()
    let a = l.add("keep", to: .work)!, b = l.add("gone", to: .work)!
    l.updateText(b.id, to: "")
    check(l.task(b.id) != nil, "row vanished mid-edit")
    check(l.finishEditing(b.id) == .deleted, "empty task kept")
    check(l.task(b.id) == nil, "empty task still present")
    l.updateText(a.id, to: "  keep me  ")
    check(l.finishEditing(a.id) == .kept, "kept")
    check(l.task(a.id)?.text == "keep me", "not trimmed on finish")
    check(l.finishEditing(UUID()) == .missing, "missing")
}

print("Categories")

test("add, rename and delete categories") {
    var l = TaskList(); l.now = steppingClock()
    check(l.addCategory("   ") == nil, "empty category added")
    let home = l.addCategory("  Home  ")!
    check(home.name == "Home" && l.categories.map(\.name) == ["Work", "PR", "Alert", "Home"], "added at the end")
    l.add("Water plants", to: home.id)
    l.add("Fix leak", to: home.id)
    l.add("w1", to: .work)

    check(l.renameCategory(home.id, to: ""), "live rename to empty")
    check(l.category(home.id)?.name == "", "empty name kept while typing")
    l.finishRenaming(home.id, fallback: "Home")
    check(l.category(home.id)?.name == "Home", "empty rename not reverted")
    l.renameCategory(home.id, to: "  House ")
    l.finishRenaming(home.id, fallback: "Home")
    check(l.category(home.id)?.name == "House", "rename not trimmed: \(String(describing: l.category(home.id)?.name))")

    check(l.deleteCategory(home.id) == 2, "delete should report 2 removed tasks")
    check(l.category(home.id) == nil && l.items.count == 1, "category or its tasks left behind")
    check(l.add("orphan", to: home.id) == nil, "task added to a deleted category")
    check(l.deleteCategory(home.id) == nil, "double delete")
    check(texts(l, .work) == ["w1"], "other categories touched")
}

test("all categories can be removed") {
    var l = TaskList()
    for c in l.categories { l.deleteCategory(c.id) }
    check(l.categories.isEmpty, "categories left")
}

print("Persistence")

test("save and reload round trip") {
    let dir = freshDir("roundtrip")
    let url = dir.appendingPathComponent("tasks.json")
    let store = TaskStore(fileURL: url, debounceInterval: 0.05, now: steppingClock())
    let a = store.mutate { $0.add("Ship release", to: .work) }!
    store.mutate { $0.add("Look at PR 12", to: .pr) }
    store.mutate { $0.add("Disk full", to: .alert) }
    store.mutate { $0.toggle(a.id) }
    store.flush()
    let reloaded = TaskStore(fileURL: url)
    check(reloaded.list.items == store.list.items, "items differ after reload")
    check(reloaded.list.task(a.id)?.done == true, "done flag lost")
    let json = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
    check(json?["version"] as? Int == 2, "version missing")
}

test("rapid changes are combined into one write") {
    let dir = freshDir("debounce")
    let url = dir.appendingPathComponent("tasks.json")
    let store = TaskStore(fileURL: url, debounceInterval: 0.2, now: steppingClock())
    let t = store.mutate { $0.add("typing", to: .work) }!
    for i in 0..<25 { store.mutate { $0.updateText(t.id, to: "typing \(i)") } }
    check(store.hasPendingChanges, "no pending change")
    check(!FileManager.default.fileExists(atPath: url.path), "wrote before the delay")
    Thread.sleep(forTimeInterval: 0.6)
    store.waitForBackgroundWrites()
    check(store.writeCount == 1, "expected 1 write, got \(store.writeCount)")
    check(!store.hasPendingChanges, "still pending")
    check(TaskStore(fileURL: url).list.task(t.id)?.text == "typing 24", "last edit not saved")
}

test("flush on quit writes pending changes immediately") {
    let dir = freshDir("flush")
    let url = dir.appendingPathComponent("tasks.json")
    let store = TaskStore(fileURL: url, debounceInterval: 30, now: steppingClock())
    store.mutate { $0.add("before quit", to: .alert) }
    store.flush()
    check(store.writeCount == 1, "flush did not write")
    check(TaskStore(fileURL: url).list.items.map(\.text) == ["before quit"], "flushed content wrong")
    store.flush()
    check(store.writeCount == 1, "second flush wrote again with nothing pending")
}

test("unchanged mutations do not schedule writes") {
    let dir = freshDir("noop")
    let url = dir.appendingPathComponent("tasks.json")
    let store = TaskStore(fileURL: url, debounceInterval: 0.05)
    var changes = 0
    store.onChange = { changes += 1 }
    store.mutate { $0.add("   ", to: .work) }
    store.mutate { $0.toggle(UUID()) }
    Thread.sleep(forTimeInterval: 0.2)
    store.waitForBackgroundWrites()
    check(changes == 0 && store.writeCount == 0, "no-op mutation caused a change/write")
}

test("writes are atomic: valid JSON and no leftover temp files") {
    let dir = freshDir("atomic")
    let url = dir.appendingPathComponent("tasks.json")
    let store = TaskStore(fileURL: url, debounceInterval: 0.01, now: steppingClock())
    for i in 0..<20 {
        store.mutate { $0.add("task \(i)", to: .work) }
        if i % 5 == 0 { store.flush() }
        Thread.sleep(forTimeInterval: 0.005)
    }
    store.flush()
    let files = try FileManager.default.contentsOfDirectory(atPath: dir.path)
    check(files == ["tasks.json"], "unexpected files \(files)")
    let file = try TaskStore.decoder.decode(TaskFile.self, from: Data(contentsOf: url))
    check(file.tasks.count == 20, "expected 20 tasks, got \(file.tasks.count)")
}

test("corrupt file is backed up and the app starts empty") {
    let dir = freshDir("corrupt")
    let url = dir.appendingPathComponent("tasks.json")
    try Data("{ not json".utf8).write(to: url)
    let store = TaskStore(fileURL: url)
    check(store.list.items.isEmpty, "not empty")
    check(store.corruptBackupURL != nil, "no backup")
    let names = try FileManager.default.contentsOfDirectory(atPath: dir.path)
    check(names.contains { $0.hasPrefix("tasks.corrupt-") && $0.hasSuffix(".json") }, "backup missing: \(names)")
    check(!names.contains("tasks.json"), "corrupt file left in place")
    if let backup = store.corruptBackupURL {
        let saved = try Data(contentsOf: backup)
        check(saved == Data("{ not json".utf8), "backup content changed")
    }
}

test("missing file starts empty without a backup") {
    let dir = freshDir("missing")
    let store = TaskStore(fileURL: dir.appendingPathComponent("tasks.json"))
    check(store.list.items.isEmpty && store.corruptBackupURL == nil, "unexpected state")
}

test("custom and empty category lists survive a reload") {
    let dir = freshDir("categories")
    let url = dir.appendingPathComponent("tasks.json")
    let store = TaskStore(fileURL: url, debounceInterval: 0.05, now: steppingClock())
    let pr = store.list.id(.pr)
    let home = store.mutate { $0.addCategory("Home") }!
    store.mutate { $0.add("Water plants", to: home.id) }
    store.mutate { $0.renameCategory(pr, to: "Reviews") }
    store.mutate { $0.deleteCategory($0.id(.alert)) }
    store.flush()
    let reloaded = TaskStore(fileURL: url)
    check(reloaded.list.categories.map(\.name) == ["Work", "Reviews", "Home"], "\(reloaded.list.categories.map(\.name))")
    check(texts(reloaded.list, home.id) == ["Water plants"], "task lost")
    let json = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
    check(json?["version"] as? Int == 2, "not saved as version 2")

    // Deleting every category must not bring the defaults back on the next launch.
    for c in reloaded.list.categories { reloaded.mutate { $0.deleteCategory(c.id) } }
    reloaded.flush()
    check(TaskStore(fileURL: url).list.categories.isEmpty, "defaults came back")
}

test("version 1 files are upgraded, with a copy of the old file kept") {
    let dir = freshDir("migrate")
    let url = dir.appendingPathComponent("tasks.json")
    let v1 = """
    {"version": 1, "tasks": [
      {"id": "11111111-1111-1111-1111-111111111111", "category": "work", "text": "Ship it", "done": false,
       "createdAt": "2026-12-01T10:00:00.000Z"},
      {"id": "22222222-2222-2222-2222-222222222222", "category": "pr", "text": "Review", "done": true,
       "createdAt": "2026-12-01T10:01:00Z", "completedAt": "2026-12-02T09:00:00.500Z"},
      {"id": "33333333-3333-3333-3333-333333333333", "category": "alert", "text": "Disk", "done": false,
       "createdAt": "2026-12-01T10:02:00.000Z"},
      {"id": "44444444-4444-4444-4444-444444444444", "category": "someday", "text": "Learn piano", "done": false,
       "createdAt": "2026-12-01T10:03:00.000Z"}
    ]}
    """
    try Data(v1.utf8).write(to: url)
    let store = TaskStore(fileURL: url, debounceInterval: 0.05)
    let l = store.list
    check(store.corruptBackupURL == nil, "v1 treated as corrupt")
    check(l.categories.map(\.name) == ["Work", "PR", "Alert", "Someday"], "categories \(l.categories.map(\.name))")
    check(texts(l, .work) == ["Ship it"] && texts(l, .pr) == ["Review"] && texts(l, .alert) == ["Disk"], "tasks mapped")
    check(l.task(UUID(uuidString: "22222222-2222-2222-2222-222222222222")!)?.done == true, "done flag lost")
    check(texts(l, l.category(named: "Someday")!.id) == ["Learn piano"], "unknown category lost")
    let backup = dir.appendingPathComponent("tasks.v1-backup.json")
    check(store.migrationBackupURL == backup, "no migration backup")
    let saved = try Data(contentsOf: backup)
    check(saved == Data(v1.utf8), "backup differs from the original")
    check(store.hasPendingChanges, "upgrade not scheduled for saving")
    store.flush()
    let json = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
    check(json?["version"] as? Int == 2, "file not rewritten as version 2")
    let again = TaskStore(fileURL: url)
    check(again.list == store.list, "reload after upgrade differs")
    check(again.migrationBackupURL == nil, "v2 file migrated again")
}

test("an empty version 1 file upgrades to the default categories") {
    let dir = freshDir("migrate-empty")
    let url = dir.appendingPathComponent("tasks.json")
    try Data("{\n  \"tasks\" : [\n\n  ],\n  \"version\" : 1\n}".utf8).write(to: url)
    let store = TaskStore(fileURL: url)
    check(store.list.categories.map(\.name) == ["Work", "PR", "Alert"] && store.list.items.isEmpty, "unexpected")
    check(store.corruptBackupURL == nil, "treated as corrupt")
}

test("data folder honours OTAKU_DATA_DIR / OTAKU_PUBLIC_DIR") {
    let app = scratch.appendingPathComponent("nowhere/build/OTAKU.app")
    let paths = AppPaths.resolve(appLocation: app,
                                 environment: ["OTAKU_DATA_DIR": "/tmp/x-data", "OTAKU_PUBLIC_DIR": "/tmp/x-pub"])
    check(paths.tasksFile.path == "/tmp/x-data/tasks.json", paths.tasksFile.path)
    check(paths.charactersDirectory.path == "/tmp/x-data/characters", paths.charactersDirectory.path)
    check(paths.publicDirectory.path == "/tmp/x-pub", paths.publicDirectory.path)
}

print("Configuration (conf.yaml)")

test("parses key: value lines, comments, quotes and nulls") {
    let c = try AppConfig.parse("""
    # comment
    ---
    data_dir: my data   # trailing comment
    public_dir: "pics/#1 \\"best\\""
    """)
    check(c.dataDir == "my data", "data_dir \(String(describing: c.dataDir))")
    check(c.publicDir == "pics/#1 \"best\"", "public_dir \(String(describing: c.publicDir))")
    check(c.warnings.isEmpty, "warnings \(c.warnings)")
    let single = try AppConfig.parse("data_dir: 'it''s here' # c\npublic_dir: ~\nextra: 1\n")
    check(single.dataDir == "it's here", "single quotes \(String(describing: single.dataDir))")
    check(single.publicDir == nil, "~ should mean unset")
    check(single.warnings.count == 1 && single.warnings[0].contains("extra"), "unknown key warning \(single.warnings)")
    let empty = try AppConfig.parse("")
    check(empty == AppConfig(), "empty file")
}

test("rejects YAML it doesn't support, with the line number") {
    let cases: [(String, Int)] = [
        ("data_dir:\n  nested: x", 1),
        ("public_dir: public\n- item", 2),
        ("data_dir: a\ndata_dir: b", 2),
        ("data_dir: \"unterminated", 1),
        ("just text", 1),
        ("data_dir: [a, b]", 1),
        ("data_dir: \"a\" b", 1),
    ]
    for (text, line) in cases {
        do {
            _ = try AppConfig.parse(text)
            check(false, "accepted: \(text)")
        } catch let e as AppConfig.ParseError {
            check(e.line == line, "\(text.debugDescription): line \(e.line), expected \(line)")
        }
    }
}

test("paths: relative to conf.yaml, ~ and $HOME expanded, absolute kept") {
    let base = URL(fileURLWithPath: "/proj", isDirectory: true)
    let home = URL(fileURLWithPath: "/Users/me", isDirectory: true)
    check(AppConfig.resolvePath("data", relativeTo: base, home: home).path == "/proj/data", "relative")
    check(AppConfig.resolvePath("../shared/data", relativeTo: base, home: home).path == "/shared/data", "parent")
    check(AppConfig.resolvePath("~/notes", relativeTo: base, home: home).path == "/Users/me/notes", "tilde")
    check(AppConfig.resolvePath("$HOME/a", relativeTo: base, home: home).path == "/Users/me/a", "$HOME")
    check(AppConfig.resolvePath("${HOME}/b", relativeTo: base, home: home).path == "/Users/me/b", "${HOME}")
    check(AppConfig.resolvePath("/abs/x", relativeTo: base, home: home).path == "/abs/x", "absolute")
}

/// Makes <dir>/build/OTAKU.app (empty) and optional files; returns the app URL.
func makeProject(_ name: String, conf: String?, publicDir: Bool = true) -> (root: URL, app: URL) {
    let root = freshDir(name)
    let app = root.appendingPathComponent("build/OTAKU.app", isDirectory: true)
    try! FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
    if publicDir {
        try! FileManager.default.createDirectory(at: root.appendingPathComponent("public"), withIntermediateDirectories: true)
    }
    if let conf { try! Data(conf.utf8).write(to: root.appendingPathComponent("conf.yaml")) }
    return (root.standardizedFileURL, app)
}

test("finds conf.yaml above build/OTAKU.app and works after the folder moves") {
    let (root, app) = makeProject("cfg-find", conf: "data_dir: stuff/data\npublic_dir: art\n")
    let p = AppPaths.resolve(appLocation: app, environment: [:])
    check(p.configFile?.standardizedFileURL.path == root.appendingPathComponent("conf.yaml").path,
          "config \(String(describing: p.configFile))")
    check(p.dataDirectory.path == root.appendingPathComponent("stuff/data").path, p.dataDirectory.path)
    check(p.publicDirectory.path == root.appendingPathComponent("art").path, p.publicDirectory.path)
    check(p.problems.isEmpty, "problems \(p.problems)")

    let moved = scratch.appendingPathComponent("cfg-moved-\(UUID().uuidString)")
    try FileManager.default.moveItem(at: root, to: moved)
    let q = AppPaths.resolve(appLocation: moved.appendingPathComponent("build/OTAKU.app"), environment: [:])
    check(q.dataDirectory.path == moved.standardizedFileURL.appendingPathComponent("stuff/data").path,
          "after move \(q.dataDirectory.path)")
}

test("conf.yaml next to the app wins over one further up") {
    let (root, app) = makeProject("cfg-near", conf: "data_dir: far\n")
    try Data("data_dir: near\n".utf8).write(to: root.appendingPathComponent("build/conf.yaml"))
    let p = AppPaths.resolve(appLocation: app, environment: [:])
    check(p.dataDirectory.path == root.appendingPathComponent("build/near").path, p.dataDirectory.path)
}

test("without conf.yaml: project folder with public/, else Application Support") {
    let (root, app) = makeProject("cfg-none", conf: nil)
    let p = AppPaths.resolve(appLocation: app, environment: [:])
    check(p.configFile == nil && p.problems.isEmpty, "unexpected config/problems")
    check(p.dataDirectory.path == root.appendingPathComponent("data").path, p.dataDirectory.path)
    check(p.publicDirectory.path == root.appendingPathComponent("public").path, p.publicDirectory.path)

    let (_, bare) = makeProject("cfg-bare", conf: nil, publicDir: false)
    let home = URL(fileURLWithPath: "/Users/someone", isDirectory: true)
    let q = AppPaths.resolve(appLocation: bare, environment: [:], home: home)
    check(q.dataDirectory.path == "/Users/someone/Library/Application Support/OTAKU/data", q.dataDirectory.path)
}

test("OTAKU_CONFIG, missing files and bad config are reported") {
    let (root, app) = makeProject("cfg-env", conf: "data_dir: ignored\n")
    let other = root.appendingPathComponent("other.yaml")
    try Data("data_dir: /tmp/otaku-explicit\n".utf8).write(to: other)
    let p = AppPaths.resolve(appLocation: app, environment: ["OTAKU_CONFIG": other.path])
    check(p.dataDirectory.path == "/tmp/otaku-explicit", "explicit config \(p.dataDirectory.path)")

    let missing = AppPaths.resolve(appLocation: app, environment: ["OTAKU_CONFIG": "/nope/conf.yaml"])
    check(missing.problems.contains { $0.contains("doesn't exist") }, "missing not reported \(missing.problems)")

    let (badRoot, badApp) = makeProject("cfg-bad", conf: "data_dir:\n  oops: 1\n")
    let bad = AppPaths.resolve(appLocation: badApp, environment: [:])
    check(bad.problems.count == 1 && bad.problems[0].contains("line 1"), "bad config \(bad.problems)")
    check(bad.dataDirectory.path == badRoot.appendingPathComponent("data").path, "bad config fallback \(bad.dataDirectory.path)")

    let (_, warnApp) = makeProject("cfg-warn", conf: "data_dir: data\ncolour: blue\n")
    let warn = AppPaths.resolve(appLocation: warnApp, environment: [:])
    check(warn.problems.count == 1 && warn.problems[0].contains("colour"), "unknown key \(warn.problems)")
}

test("the project's own conf.yaml is valid and points inside the project") {
    guard let path = env["OTAKU_PROJECT_CONF"] else { print("    (skipped: OTAKU_PROJECT_CONF not set)"); return }
    let url = URL(fileURLWithPath: path)
    let config = try AppConfig.parse(String(contentsOf: url, encoding: .utf8))
    check(config.warnings.isEmpty, "warnings \(config.warnings)")
    let app = url.deletingLastPathComponent().appendingPathComponent("build/OTAKU.app")
    let p = AppPaths.resolve(appLocation: app, environment: [:])
    let root = url.deletingLastPathComponent().standardizedFileURL
    check(p.problems.isEmpty, "problems \(p.problems)")
    check(p.dataDirectory.path == root.appendingPathComponent("data").path, p.dataDirectory.path)
    check(p.publicDirectory.path == root.appendingPathComponent("public").path, p.publicDirectory.path)
}

print("Character shaping")

func bitmap(_ image: CGImage) -> RGBABitmap { RGBABitmap(image: image)! }

/// Fraction of output pixels that are opaque and near-white.
func opaqueWhiteFraction(_ b: RGBABitmap) -> Double {
    var n = 0
    for y in 0..<b.height { for x in 0..<b.width {
        let p = b.rgba(x, y)
        if p.a > 240 && p.r > 230 && p.g > 230 && p.b > 230 { n += 1 }
    } }
    return Double(n) / Double(b.width * b.height)
}

func borderIsClear(_ b: RGBABitmap) -> Bool {
    for x in 0..<b.width where b.alpha(x, 0) > 8 || b.alpha(x, b.height - 1) > 8 { return false }
    for y in 0..<b.height where b.alpha(0, y) > 8 || b.alpha(b.width - 1, y) > 8 { return false }
    return true
}

let hachiware = publicDir.appendingPathComponent("hachiware.png")
let jpeg = publicDir.appendingPathComponent("images.jpeg")

test("hachiware.png: transparent padding is trimmed") {
    let source = try CharacterShaper.decode(Data(contentsOf: hachiware), maxPixelSize: 1024)
    let sb = bitmap(source)
    check(CharacterShaper.hasTransparency(sb), "transparency not detected")
    let vb = CharacterShaper.visibleBounds(sb)!
    let srcW = vb.maxX - vb.minX + 1, srcH = vb.maxY - vb.minY + 1
    check(srcW < sb.width * 9 / 10, "source has no padding to trim (\(srcW))")
    let out = try CharacterShaper.shape(fileURL: hachiware)
    check(out.width == 222 && out.height == 222, "size \(out.width)×\(out.height)")
    let ob = bitmap(out)
    let b = CharacterShaper.visibleBounds(ob)!
    let w = b.maxX - b.minX + 1, h = b.maxY - b.minY + 1
    check(w >= 205, "head does not fill the width after trimming (\(w) px)")
    let srcAspect = Double(srcW) / Double(srcH), outAspect = Double(w) / Double(h)
    check(abs(srcAspect - outAspect) < 0.03, "aspect changed \(srcAspect) → \(outAspect)")
    check(borderIsClear(ob), "edge not clear")
    check(opaqueWhiteFraction(ob) > 0.25, "white face lost")
}

test("images.jpeg: background and frame removed, white body kept") {
    let source = try CharacterShaper.decode(Data(contentsOf: jpeg), maxPixelSize: 1024)
    check(!CharacterShaper.hasTransparency(bitmap(source)), "JPEG reported as transparent")
    let out = try CharacterShaper.shape(fileURL: jpeg)
    check(out.width == 222 && out.height == 222, "size \(out.width)×\(out.height)")
    let ob = bitmap(out)
    check(borderIsClear(ob), "background or frame left at the edges")
    for (x, y) in [(0, 0), (221, 0), (0, 221), (221, 221), (2, 111), (219, 111)] {
        check(ob.alpha(x, y) == 0, "pixel (\(x),\(y)) not transparent")
    }
    let white = opaqueWhiteFraction(ob)
    check(white > 0.15, "white body was removed (opaque white \(Int(white * 100))%)")
    var clear = 0
    for i in stride(from: 3, to: ob.data.count, by: 4) where ob.data[i] == 0 { clear += 1 }
    check(Double(clear) / Double(222 * 222) > 0.10, "too little background removed")
}

/// A synthetic image: transparent background with an opaque w×h rectangle.
func syntheticPNG(width: Int, height: Int, rect: CGRect, opaqueBackground: CGColor? = nil) -> Data {
    let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                        space: RGBABitmap.colorSpace, bitmapInfo: RGBABitmap.bitmapInfo)!
    if let bg = opaqueBackground { ctx.setFillColor(bg); ctx.fill(CGRect(x: 0, y: 0, width: width, height: height)) }
    ctx.setFillColor(CGColor(red: 0.9, green: 0.2, blue: 0.2, alpha: 1))
    ctx.fill(rect)
    return CharacterShaper.pngData(ctx.makeImage()!)!
}

test("output is always 222×222 and never stretched") {
    for (w, h, r) in [(800, 200, CGRect(x: 100, y: 50, width: 600, height: 100)),
                      (120, 600, CGRect(x: 30, y: 60, width: 40, height: 400)),
                      (3000, 2000, CGRect(x: 500, y: 500, width: 1000, height: 1000))] {
        let out = try CharacterShaper.shape(data: syntheticPNG(width: w, height: h, rect: r))
        check(out.width == 222 && out.height == 222, "size \(out.width)×\(out.height)")
        let b = CharacterShaper.visibleBounds(bitmap(out), threshold: 128)!
        let aspect = Double(b.maxX - b.minX + 1) / Double(b.maxY - b.minY + 1)
        let expected = Double(r.width) / Double(r.height)
        check(abs(aspect - expected) / expected < 0.06, "stretched: \(aspect) vs \(expected) for \(w)×\(h)")
        let cx = Double(b.minX + b.maxX) / 2, cy = Double(b.minY + b.maxY) / 2
        check(abs(cx - 110.5) < 2 && abs(cy - 110.5) < 2, "not centred (\(cx),\(cy))")
    }
}

test("opaque solid-background picture gets its background removed") {
    let data = syntheticPNG(width: 300, height: 300, rect: CGRect(x: 100, y: 120, width: 100, height: 60),
                            opaqueBackground: CGColor(red: 0.2, green: 0.6, blue: 0.3, alpha: 1))
    let out = try CharacterShaper.shape(data: data)
    let b = CharacterShaper.visibleBounds(bitmap(out), threshold: 128)!
    let aspect = Double(b.maxX - b.minX + 1) / Double(b.maxY - b.minY + 1)
    check(abs(aspect - 100.0 / 60.0) < 0.1, "green background not removed (aspect \(aspect))")
}

test("non-image and oversized files are rejected") {
    let dir = freshDir("reject")
    let txt = dir.appendingPathComponent("notes.png")
    try Data("definitely not an image".utf8).write(to: txt)
    do { _ = try CharacterShaper.shape(fileURL: txt); check(false, "text accepted") }
    catch let e as CharacterShaperError { check(e == .unreadable, "wrong error \(e)") }
    do { _ = try CharacterShaper.shape(data: Data()); check(false, "empty accepted") }
    catch let e as CharacterShaperError { check(e == .unreadable, "wrong error \(e)") }
    var small = CharacterShaper.Options(); small.maxInputBytes = 1000
    do { _ = try CharacterShaper.shape(fileURL: hachiware, options: small); check(false, "oversized accepted") }
    catch let e as CharacterShaperError { check(e == .tooLarge, "wrong error \(e)") }
    check(CharacterShaper.maxInputBytes == 30 * 1024 * 1024, "limit is not 30 MB")
    let blank = syntheticPNG(width: 50, height: 50, rect: .zero)
    do { _ = try CharacterShaper.shape(data: blank); check(false, "blank accepted") }
    catch let e as CharacterShaperError { check(e == .noVisibleContent, "wrong error \(e)") }
}

print("Character library")

test("lists public images, applies, remembers and falls back") {
    let data = freshDir("library")
    let suite = "otaku-tests-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let paths = AppPaths(root: scratch, dataDirectory: data, publicDirectory: publicDir)
    let lib = CharacterLibrary(paths: paths, defaults: defaults, bundledDefaultURL: hachiware)
    let names = lib.publicImageURLs().map(\.lastPathComponent)
    check(names.contains("hachiware.png") && names.contains("images.jpeg"), "listing \(names)")
    check(lib.isUsingDefault, "not default initially")
    check(lib.currentImage()?.width == 222, "default image missing")

    let prepared = try lib.prepare(from: jpeg)
    check(prepared.image.width == 222, "prepared size")
    let again = try lib.prepare(from: jpeg)
    check(again.id == prepared.id, "content hash not stable")
    let stored = try lib.apply(prepared)
    check(stored.path.hasPrefix(paths.charactersDirectory.path) && stored.lastPathComponent == "\(prepared.id).png",
          "stored at \(stored.path)")
    check(!lib.isUsingDefault && lib.currentSourcePath == jpeg.path, "current not remembered")

    // A second library instance (fresh launch) sees the same choice.
    let lib2 = CharacterLibrary(paths: paths, defaults: defaults, bundledDefaultURL: hachiware)
    check(lib2.currentShapedFileURL == stored, "choice not persisted")
    let current = bitmap(lib2.currentImage()!)
    check(abs(opaqueWhiteFraction(current) - opaqueWhiteFraction(bitmap(prepared.image))) < 0.01, "wrong image loaded")

    // Shaped file goes missing → falls back to the default character.
    try FileManager.default.removeItem(at: stored)
    let fallback = lib2.currentImage()
    check(fallback != nil, "no fallback")
    let defaultWhite = opaqueWhiteFraction(bitmap(lib2.defaultImage()!))
    check(abs(opaqueWhiteFraction(bitmap(fallback!)) - defaultWhite) < 0.001, "fallback isn't the default")

    // Public folder missing hachiware → bundled copy.
    let emptyPublic = freshDir("empty-public")
    let lib3 = CharacterLibrary(paths: AppPaths(root: scratch, dataDirectory: data, publicDirectory: emptyPublic),
                                defaults: defaults, bundledDefaultURL: hachiware)
    check(lib3.publicImageURLs().isEmpty, "empty folder listed files")
    check(lib3.defaultSourceURL == hachiware && lib3.defaultImage() != nil, "bundled fallback failed")

    lib.resetToDefault()
    check(lib.isUsingDefault && lib.currentSourcePath == nil, "reset failed")
}

try? FileManager.default.removeItem(at: scratch)
print("")
if failures > 0 {
    print("FAILED: \(failures) check(s) failed, \(passed) test(s) passed")
    exit(1)
}
print("All \(passed) tests passed")
