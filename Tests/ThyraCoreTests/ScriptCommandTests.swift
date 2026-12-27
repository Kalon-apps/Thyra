import Foundation
import Testing
@testable import ThyraCore

@Suite struct ScriptCommandTests {
    @Test func defaultsAndOverrides() throws {
        #expect(Config.standard.scripts.isEmpty)
        let config = try Config.parse("""
        [search]
        fallbacks = ["script:say"]

        [commands]
        disabled = ["script:quiet"]

        [commands.symbols]
        "script:say" = "speaker.wave.2.fill"

        [hotkeys.commands]
        "script:say" = "alt+shift+s"

        [scripts.quiet]
        run = "true"

        [scripts.say]
        name = "Speak text"
        run = "say -- {query}"
        symbol = "speaker.wave.2"
        argument = "text to speak"
        output = "show"
        cwd = "~/Documents"
        timeout = 1.5
        confirm = true
        """)
        let quiet = try #require(config.scripts["quiet"])
        #expect(quiet == ScriptCommand(name: "quiet", run: "true", symbol: nil, argument: nil,
                                       output: .silent, cwd: nil, timeout: 30, confirm: false))
        let say = try #require(config.scripts["say"])
        #expect(say == ScriptCommand(name: "Speak text", run: "say -- {query}", symbol: "speaker.wave.2",
                                     argument: "text to speak", output: .show, cwd: "~/Documents", timeout: 1.5, confirm: true))
        #expect(config.search.fallbacks == ["script:say"])
        #expect(config.disabledCommands.contains("script:quiet"))
        #expect(config.commandSymbols["script:say"] == "speaker.wave.2.fill")
        #expect(config.commandHotkeys["script:say"] == (try KeyCombo(parsing: "alt+shift+s")))
    }

    @Test(arguments: [
        ("scripts = 1", "'scripts' must be a table"),
        ("[scripts]\nsay = true", "'scripts.say' must be a table"),
        ("[scripts.\"wrong id\"]\nrun = 'true'", "'scripts.wrong id' has an invalid id"),
        ("[scripts.say]", "missing 'scripts.say.run'"),
        ("[scripts.say]\nrun = 'true'\noutputs = 'show'", "unknown script setting 'scripts.say.outputs'"),
        ("[scripts.say]\nrun = 1", "'scripts.say.run' must be a string"),
        ("[scripts.say]\nrun = '  '", "'scripts.say.run' must be a non-empty string"),
        ("[scripts.say]\nrun = 'true'\noutput = 'print'", "'scripts.say.output' must be one of silent, copy, paste, show, notify"),
        ("[scripts.say]\nrun = 'true'\ntimeout = 0", "'scripts.say.timeout' must be a finite number greater than zero"),
        ("[scripts.say]\nrun = 'true'\ntimeout = '30'", "'scripts.say.timeout' must be a number of seconds"),
        ("[scripts.say]\nrun = 'true'\nconfirm = 'yes'", "'scripts.say.confirm' must be a boolean"),
        ("[scripts.say]\nrun = 'true'\nargument = true", "'scripts.say.argument' must be a string"),
        ("[scripts.say]\nrun = 'true'\ncwd = []", "'scripts.say.cwd' must be a string"),
        ("[scripts.say]\nrun = 'true'\napp = 1", "'scripts.say.app' must be a string"),
        ("[scripts.say]\nrun = 'true'\napp = ' '", "'scripts.say.app' must be a non-empty string"),
        ("[scripts.say]\nrun = 'true'\nwords = ['speak']", "'scripts.say.words' must be a string"),
    ])
    func errors(pointToSetting: (String, String)) {
        let (toml, message) = pointToSetting
        do {
            _ = try Config.parse(toml)
            Issue.record("Expected a config error for \(toml)")
        } catch {
            #expect(String(describing: error).hasPrefix(message))
        }
    }

    /// The app whose icon it shows, and words that find it although nobody sees them.
    @Test func aCommandNamesAnAppAndHiddenWords() throws {
        let say = try #require(try Config.parse("[scripts.say]\nrun = 'true'\napp = '/Applications/Safari.app'\nwords = 'speak aloud'").scripts["say"])
        #expect(say.app == "/Applications/Safari.app" && say.words == "speak aloud")
        let plain = try #require(try Config.parse("[scripts.say]\nrun = 'true'").scripts["say"])
        #expect(plain.app == nil && plain.words == nil)
    }

    @Test func queryAndOutputUseTheLoginEnvironment() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let work = home.appendingPathComponent("work")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        try "export FROM_LOGIN=startup\n".write(to: home.appendingPathComponent(".zprofile"), atomically: true, encoding: .utf8)
        let config = try Config.parse(#"""
        [scripts.test]
        run = 'printf "%s\n" "$FROM_LOGIN" "$PWD" {query} "$1" "$THYRA_QUERY"'
        cwd = "work"
        output = "show"
        """#)
        let script = try #require(config.scripts["test"])
        let query = "single' double\" $(printf expanded); * \\ = 雪"
        let stdout = try ScriptRunner.execute(script, query: query, shell: "/bin/zsh", home: home,
                                              environment: ["HOME": home.path, "ZDOTDIR": home.path]).get()
        let lines = ScriptRunner.outputLines(stdout)
        try #require(lines.count == 5)
        #expect(lines[0] == "startup")
        #expect(URL(fileURLWithPath: lines[1]).resolvingSymlinksInPath() == work.resolvingSymlinksInPath())
        #expect(Array(lines.suffix(3)) == [query, query, query])
        #expect(ScriptRunner.outputLines("first\r\n\nlast\n") == ["first", "", "last"])
    }

    @Test func exitFailureKeepsTheStderrTail() throws {
        let config = try Config.parse(#"""
        [scripts.test]
        run = 'printf "begin%5000s\nlast error\n" "" >&2; printf stdout; exit 7'
        output = "copy"
        """#)
        let script = try #require(config.scripts["test"])
        let reply = ScriptRunner.execute(script, query: "", shell: "/bin/sh", home: FileManager.default.temporaryDirectory)
        guard case .failure(let problem) = reply else { Issue.record("Expected exit failure"); return }
        #expect(problem.message == "Exit status 7")
        #expect(problem.stderr.utf8.count == 4096)
        #expect(problem.stderr.hasSuffix("last error\n"))
    }

    @Test func timeoutStopsAProcessWithAnOpenPipeline() throws {
        let config = try Config.parse(#"""
        [scripts.test]
        run = 'printf waiting >&2; sleep 10 | cat'
        timeout = 0.5
        output = "show"
        """#)
        let script = try #require(config.scripts["test"])
        let started = ContinuousClock.now
        let reply = ScriptRunner.execute(script, query: "", shell: "/bin/sh", home: FileManager.default.temporaryDirectory)
        guard case .failure(let problem) = reply else { Issue.record("Expected a timeout"); return }
        #expect(problem.message.hasPrefix("Timed out"))
        #expect(problem.stderr == "waiting")
        #expect(ContinuousClock.now - started < .seconds(5))
    }

    @Test func largeOutputAndBackgroundJobsDoNotBlockTheRunner() throws {
        let config = try Config.parse(#"""
        [scripts.test]
        run = 'printf "%100000s" ""; sleep 10 &'
        timeout = 3
        output = "copy"
        """#)
        let script = try #require(config.scripts["test"])
        let started = ContinuousClock.now
        let output = try ScriptRunner.execute(script, query: "", shell: "/bin/sh", home: FileManager.default.temporaryDirectory).get()
        #expect(output.count == 100_000)
        #expect(ContinuousClock.now - started < .seconds(3))
    }
}

@Suite struct ChoicesOfACommandTests {
    private func parse(_ more: String) throws -> ScriptCommand? {
        try Config.parse("[scripts.a]\nrun = \"true\"\n" + more).scripts["a"]
    }
    @Test func theyAreTexts() throws {
        #expect(try parse("choices = [\"One\", \"Two words\"]")?.choices == ["One", "Two words"])
        #expect(try parse("")?.choices == [] && parse("choices = []")?.searchChoices == false)
        for wrong in ["choices = \"One\"", "choices = [1]", "choices = [\" \"]", "choices = [\"One\"]\noutput = \"items\"", "search_choices = \"yes\""] {
            #expect(throws: ConfigError.self, "\(wrong)") { try parse(wrong) }
        }
    }
}
