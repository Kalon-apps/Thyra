import Testing
@testable import ThyraCore

@Suite struct RexSendTests {
    /// A message such as "- fix the test" must not be read as options of the command.
    @Test func aMessageThatBeginsWithADashStaysTheMessage() throws {
        let input = ["session": "s", "block": "b", "text": "- fix the test"]
        #expect(try LuaPlugin.call("rex:agents", "send", input, as: [String].self) == ["send", "-s", "s", "-b", "b", "--", "- fix the test"])
    }
}
