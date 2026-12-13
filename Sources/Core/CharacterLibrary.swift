import Foundation
import CoreGraphics
import ImageIO

/// A character that has been shaped and is ready to preview or apply.
struct PreparedCharacter {
    let id: String
    let sourceURL: URL
    let image: CGImage
    let png: Data
}

/// Lists available pictures, shapes them, and remembers which character the head shows.
///
/// The chosen character is stored as a shaped PNG in `data/characters/<content-hash>.png`,
/// so the head keeps working even if the original file is moved or deleted.
/// If that file goes missing, the head falls back to `public/hachiware.png`, then to the
/// copy bundled inside the app.
final class CharacterLibrary {
    static let defaultFileName = "hachiware.png"
    static let supportedExtensions: Set<String> = ["png", "jpg", "jpeg", "heic", "heif", "tif", "tiff", "gif", "webp"]

    private static let fileKey = "character.file"
    private static let sourceKey = "character.source"

    let paths: AppPaths
    let defaults: UserDefaults
    let bundledDefaultURL: URL?
    var options = CharacterShaper.Options()

    private var cachedDefault: CGImage?

    init(paths: AppPaths, defaults: UserDefaults = .standard, bundledDefaultURL: URL?) {
        self.paths = paths
        self.defaults = defaults
        self.bundledDefaultURL = bundledDefaultURL
    }

    // MARK: Listing

    /// Every supported picture in the public folder, sorted by name. Read fresh each call.
    func publicImageURLs() -> [URL] {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(at: paths.publicDirectory,
                                                      includingPropertiesForKeys: [.isRegularFileKey],
                                                      options: [.skipsHiddenFiles]) else { return [] }
        return names
            .filter { Self.supportedExtensions.contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    /// `public/hachiware.png` if present, otherwise the bundled copy.
    var defaultSourceURL: URL? {
        let pub = paths.publicDirectory.appendingPathComponent(Self.defaultFileName)
        if FileManager.default.fileExists(atPath: pub.path) { return pub }
        return bundledDefaultURL
    }

    // MARK: Current character

    var isUsingDefault: Bool { defaults.string(forKey: Self.fileKey) == nil }

    /// Path of the original picture the current character was made from (nil for the default).
    var currentSourcePath: String? { isUsingDefault ? nil : defaults.string(forKey: Self.sourceKey) }

    var currentShapedFileURL: URL? {
        defaults.string(forKey: Self.fileKey).map { paths.charactersDirectory.appendingPathComponent($0) }
    }

    /// The image the head should show, with fallbacks. Nil only if every source is unusable.
    func currentImage() -> CGImage? {
        if let url = currentShapedFileURL, let image = Self.loadImage(url) {
            return image
        }
        return defaultImage()
    }

    func defaultImage() -> CGImage? {
        if let cachedDefault { return cachedDefault }
        let candidates = [paths.publicDirectory.appendingPathComponent(Self.defaultFileName), bundledDefaultURL]
        for case let url? in candidates {
            if let image = try? CharacterShaper.shape(fileURL: url, options: options) {
                cachedDefault = image
                return image
            }
        }
        return nil
    }

    // MARK: Changing

    /// Shapes a picture without changing anything. Safe to call off the main thread.
    func prepare(from url: URL) throws -> PreparedCharacter {
        try Self.prepare(from: url, options: options)
    }

    /// State-free version of `prepare(from:)`, for background queues.
    static func prepare(from url: URL, options: CharacterShaper.Options) throws -> PreparedCharacter {
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        if size > options.maxInputBytes { throw CharacterShaperError.tooLarge }
        guard let data = try? Data(contentsOf: url) else { throw CharacterShaperError.unreadable }
        let image = try CharacterShaper.shape(data: data, options: options)
        guard let png = CharacterShaper.pngData(image) else { throw CharacterShaperError.unreadable }
        let id = ContentHash.hex(data, salt: "shaper-v\(CharacterShaper.version)-\(options.outputPixelSize)")
        return PreparedCharacter(id: id, sourceURL: url, image: image, png: png)
    }

    /// Stores the shaped PNG and makes it the current character.
    @discardableResult
    func apply(_ character: PreparedCharacter) throws -> URL {
        try FileManager.default.createDirectory(at: paths.charactersDirectory, withIntermediateDirectories: true)
        let name = "\(character.id).png"
        let url = paths.charactersDirectory.appendingPathComponent(name)
        try character.png.write(to: url, options: [.atomic])
        defaults.set(name, forKey: Self.fileKey)
        defaults.set(character.sourceURL.path, forKey: Self.sourceKey)
        return url
    }

    func resetToDefault() {
        defaults.removeObject(forKey: Self.fileKey)
        defaults.removeObject(forKey: Self.sourceKey)
    }

    static func loadImage(_ url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        return image
    }
}
