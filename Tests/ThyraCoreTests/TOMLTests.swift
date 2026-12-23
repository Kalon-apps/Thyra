import ThyraCore
import Testing

@Suite struct TOMLParserTests {
    @Test func literalAndBasicStrings() throws {
        let doc = try TOMLParser.parse(#"""
        basic = "élan # \"quoted\" \\ \t\r\n\u0041\U0001F680" # outside the string
        literal = 'C:\Users\test # "quoted" \u0041'
        empty_basic = ""
        empty_literal = ''
        """#)
        #expect(doc["basic"] == .string("élan # \"quoted\" \\ \t\r\nA🚀"))
        #expect(doc["literal"] == .string(#"C:\Users\test # "quoted" \u0041"#))
        #expect(doc["empty_basic"] == .string(""))
        #expect(doc["empty_literal"] == .string(""))
    }

    @Test func backspaceAndFormFeedEscapes() throws {
        let doc = try TOMLParser.parse(#"value = "a\bb\fc""#)
        #expect(doc["value"] == .string("a\u{8}b\u{C}c"))
    }

    @Test func arraysCanBeNestedAndSpanLines() throws {
        let doc = try TOMLParser.parse("""
        items = [
            "a", # comment between entries
            [true, false],
            { id = 1_000 },
            -3, +1.25, 2e3,
        ]
        empty = [
            # no entries
        ]
        """)
        #expect(doc["items"] == .array([
            .string("a"), .array([.bool(true), .bool(false)]), .table(["id": .int(1000)]),
            .int(-3), .double(1.25), .double(2000),
        ]))
        #expect(doc["empty"] == .array([]))
    }

    @Test func inlineTablesAndDottedKeysKeepQuotedDots() throws {
        let doc = try TOMLParser.parse(#"""
        root . "a.b" = "one"
        root.'c.d' = "two"
        [outer."inner.name"]
        "" = { meta.count = 2, meta."a.b" = [1, 2], nested = { ok = true }, empty = {} }
        """#)
        #expect(doc["root"] == .table(["a.b": .string("one"), "c.d": .string("two")]))
        #expect(doc["outer"]?["inner.name"]?[""] == .table([
            "meta": .table(["count": .int(2), "a.b": .array([.int(1), .int(2)])]),
            "nested": .table(["ok": .bool(true)]),
            "empty": .table([:]),
        ]))
    }

    @Test func nestedTableHeadersAndRootValues() throws {
        let doc = try TOMLParser.parse("name = 'root'\r\n[outer.inner]\r\nname = 'nested'\r\n[outer]\r\n[other]")
        #expect(doc["name"] == .string("root"))
        #expect(doc["outer"]?["inner"]?["name"] == .string("nested"))
        #expect(doc["other"] == .table([:]))
        #expect(try TOMLParser.parse("\t # comment\r\n\r\n").isEmpty)
    }

    @Test(arguments: [
        ("[section\n", 1, "expected ']'"),
        ("entry 42", 1, "expected '='"),
        ("x = 1\r\n# comment\r\nx = 2", 3, "duplicate key 'x'"),
        ("x = 1\n[x.y]", 2, "'x' is not a table"),
        ("a.b = 1\na.b.c = 2", 2, "'b' is not a table"),
        ("a = 1 extra", 1, "unexpected 'e' after value"),
        ("a = [\n1\n2]", 3, "expected ',' or ']' in array"),
        ("a = { x = 1 y = 2 }", 1, "expected ',' or '}' in inline table"),
        ("a = { x.y = 1, x.y = 2 }", 1, "duplicate key 'y'"),
        ("a = { x = 1, }", 1, "expected a key"),
        ("# comment\na = unknown", 2, "invalid value 'unknown'"),
        ("a = # comment", 1, "expected a value"),
        ("a = 'open\nnext = 1", 1, "unterminated string"),
        ("a = \"open", 1, "unterminated string"),
        (#"a = "\q""#, 1, #"invalid escape '\q'"#),
        (#"a = "\uD800""#, 1, "invalid unicode escape"),
        (#"a = "\U00110000""#, 1, "invalid unicode escape"),
        (#"a = "\u+041""#, 1, "invalid unicode escape"),
        (#"a = "\u41"#, 1, "invalid unicode escape"),
        ("a = \"\\u12\n34", 1, "invalid unicode escape"),
        ("a = \"\\\nnext = 1", 1, "unterminated string"),
    ])
    func reportsLineAndCause(_ source: String, _ line: Int, _ message: String) {
        do {
            _ = try TOMLParser.parse(source)
            Issue.record("Expected line \(line) to fail")
        } catch let error as TOMLError {
            #expect(error.line == line)
            #expect(error.message == message)
            #expect(error.description == "line \(line): \(message)")
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
    }
}
