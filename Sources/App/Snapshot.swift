import AppKit

/// Renders the widget offscreen with sample tasks so the layout can be checked without
/// touching real data: `OTAKU --snapshot <dir>` writes collapsed/expanded PNGs (light and dark).
/// Uses a temporary data folder and a throwaway defaults domain.
@MainActor
enum Snapshot {
    static func run(outputDirectory out: URL) -> Int32 {
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: out, withIntermediateDirectories: true)
            let temp = fm.temporaryDirectory.appendingPathComponent("otaku-snapshot-\(UUID().uuidString)")
            defer { try? fm.removeItem(at: temp) }
            let paths = AppPaths.standard()
            let suite = "otaku-snapshot-\(UUID().uuidString)"
            let defaults = UserDefaults(suiteName: suite)!
            defer { defaults.removePersistentDomain(forName: suite) }

            let store = TaskStore(fileURL: temp.appendingPathComponent("tasks.json"), debounceInterval: 60)
            store.mutate { list in
                let work = list.category(named: "Work")!.id
                let pr = list.category(named: "PR")!.id
                let alert = list.category(named: "Alert")!.id
                list.add("Write the Q3 planning doc", to: work)
                list.add("Reply to design feedback on the onboarding flow and update the spec with the final copy", to: work)
                if let done = list.add("Book team lunch", to: work) { list.toggle(done.id) }
                list.add("Review #482 retry logic", to: pr)
                if let done = list.add("Merge #477", to: pr) { list.toggle(done.id) }
                list.add("Disk usage over 85% on build host", to: alert)
            }

            let library = CharacterLibrary(paths: paths, defaults: defaults,
                                           bundledDefaultURL: Bundle.main.url(forResource: "hachiware", withExtension: "png"))
            let widget = WidgetController(store: store, defaults: defaults)
            widget.setCharacter(library.currentImage())

            for appearance in [NSAppearance.Name.aqua, .darkAqua] {
                let suffix = appearance == .aqua ? "light" : "dark"
                widget.panel.appearance = NSAppearance(named: appearance)
                widget.collapse()
                try render(widget.contentForSnapshot, to: out.appendingPathComponent("collapsed-\(suffix).png"))
                widget.expand()
                try render(widget.contentForSnapshot, to: out.appendingPathComponent("expanded-\(suffix).png"))
            }
            // Hover states: × next to a heading, + on the hidden add-category row.
            widget.panel.appearance = NSAppearance(named: .aqua)
            widget.section(named: "Work")?.simulateHover(true)
            widget.addCategoryRowForTesting.simulateHover(true)
            try render(widget.contentForSnapshot, to: out.appendingPathComponent("expanded-hover.png"))
            widget.section(named: "Work")?.simulateHover(false)
            widget.addCategoryRowForTesting.simulateHover(false)
            print("expanded height: \(widget.panel.frame.height) (desired \(widget.desiredCardHeight))")

            // Empty list.
            let emptyStore = TaskStore(fileURL: temp.appendingPathComponent("empty.json"), debounceInterval: 60)
            let empty = WidgetController(store: emptyStore, defaults: defaults)
            empty.setCharacter(library.currentImage())
            empty.panel.appearance = NSAppearance(named: .aqua)
            empty.expand()
            try render(empty.contentForSnapshot, to: out.appendingPathComponent("expanded-empty.png"))

            // Each sample character, as the head would show it.
            for url in library.publicImageURLs() {
                let prepared = try library.prepare(from: url)
                widget.setCharacter(prepared.image)
                widget.panel.appearance = NSAppearance(named: .aqua)
                widget.collapse()
                try render(widget.contentForSnapshot,
                           to: out.appendingPathComponent("head-\(url.deletingPathExtension().lastPathComponent).png"))
            }

            // Settings window.
            let settings = CharacterSettingsController(library: library)
            settings.load()
            if let content = settings.window?.contentView {
                settings.window?.appearance = NSAppearance(named: .aqua)
                try render(content, to: out.appendingPathComponent("settings.png"))
            }
            return 0
        } catch {
            fputs("snapshot failed: \(error)\n", stderr)
            return 1
        }
    }

    static func render(_ view: NSView, to url: URL) throws {
        view.layoutSubtreeIfNeeded()
        view.displayIfNeeded()
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
            throw CocoaError(.fileWriteUnknown)
        }
        view.cacheDisplay(in: view.bounds, to: rep)
        guard let data = rep.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
        try data.write(to: url)
    }
}
