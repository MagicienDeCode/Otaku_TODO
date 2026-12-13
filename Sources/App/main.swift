import AppKit

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let arguments = CommandLine.arguments

    // Developer aid used by build.sh: render the UI to PNG files and exit.
    if let i = arguments.firstIndex(of: "--snapshot"), i + 1 < arguments.count {
        app.setActivationPolicy(.prohibited)
        exit(Snapshot.run(outputDirectory: URL(fileURLWithPath: arguments[i + 1], isDirectory: true)))
    }

    // Shows which conf.yaml and folders this copy of OTAKU uses.
    if arguments.contains("--print-paths") {
        let paths = AppPaths.standard()
        print("config:   \(paths.configFile?.path ?? "(none found)")")
        print("data:     \(paths.dataDirectory.path)")
        print("pictures: \(paths.publicDirectory.path)")
        for problem in paths.problems { print("problem:  \(problem)") }
        exit(paths.problems.isEmpty ? 0 : 1)
    }

        if arguments.contains("--ui-selftest") {
        app.setActivationPolicy(.accessory)
        exit(UISelfTest.run())
    }

    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}
