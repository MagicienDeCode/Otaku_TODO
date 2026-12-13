import Foundation

/// Settings read from `conf.yaml`.
///
/// Supports the simple YAML subset OTAKU needs: one `key: value` per line, `#` comments,
/// optional single or double quotes. Nested maps and lists are rejected with a clear message.
///
/// ```yaml
/// data_dir: data       # relative paths are relative to the folder holding conf.yaml
/// public_dir: public
/// ```
struct AppConfig: Equatable {
    static let fileName = "conf.yaml"
    static let knownKeys: Set<String> = ["data_dir", "public_dir"]

    var dataDir: String?
    var publicDir: String?
    /// Non-fatal notes, e.g. unknown keys.
    var warnings: [String] = []

    struct ParseError: Error, Equatable, CustomStringConvertible {
        let line: Int
        let message: String
        var description: String { "line \(line): \(message)" }
    }

    static func parse(_ text: String) throws -> AppConfig {
        var config = AppConfig()
        var seen = Set<String>()
        for (index, rawLine) in text.components(separatedBy: .newlines).enumerated() {
            let lineNumber = index + 1
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") || trimmed == "---" { continue }
            if rawLine.first == " " || rawLine.first == "\t" {
                throw ParseError(line: lineNumber, message: "indented lines aren't supported; use `key: value` at the start of the line")
            }
            if trimmed.hasPrefix("- ") || trimmed == "-" {
                throw ParseError(line: lineNumber, message: "lists aren't supported; use `key: value`")
            }
            guard let colon = trimmed.firstIndex(of: ":") else {
                throw ParseError(line: lineNumber, message: "expected `key: value`")
            }
            let key = String(trimmed[..<colon]).trimmingCharacters(in: .whitespaces)
            guard !key.isEmpty, key.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" }) else {
                throw ParseError(line: lineNumber, message: "invalid key `\(key)`")
            }
            let value = try parseValue(String(trimmed[trimmed.index(after: colon)...]), line: lineNumber)
            if seen.contains(key) {
                throw ParseError(line: lineNumber, message: "`\(key)` is set more than once")
            }
            seen.insert(key)
            switch key {
            case "data_dir": config.dataDir = value
            case "public_dir": config.publicDir = value
            default: config.warnings.append("line \(lineNumber): unknown setting `\(key)` was ignored")
            }
        }
        return config
    }

    private static func parseValue(_ raw: String, line: Int) throws -> String? {
        let s = raw.trimmingCharacters(in: .whitespaces)
        if s.isEmpty || s.hasPrefix("#") {
            // `key:` with nothing after it would start a nested map in YAML.
            throw ParseError(line: line, message: "missing value (nested settings aren't supported)")
        }
        if let quote = s.first, quote == "\"" || quote == "'" {
            var result = ""
            var escaped = false
            var closed: String.Index?
            var i = s.index(after: s.startIndex)
            while i < s.endIndex {
                let c = s[i]
                if quote == "\"" && escaped {
                    switch c {
                    case "n": result.append("\n")
                    case "t": result.append("\t")
                    default: result.append(c)
                    }
                    escaped = false
                } else if quote == "\"" && c == "\\" {
                    escaped = true
                } else if c == quote {
                    // In single quotes, '' is an escaped quote.
                    let next = s.index(after: i)
                    if quote == "'", next < s.endIndex, s[next] == "'" {
                        result.append("'")
                        i = s.index(after: next)
                        continue
                    }
                    closed = i
                    break
                } else {
                    result.append(c)
                }
                i = s.index(after: i)
            }
            guard let end = closed else { throw ParseError(line: line, message: "unterminated quote") }
            let rest = s[s.index(after: end)...].trimmingCharacters(in: .whitespaces)
            guard rest.isEmpty || rest.hasPrefix("#") else {
                throw ParseError(line: line, message: "unexpected text after the closing quote")
            }
            return result
        }
        // Plain value: a ` #` starts a comment.
        var value = s
        if let range = value.range(of: " #") ?? value.range(of: "\t#") {
            value = String(value[..<range.lowerBound])
        }
        value = value.trimmingCharacters(in: .whitespaces)
        if value == "~" || value == "null" { return nil }
        if value.hasPrefix("{") || value.hasPrefix("[") || value.hasPrefix("|") || value.hasPrefix(">") {
            throw ParseError(line: line, message: "only plain text values are supported")
        }
        return value
    }

    /// Turns a configured path into a URL: expands `~`, `$HOME` and `${HOME}`;
    /// relative paths are relative to `base` (the folder holding conf.yaml).
    static func resolvePath(_ value: String, relativeTo base: URL, home: URL) -> URL {
        var path = value
        if path == "~" {
            path = home.path
        } else if path.hasPrefix("~/") {
            path = home.path + path.dropFirst(1)
        }
        path = path.replacingOccurrences(of: "${HOME}", with: home.path)
            .replacingOccurrences(of: "$HOME", with: home.path)
        let url = path.hasPrefix("/")
            ? URL(fileURLWithPath: path, isDirectory: true)
            : base.appendingPathComponent(path, isDirectory: true)
        return url.standardizedFileURL
    }
}
