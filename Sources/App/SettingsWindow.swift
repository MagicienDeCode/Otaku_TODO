import AppKit
import UniformTypeIdentifiers

/// "Change Character…" window: pick a picture from the public folder or anywhere on disk,
/// preview exactly how the head will look, then apply it.
@MainActor
final class CharacterSettingsController: NSObject, NSWindowDelegate {
    let library: CharacterLibrary
    var onApply: ((CGImage?) -> Void)?

    private(set) var window: NSWindow?
    private let gridView = FlippedView()
    private let gridScroll = NSScrollView()
    private let folderLabel = NSTextField(labelWithString: "")
    private let chooseButton = NSButton(title: "Choose Image…", target: nil, action: nil)
    private let largePreview = CharacterPreviewView()
    private let actualPreview = CharacterPreviewView()
    private let statusLabel = NSTextField(wrappingLabelWithString: "")
    private let applyButton = NSButton(title: "Use This Character", target: nil, action: nil)
    private let resetButton = NSButton(title: "Reset to Default", target: nil, action: nil)
    private let spinner = NSProgressIndicator()

    private var thumbnails: [ThumbnailView] = []
    private var extraURLs: [URL] = []
    private var selectedURL: URL?
    private var prepared: PreparedCharacter?
    private var requestToken = 0

    private static let columns = 3
    private static let cell: CGFloat = 84
    private static let gap: CGFloat = 10

    init(library: CharacterLibrary) {
        self.library = library
        super.init()
    }

    func show() {
        load()
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    /// Builds the window if needed and refreshes it from disk, without showing it.
    func load() {
        if window == nil { buildWindow() }
        reloadThumbnails()   // the public folder is re-read every time the window opens
        showCurrent()
    }

    // MARK: Building

    private func buildWindow() {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 580, height: 430),
                         styleMask: [.titled, .closable], backing: .buffered, defer: false)
        w.title = "Change Character"
        w.isReleasedWhenClosed = false
        w.delegate = self
        let root = FlippedView(frame: NSRect(x: 0, y: 0, width: 580, height: 430))
        w.contentView = root

        let gridWidth = CGFloat(Self.columns) * Self.cell + CGFloat(Self.columns - 1) * Self.gap

        let picturesTitle = sectionTitle("Pictures")
        picturesTitle.frame = NSRect(x: 20, y: 18, width: gridWidth, height: 22)
        root.addSubview(picturesTitle)

        folderLabel.font = .systemFont(ofSize: 11)
        folderLabel.textColor = .secondaryLabelColor
        folderLabel.lineBreakMode = .byTruncatingMiddle
        folderLabel.frame = NSRect(x: 20, y: 40, width: gridWidth, height: 16)
        root.addSubview(folderLabel)

        gridScroll.frame = NSRect(x: 20, y: 64, width: gridWidth + 4, height: 290)
        gridScroll.hasVerticalScroller = true
        gridScroll.autohidesScrollers = true
        gridScroll.drawsBackground = false
        gridScroll.borderType = .noBorder
        gridScroll.documentView = gridView
        root.addSubview(gridScroll)

        chooseButton.bezelStyle = .rounded
        chooseButton.target = self
        chooseButton.action = #selector(chooseImage)
        chooseButton.frame = NSRect(x: 16, y: 370, width: 150, height: 32)
        root.addSubview(chooseButton)

        let rightX: CGFloat = 330
        let previewTitle = sectionTitle("Preview")
        previewTitle.frame = NSRect(x: rightX, y: 18, width: 230, height: 22)
        root.addSubview(previewTitle)

        largePreview.frame = NSRect(x: rightX, y: 48, width: 148, height: 148)
        root.addSubview(largePreview)

        actualPreview.frame = NSRect(x: rightX + 160, y: 48 + 148 - 74, width: 74, height: 74)
        root.addSubview(actualPreview)
        let actualLabel = NSTextField(labelWithString: "Actual size")
        actualLabel.font = .systemFont(ofSize: 11)
        actualLabel.textColor = .secondaryLabelColor
        actualLabel.frame = NSRect(x: rightX + 160, y: 48 + 148 - 74 - 18, width: 80, height: 16)
        root.addSubview(actualLabel)

        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        spinner.frame = NSRect(x: rightX + 66, y: 114, width: 16, height: 16)
        root.addSubview(spinner)

        statusLabel.font = .systemFont(ofSize: 12)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.frame = NSRect(x: rightX, y: 210, width: 230, height: 70)
        root.addSubview(statusLabel)

        applyButton.bezelStyle = .rounded
        applyButton.keyEquivalent = "\r"
        applyButton.target = self
        applyButton.action = #selector(applySelected)
        applyButton.frame = NSRect(x: rightX - 4, y: 330, width: 238, height: 32)
        root.addSubview(applyButton)

        resetButton.bezelStyle = .rounded
        resetButton.target = self
        resetButton.action = #selector(resetToDefault)
        resetButton.frame = NSRect(x: rightX - 4, y: 370, width: 238, height: 32)
        root.addSubview(resetButton)

        w.center()
        window = w
    }

    private func sectionTitle(_ s: String) -> NSTextField {
        let l = NSTextField(labelWithString: s)
        l.font = NSFont(name: "Baskerville-SemiBold", size: 17) ?? .boldSystemFont(ofSize: 15)
        return l
    }

    // MARK: Thumbnails

    private func reloadThumbnails() {
        folderLabel.stringValue = library.paths.publicDirectory.path
            .replacingOccurrences(of: FileManager.default.homeDirectoryForCurrentUser.path, with: "~")
        thumbnails.forEach { $0.removeFromSuperview() }
        thumbnails = []
        var urls = library.publicImageURLs()
        for extra in extraURLs where !urls.contains(extra) { urls.append(extra) }
        for (i, url) in urls.enumerated() {
            let t = ThumbnailView(url: url)
            let col = i % Self.columns, row = i / Self.columns
            t.frame = NSRect(x: CGFloat(col) * (Self.cell + Self.gap) + 2,
                             y: CGFloat(row) * (Self.cell + Self.gap) + 2,
                             width: Self.cell, height: Self.cell)
            t.onClick = { [weak self] url in self?.select(url) }
            gridView.addSubview(t)
            thumbnails.append(t)
        }
        let rows = (urls.count + Self.columns - 1) / Self.columns
        let height = max(gridScroll.frame.height, CGFloat(rows) * (Self.cell + Self.gap) + 4)
        gridView.frame = NSRect(x: 0, y: 0, width: gridScroll.frame.width - 4, height: height)
        if urls.isEmpty {
            statusLabel.stringValue = "No pictures found in the public folder. Use Choose Image… to pick one."
        }
        updateMarks()
    }

    private func updateMarks() {
        let currentPath = library.currentSourcePath ?? library.defaultSourceURL?.path
        for t in thumbnails {
            t.isSelected = t.url == selectedURL
            t.isCurrent = t.url.path == currentPath
        }
    }

    // MARK: Selection and preview

    private func showCurrent() {
        prepared = nil
        selectedURL = library.currentSourcePath.map { URL(fileURLWithPath: $0) } ?? library.defaultSourceURL
        let image = library.currentImage()
        largePreview.image = image
        actualPreview.image = image
        applyButton.isEnabled = false
        resetButton.isEnabled = !library.isUsingDefault
        statusLabel.stringValue = library.isUsingDefault
            ? "Showing the default character."
            : "Showing your current character."
        updateMarks()
    }

    private func select(_ url: URL) {
        selectedURL = url
        updateMarks()
        requestToken += 1
        let token = requestToken
        prepared = nil
        applyButton.isEnabled = false
        spinner.startAnimation(nil)
        statusLabel.stringValue = "Shaping \(url.lastPathComponent)…"
        let options = library.options
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try CharacterLibrary.prepare(from: url, options: options) }
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self.finishPreparing(result, url: url, token: token) }
            }
        }
    }

    private func finishPreparing(_ result: Result<PreparedCharacter, Error>, url: URL, token: Int) {
        guard token == requestToken else { return }
        spinner.stopAnimation(nil)
        switch result {
        case .success(let character):
            prepared = character
            largePreview.image = character.image
            actualPreview.image = character.image
            applyButton.isEnabled = true
            statusLabel.stringValue = "\(url.lastPathComponent) — background removed and fitted to the head. "
                + "Click Use This Character to apply."
        case .failure(let error):
            prepared = nil
            applyButton.isEnabled = false
            let message = (error as? CharacterShaperError)?.description ?? error.localizedDescription
            statusLabel.stringValue = "\(url.lastPathComponent): \(message)"
        }
    }

    // MARK: Actions

    @objc private func chooseImage() {
        guard let window else { return }
        let panel = NSOpenPanel()
        panel.title = "Choose a Character Image"
        panel.prompt = "Choose"
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.png, .jpeg, .heic, .tiff, .gif, .webP]
        panel.directoryURL = library.paths.publicDirectory
        panel.beginSheetModal(for: window) { [weak self] response in
            MainActor.assumeIsolated {
                guard let self, response == .OK, let url = panel.url else { return }
                if !self.library.publicImageURLs().contains(url) && !self.extraURLs.contains(url) {
                    self.extraURLs.append(url)
                }
                self.reloadThumbnails()
                self.select(url)
            }
        }
    }

    @objc private func applySelected() {
        guard let prepared else { return }
        do {
            try library.apply(prepared)
            onApply?(prepared.image)
            self.prepared = nil
            applyButton.isEnabled = false
            resetButton.isEnabled = true
            statusLabel.stringValue = "Character updated."
            updateMarks()
        } catch {
            statusLabel.stringValue = "Couldn't save the character: \(error.localizedDescription)"
        }
    }

    @objc private func resetToDefault() {
        library.resetToDefault()
        onApply?(library.currentImage())
        showCurrent()
        statusLabel.stringValue = "Back to the default character."
    }

    func windowWillClose(_ notification: Notification) {
        requestToken += 1
        spinner.stopAnimation(nil)
    }
}

/// A head-sized preview on the card colour.
final class CharacterPreviewView: NSView {
    var image: CGImage? { didSet { needsDisplay = true } }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 10, yRadius: 10)
        NSColor.windowBackgroundColor.setFill()
        path.fill()
        NSColor.separatorColor.setStroke()
        path.stroke()
        guard let image, let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: bounds)
    }
}

/// A clickable thumbnail of a source picture.
final class ThumbnailView: NSView {
    let url: URL
    var onClick: ((URL) -> Void)?
    var isSelected = false { didSet { needsDisplay = true } }
    var isCurrent = false { didSet { needsDisplay = true } }
    private let image: NSImage?

    init(url: URL) {
        self.url = url
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        if size <= CharacterShaper.maxInputBytes, let data = try? Data(contentsOf: url),
           let cg = try? CharacterShaper.decode(data, maxPixelSize: 200) {
            image = cg.nsImage
        } else {
            image = nil
        }
        super.init(frame: .zero)
        toolTip = url.lastPathComponent
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(url.lastPathComponent)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func draw(_ dirtyRect: NSRect) {
        let box = NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 2), xRadius: 8, yRadius: 8)
        NSColor.controlBackgroundColor.setFill()
        box.fill()
        if let image {
            let inset = bounds.insetBy(dx: 9, dy: 9)
            let scale = min(inset.width / image.size.width, inset.height / image.size.height)
            let size = NSSize(width: image.size.width * scale, height: image.size.height * scale)
            let rect = NSRect(x: inset.midX - size.width / 2, y: inset.midY - size.height / 2,
                              width: size.width, height: size.height)
            image.draw(in: rect)
        } else {
            let s = NSAttributedString(string: "?", attributes: [.font: NSFont.systemFont(ofSize: 24),
                                                                 .foregroundColor: NSColor.tertiaryLabelColor])
            s.draw(at: NSPoint(x: bounds.midX - s.size().width / 2, y: bounds.midY - s.size().height / 2))
        }
        if isSelected {
            NSColor.controlAccentColor.setStroke()
            box.lineWidth = 3
        } else {
            NSColor.separatorColor.setStroke()
            box.lineWidth = 1
        }
        box.stroke()
        if isCurrent {
            let dot = NSRect(x: bounds.maxX - 20, y: bounds.minY + 7, width: 13, height: 13)
            NSColor.controlAccentColor.setFill()
            NSBezierPath(ovalIn: dot).fill()
            let check = NSBezierPath()
            check.move(to: NSPoint(x: dot.minX + 3.2, y: dot.midY))
            check.line(to: NSPoint(x: dot.minX + 5.6, y: dot.minY + 3.5))
            check.line(to: NSPoint(x: dot.maxX - 3, y: dot.maxY - 3.5))
            check.lineWidth = 1.5
            NSColor.white.setStroke()
            check.stroke()
        }
    }

    override func mouseUp(with event: NSEvent) {
        if bounds.contains(convert(event.locationInWindow, from: nil)) { onClick?(url) }
    }

    override func accessibilityPerformPress() -> Bool {
        onClick?(url)
        return true
    }
}
