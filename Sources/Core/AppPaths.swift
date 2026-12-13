import Foundation

/// Where OTAKU keeps its files. Nothing is hard-coded to a particular folder:
///
/// 1. The config file is `$OTAKU_CONFIG` if set; otherwise the first `conf.yaml` found in the
///    app's folder or up to three folders above it (so `<project>/build/OTAKU.app` finds
///    `<project>/conf.yaml`).
/// 2. `data_dir` and `public_dir` come from that file. Relative paths are relative to the
///    file's folder, so the project folder can be moved or copied anywhere.
/// 3. Without a config file, the project folder is the first folder above the app that has a
///    `public` folder, with the defaults `data` and `public`; failing that,
///    `~/Library/Application Support/OTAKU`.
/// 4. `OTAKU_DATA_DIR` and `OTAKU_PUBLIC_DIR` override the result (used by tests).
struct AppPaths {
    var root: URL
    var dataDirectory: URL
    var publicDirectory: URL
    /// The config file that was used, if any.
    var configFile: URL?
    /// Problems worth showing the user (config errors, unknown keys).
    var problems: [String] = []

    var tasksFile: URL { dataDirectory.appendingPathComponent("tasks.json") }
    var charactersDirectory: URL { dataDirectory.appendingPathComponent("characters", isDirectory: true) }

    init(root: URL, dataDirectory: URL, publicDirectory: URL, configFile: URL? = nil, problems: [String] = []) {
        self.root = root
        self.dataDirectory = dataDirectory
        self.publicDirectory = publicDirectory
        self.configFile = configFile
        self.problems = problems
    }

    static let defaultDataDir = "data"
    static let defaultPublicDir = "public"
    static let searchLevels = 3

    /// Paths for the running app.
    static func standard(environment: [String: String] = ProcessInfo.processInfo.environment) -> AppPaths {
        resolve(appLocation: Bundle.main.bundleURL, environment: environment)
    }

    /// - Parameter appLocation: the app bundle (or executable) the search starts from.
    static func resolve(appLocation: URL,
                        environment: [String: String],
                        home: URL = FileManager.default.homeDirectoryForCurrentUser,
                        fileManager fm: FileManager = .default) -> AppPaths {
        var problems: [String] = []
        var configFile: URL?

        if let explicit = environment["OTAKU_CONFIG"], !explicit.isEmpty {
            let url = AppConfig.resolvePath(explicit, relativeTo: URL(fileURLWithPath: fm.currentDirectoryPath), home: home)
            let fileURL = URL(fileURLWithPath: url.path)
            if fm.fileExists(atPath: fileURL.path) {
                configFile = fileURL
            } else {
                problems.append("OTAKU_CONFIG points to \(fileURL.path), which doesn't exist.")
            }
        } else {
            configFile = findUpward(from: appLocation.deletingLastPathComponent(), fileManager: fm) { dir in
                let candidate = dir.appendingPathComponent(AppConfig.fileName)
                return fm.fileExists(atPath: candidate.path) ? candidate : nil
            }
        }

        var root: URL
        var config = AppConfig()
        if let configFile {
            root = configFile.deletingLastPathComponent().standardizedFileURL
            do {
                let text = try String(contentsOf: configFile, encoding: .utf8)
                config = try AppConfig.parse(text)
                problems.append(contentsOf: config.warnings.map { "\(configFile.lastPathComponent) \($0)" })
            } catch {
                problems.append("\(configFile.path) \(error). Using the default folders next to it.")
            }
        } else {
            root = findUpward(from: appLocation.deletingLastPathComponent(), fileManager: fm) { dir in
                var isDir: ObjCBool = false
                let pub = dir.appendingPathComponent(defaultPublicDir)
                return fm.fileExists(atPath: pub.path, isDirectory: &isDir) && isDir.boolValue ? dir : nil
            }?.standardizedFileURL
                ?? home.appendingPathComponent("Library/Application Support/OTAKU", isDirectory: true)
        }

        var data = AppConfig.resolvePath(config.dataDir ?? defaultDataDir, relativeTo: root, home: home)
        var pub = AppConfig.resolvePath(config.publicDir ?? defaultPublicDir, relativeTo: root, home: home)
        if let d = environment["OTAKU_DATA_DIR"], !d.isEmpty { data = URL(fileURLWithPath: d, isDirectory: true) }
        if let p = environment["OTAKU_PUBLIC_DIR"], !p.isEmpty { pub = URL(fileURLWithPath: p, isDirectory: true) }

        return AppPaths(root: root, dataDirectory: data, publicDirectory: pub,
                        configFile: configFile, problems: problems)
    }

    private static func findUpward<T>(from start: URL, fileManager: FileManager, _ match: (URL) -> T?) -> T? {
        var dir = start.standardizedFileURL
        for _ in 0...searchLevels {
            if let found = match(dir) { return found }
            let parent = dir.deletingLastPathComponent()
            if parent.path == dir.path { break }
            dir = parent
        }
        return nil
    }
}
