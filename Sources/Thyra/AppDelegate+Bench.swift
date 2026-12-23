import AppKit
import ThyraCore

extension AppDelegate {
    /// Builds the rows a search would show, as displaying its results does.
    private static func touch(_ results: PanelResults) {
        for i in 0..<min(12, results.count) { _ = results[i] }
    }

    /// Times the hot paths (searching, a keystroke through to a committed frame, moving the selection,
    /// opening) against the real app index, off screen and without taking focus, then quits. Times are
    /// this thread's CPU time, which is the work Thyra does itself; committing a frame also waits on
    /// the window server, so wall time is shown beside it.
    func bench() {
        Task { @MainActor in
            while apps.isEmpty { try? await Task.sleep(for: .milliseconds(50)) }
            try? await Task.sleep(for: .milliseconds(1500)) // let the icon preload finish
            func cpu() -> Double { Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)) / 1000 }
            func wall() -> Double { Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) / 1000 }
            @MainActor func time(_ label: String, rounds: Int = 400, before: @MainActor () async -> Void = {},
                                 _ body: @MainActor () -> Void) async {
                for _ in 0..<20 { await before(); body() }
                var cpus: [Double] = [], walls: [Double] = []
                for _ in 0..<rounds {
                    await before()
                    let c = cpu(), w = wall()
                    body()
                    cpus.append(cpu() - c)
                    walls.append(wall() - w)
                }
                cpus.sort()
                walls.sort()
                print(String(format: "%@ cpu %8.1f µs (p95 %8.1f)   wall %8.1f µs",
                             label.padding(toLength: 40, withPad: " ", startingAt: 0),
                             cpus[rounds / 2], cpus[rounds * 95 / 100], walls[rounds / 2]))
            }
            @MainActor func frame() { panel.displayIfNeeded(); CATransaction.flush() }
            let queries = ["s", "sa", "saf", "safa", "c", "ch", "chr", "term", "sys set", "actmon", "zzzz", "x", ""]
            print("apps indexed: \(apps.count), clipboard entries: \(clipboard.monitor.history.entries.count)")
            let mode = appsMode, clip = clipboard.mode
            var i = 0
            if let scenario = ProcessInfo.processInfo.environment["THYRA_BENCH_LOOP"] {
                // Runs one scenario for a few seconds, to look at with a profiler.
                panel.preview(appsMode, query: rootQuery)
                let end = Date().addingTimeInterval(6)
                while Date() < end {
                    if scenario == "search" {
                        for query in queries { Self.touch(mode.search(query)) }
                        continue
                    }
                    if scenario == "open" {
                        panel.dismiss(restoreFocus: false)
                        try? await Task.sleep(for: .milliseconds(1))
                        if reloadConfig() { applyConfig() }
                        rescanIfNeeded()
                        panel.preview(appsMode, query: rootQuery)
                        frame()
                        continue
                    }
                    for _ in 0..<50 {
                        if scenario == "move" { panel.moveSelection(1) }
                        else if scenario == "fresh" { panel.moveSelection(11) }
                        else { panel.setQuery(i % 2 == 0 ? "s" : "term"); i += 1 }
                        frame()
                    }
                }
                NSApp.terminate(nil)
                return
            }
            await time("search, 13 queries") { for q in queries { Self.touch(mode.search(q)) } }
            await time("search \"\" (the whole list)") { Self.touch(mode.search("")) }
            await time("search \"s\"") { Self.touch(mode.search("s")) }
            await time("search \"actmon\"") { Self.touch(mode.search("actmon")) }
            await time("clipboard search \"the\"") { Self.touch(clip.search("the")) }
            // Comparable even with an empty or disabled clipboard. Include composed characters
            // and emoji, and make the strings different so a search has to break ties.
            let history = ClipboardHistory(limit: 200, entries: (0..<200).map {
                ClipEntry(text: "Folder \($0) — 👩‍💻 notes about the project, changes, and café plans", date: .distantPast)
            })
            await time("clipboard search, 200 mixed entries") {
                precondition(history.search("the", limit: 12).count == 12)
            }
            panel.preview(appsMode, query: rootQuery)
            await time("keystroke to frame, 13 queries in turn") {
                panel.setQuery(queries[i % queries.count]); i += 1
                frame()
            }
            await time("keystroke to frame, \"s\" <-> \"term\"") {
                panel.setQuery(i % 2 == 0 ? "s" : "term"); i += 1
                frame()
            }
            await time("keystroke to frame, same results") {
                panel.setQuery(i % 2 == 0 ? "saf" : "safa"); i += 1
                frame()
            }
            panel.setQuery("")
            var step = 1
            await time("move within visible rows to frame") {
                panel.moveSelection(step)
                step = -step
                frame()
            }
            await time("move selection to frame") {
                panel.moveSelection(1)
                frame()
            }
            await time("page down to frame (every row new)") {
                panel.moveSelection(11)
                frame()
            }
            await time("open after close", rounds: 200, before: {
                panel.dismiss(restoreFocus: false)
                try? await Task.sleep(for: .milliseconds(2)) // let what a close schedules happen
            }) {
                if reloadConfig() { applyConfig() }
                rescanIfNeeded()
                panel.preview(appsMode, query: rootQuery)
                frame()
            }
            await time("open after typing and close", rounds: 200, before: {
                panel.setQuery("term")
                frame()
                panel.dismiss(restoreFocus: false)
                try? await Task.sleep(for: .milliseconds(2))
            }) {
                if reloadConfig() { applyConfig() }
                rescanIfNeeded()
                panel.preview(appsMode, query: rootQuery)
                frame()
            }
            panel.setQuery("term")
            frame()
            panel.dismiss(restoreFocus: false)
            var drawn = LauncherPanel.rowsDrawn
            try? await Task.sleep(for: .milliseconds(10))
            print("rows drawn while hidden, after typing and closing: \(LauncherPanel.rowsDrawn - drawn)")
            drawn = LauncherPanel.rowsDrawn
            var t = cpu()
            panel.preview(appsMode, query: rootQuery)
            let t1 = cpu() - t
            t = cpu()
            panel.displayIfNeeded()
            let t2 = cpu() - t
            t = cpu()
            CATransaction.flush()
            print(String(format: "then opening draws \(LauncherPanel.rowsDrawn - drawn) rows: prepare %.0f, display %.0f, commit %.0f µs", t1, t2, cpu() - t))
            // setQuery measures programmatic replacements. Exercise the live field editor and
            // its delegate too, without making Thyra the frontmost application.
            panel.setQuery("saf")
            panel.makeFirstResponder(panel.input)
            if let editor = panel.input.currentEditor() as? NSTextView {
                await time("editor replacement to frame") {
                    let next = panel.query == "saf" ? "safa" : "saf"
                    editor.insertText(next, replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
                    precondition(panel.query == next)
                    frame()
                }
            }
            let unicode = SymbolCatalog(.unicode)
            await time("Unicode open with recents", rounds: 80) {
                precondition(unicode.search("", recent: ["✓", "⌘"]).first?.glyph == "✓")
            }
            await time("Unicode search \"arrow\"", rounds: 80) {
                precondition(!unicode.search("arrow").isEmpty)
            }
            let large = ClipEntry(text: String(repeating: "a b words\r\n", count: 10_000), date: .distantPast)
            await time("clipboard info, 100k characters", rounds: 80) {
                precondition(large.information.last?.value == "30000")
            }
            NSApp.terminate(nil)
        }
    }

    /// search.keep_query: the text the root search opens with.
    var rootQuery: String { config.search.keepQuery ? panel.keptQuery : "" }

    /// Draws the apps list into the hidden panel, so the main hotkey has nothing left to do but show it.
    func prewarm() {
        guard !panel.isVisible, !apps.isEmpty else { return }
        warming = true
        defer { warming = false }
        panel.prewarm(appsMode, query: rootQuery)
    }

    /// Rests, is used as on a busy morning, and rests again, and says when. Another program measures it meanwhile.
    func useForMeasuring() {
        Task { @MainActor in
            func say(_ words: String) { print(words); fflush(stdout) }
            while apps.isEmpty { try? await Task.sleep(for: .milliseconds(50)) }
            try? await Task.sleep(for: .seconds(8))
            say("at rest")
            try? await Task.sleep(for: .seconds(12))
            for round in 0..<20 {
                panel.preview(appsMode, query: "")
                for query in ["s", "sa", "saf", "", "c", "ch", "chr", "term", "12 * 8", "sys set"] {
                    panel.setQuery(query)
                    panel.moveSelection(1)
                    panel.displayIfNeeded()
                    CATransaction.flush()
                    try? await Task.sleep(for: .milliseconds(25))
                }
                if round == 19 { say("open") ; try? await Task.sleep(for: .seconds(4)) }
                panel.dismiss(restoreFocus: false)
                try? await Task.sleep(for: .milliseconds(50))
            }
            try? await Task.sleep(for: .seconds(8))
            say("after use")
        }
    }

    /// Renders the open launcher to a PNG and quits; for checking the look without screen recording.
    func snapshot(to path: String) {
        Task { @MainActor in
            while apps.isEmpty { try? await Task.sleep(for: .milliseconds(50)) }
            let args = CommandLine.arguments
            let query = args.firstIndex(of: "--query").flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } ?? ""
            panel.preview(startMode, query: query, actions: CommandLine.arguments.contains("--actions"),
                          record: CommandLine.arguments.contains("--record"))
            // --scroll N moves the selection down N times first, to look at a scrolled list.
            if let n = args.firstIndex(of: "--scroll").flatMap({ $0 + 1 < args.count ? Int(args[$0 + 1]) : nil }) {
                for _ in 0..<n {
                    panel.moveSelection(1)
                    panel.displayIfNeeded()
                    CATransaction.flush()
                }
            }
            // --wait N gives rows that load later (semantic search) N more milliseconds.
            let wait = args.firstIndex(of: "--wait").flatMap { $0 + 1 < args.count ? Int(args[$0 + 1]) : nil } ?? 0
            // --uninstall PATH --run uninstalls that app first; the picture is of the result after the wait.
            let runs = args.contains("--uninstall") && args.contains("--run")
            let after = runs ? uninstaller.runForSnapshot() : nil
            try? await Task.sleep(for: .milliseconds(300 + max(0, wait)))
            if let after { panel.preview(after) }
            if CommandLine.arguments.contains("--layers"), let view = panel.contentView, let layer = view.layer {
                // What the layers hold, which is what reaches the screen, rather than a fresh drawing of the views.
                panel.displayIfNeeded()
                CATransaction.flush()
                let scale = panel.backingScaleFactor
                let width = Int(view.bounds.width * scale), height = Int(view.bounds.height * scale)
                let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                    space: panel.pixelSpace, bitmapInfo: IconCache.bitmapInfo)
                ctx?.translateBy(x: 0, y: CGFloat(height))
                ctx?.scaleBy(x: scale, y: -scale)
                if let ctx { layer.render(in: ctx) }
                let image = ctx?.makeImage()
                if let image, let out = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL, "public.png" as CFString, 1, nil) {
                    CGImageDestinationAddImage(out, image, nil)
                    CGImageDestinationFinalize(out)
                }
            } else if let view = panel.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                view.cacheDisplay(in: view.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
            }
            NSApp.terminate(nil)
        }
    }
}
