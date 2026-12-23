import Foundation
import Testing
@testable import ThyraCore

@Suite struct HerdrTests {
    @Test func findsAgentsInTheTerminalList() {
        let listing = """
        {"hidden_finished":46,"machines":[{"name":"mac-mini","state":"connected"}],"terminals":[
        {"address":"t1bd","agent":"zsh","cwd":"/p/StormySeas","state":"live","turn":0,"where":"StormySeas / 1"},
        {"address":"t1hb","agent":"claude-code","cwd":"/p/StormySeas","state":"live","status":"working","turn":3,"where":"StormySeas / 2"},
        {"address":"t1hh","agent":"claude-code","cwd":"/p/thyra","state":"live","status":"done","turn":3,"where":"thyra / 2"},
        {"address":"t1zz","agent":"claude-code","state":"finished","status":"done","where":"old / 1"},
        {"address":"mac-mini/t3","agent":"codex","cwd":"/u/app","state":"live","status":{"app":"codex","state":"blocked"},"where":"app / 1"}]}
        """
        let a = HerdrAgents.agents(listing: Data(listing.utf8))
        #expect(a.map(\.address) == ["mac-mini/t3", "t1hh", "t1hb"])
        #expect(a[0].status == "blocked" && a[0].machine == "mac-mini" && a[0].app == "codex")
        #expect(a[1].machine == nil && a[1].place == "thyra / 2")
        #expect(HerdrAgents.agents(listing: Data("nope".utf8)) == [])
        #expect(HerdrAgents.title(get: Data(#"{"title":"✳ Fix the build"}"#.utf8), app: "claude-code") == "Fix the build")
    }

    @Test func agentCommandArguments() throws {
        let input = ["address": "mini/t1", "text": "hello there"]
        #expect(try LuaPlugin.call("herdr:agents", "send", input, as: [String].self) == ["send", "mini/t1", "hello there"])
        #expect(HerdrAgents.rank("done") < HerdrAgents.rank("working"))
    }
}
