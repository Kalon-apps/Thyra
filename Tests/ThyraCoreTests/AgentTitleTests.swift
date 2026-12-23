import Testing
@testable import ThyraCore

@Suite struct AgentTitleTests {
    @Test func dropsMarksAndBareNames() {
        #expect(AgentTitle.clean("✳ Fix the login bug", app: "claude-code") == "Fix the login bug")
        #expect(AgentTitle.clean("⠐ Refactor parser", app: "claude-code") == "Refactor parser")
        #expect(AgentTitle.clean("can you try to resolve them…", app: "claude-code") == "can you try to resolve them…")
        #expect(AgentTitle.clean("✳ Claude Code", app: "claude-code") == nil)
        #expect(AgentTitle.clean("", app: "codex") == nil)
        #expect(AgentTitle.clean(nil, app: "codex") == nil)
        #expect(AgentTitle.clean("<task-notification>", app: "claude-code") == nil)
        #expect(AgentTitle.clean("π - sylvan", app: "qwen") == nil)
        #expect(AgentTitle.clean("π - Fix parser - thyra", app: "pi") == "Fix parser")
    }

    @Test func shortensALongFolder() {
        #expect(AgentTitle.shortFolder("~/thyra", limit: 12) == "~/thyra")
        #expect(AgentTitle.shortFolder("~/thyra/.build/worktrees/wifi", limit: 12) == "wifi")
        #expect(AgentTitle.shortFolder("~/thyra/.build/worktrees/reverse-dictionary", limit: 12) == "reverse-dic…")
        #expect(AgentTitle.shortFolder("a session with a long name", limit: 12) == "a session w…")
        #expect(AgentTitle.shortFolder("~/thyra/.build/worktrees/wifi", limit: 0) == "~/thyra/.build/worktrees/wifi")
        #expect(Config.standard.search.agentFolder == 12)
    }

    @Test func readsTheLastPromptFromATranscript() {
        let tail = """
        {"type":"user","message":{"content":"hi"}}
        {"type":"ai-title","aiTitle":"Trial combat limits","sessionId":"s"}
        {"type":"last-prompt","lastPrompt":"make the disclaimer one line\\nand more","sessionId":"s"}
        {"type":"assistant","message":{}}
        """
        #expect(ClaudeSessions.title(transcriptTail: tail) == "make the disclaimer one line")
        #expect(ClaudeSessions.title(transcriptTail: #"{"type":"ai-title","aiTitle":"Trial combat limits"}"#) == "Trial combat limits")
        #expect(ClaudeSessions.projectFolder("/Users/a/my.proj") == "-Users-a-my-proj")
    }
}
