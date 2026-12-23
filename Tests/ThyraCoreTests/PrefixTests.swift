import Testing
@testable import ThyraCore

/// [prefix]: a kind of row with a prefix is listed only after the prefix.
@Suite struct PrefixTests {
    private func prefixes(_ text: String) throws -> Prefixes { try Config.parse("[prefix]\n" + text).prefixes }
    private func split(_ p: Prefixes, _ typed: String) -> [String] { let s = p.split(typed); return [s.prefix, s.text] }

    @Test func nothingHasAPrefixByDefault() throws {
        let c = try Config.parse("")
        #expect(c.prefixes.all.isEmpty)
        for kind in Prefixes.kinds { #expect(c.prefixes.prefix(of: kind.name) == "", "\(kind.name)") }
        for typed in ["", ";", "; wall", "  a b "] { #expect(split(c.prefixes, typed) == ["", typed]) }
        // The config lists every kind there is, and nothing else.
        let table = try TOMLParser.parse(Config.defaultTOML)["prefix"]?.table
        #expect(Set(try #require(table).keys) == Set(Prefixes.kinds.map(\.name) + ["commands"]))
    }

    @Test func aPrefixOfSignsNeedsNoSpace() throws {
        let p = try prefixes("links = \"/\"\nfiles = \"'\"")
        #expect(p.prefix(of: "links") == "/" && p.prefix(of: "files") == "'" && p.prefix(of: "apps") == "")
        #expect(split(p, "/ git") == ["/", "git"] && split(p, "/git") == ["/", "git"])
        #expect(split(p, "/") == ["/", ""] && split(p, " /  ") == ["/", ""])
        #expect(split(p, "git/hub") == ["", "git/hub"])
        #expect(split(p, "'inv 24 ") == ["'", "inv 24 "])  // what follows stays as it was typed
    }

    @Test func aPrefixThatEndsInALetterNeedsASpace() throws {
        let p = try prefixes("own_commands = \"b\"\nlinks = \";a1\"")
        #expect(split(p, "brave") == ["", "brave"] && split(p, "b") == ["", "b"])
        #expect(split(p, "b ") == ["b", ""] && split(p, "b rave") == ["b", "rave"] && split(p, "B rave") == ["b", "rave"])
        #expect(split(p, ";a12") == ["", ";a12"] && split(p, ";A1 2") == [";a1", "2"])
        // Capital letters in the config are the same as well.
        #expect(try split(prefixes("links = \"Go\""), "go x") == ["go", "x"])
    }

    @Test func theLongestOneThatFitsWins() throws {
        let p = try prefixes("own_commands = \";\"\nlinks = \";;\"\nfiles = \";;b\"")
        #expect(split(p, ";x") == [";", "x"] && split(p, "; ;x") == [";", ";x"])
        #expect(split(p, ";;x") == [";;", "x"] && split(p, ";;b") == [";;", "b"] && split(p, ";;b x") == [";;b", "x"])
    }

    @Test func commandsHaveThePrefixOfTheirKindOrTheirGroup() throws {
        let c = try Config.parse("""
        [prefix]
        own_commands = ","
        launcher_commands = ">"
        [prefix.commands]
        "script:lua:work-" = ";"
        "script:lua:work-mail" = ""
        "clipboard:history" = "c"
        "" = "!"
        [link_groups.team]
        Wiki = "https://example.com"
        """)
        for (id, prefix) in [
            ("script:lua:mine", ","), ("team:search", ","), ("script:lua:work-note", ";"),
            ("script:lua:work-mail", ""),  // an empty text puts it into the normal list
            ("clipboard:history", "c"), ("clipboard:typewrite", ""), ("macos:sleep", ""), ("thyra:settings", ">"),
            ("thyra:prefixes", ""),  // or nobody would find it
        ] {
            #expect(c.prefix(ofCommand: id) == prefix, "\(id)")
        }
        #expect(c.prefixes.all.count == 4)
        #expect(try Config.parse("[show]\nown_commands = false\n[prefix]\nown_commands = \",\"").listsCommand("script:a") == false)
    }

    @Test func whatAPrefixFindsHasAName() throws {
        let p = try Config.parse("""
        [prefix]
        links = ";"
        files = "'"
        [prefix.commands]
        "script:lua:work-" = ";"
        "spotify:" = "m"
        "macos:sleep" = "z"
        """).prefixes
        func names(_ prefix: String) -> [String] { p.names(behind: prefix) { $0 == "macos:sleep" ? "Sleep" : nil } }
        #expect(names("'") == ["Files"] && names(";") == ["Saved links", "Work commands"])
        #expect(names("m") == ["Spotify commands"] && names("z") == ["Sleep"] && names("") == [])
    }

    @Test func onesThatCannotWorkAreRefusedInPlainWords() throws {
        func refusal(_ prefix: String, _ table: String = "[prefix]\nlinks") -> String? {
            do { _ = try Config.parse("\(table) = \(ConfigWriter.quote(prefix))"); return nil } catch { return "\(error)" }
        }
        for prefix in ["2", "-", "(", ".", "5x", "--", "(2"] {
            #expect(refusal(prefix) == "\"\(prefix)\" can't be the prefix of Saved links: a sum can begin like that", "\(prefix)")
        }
        for prefix in [" ;", "; ", " "] {
            #expect(refusal(prefix) == "\"\(prefix)\" can't be the prefix of Saved links: it begins or ends with a space", "\(prefix)")
        }
        #expect(refusal("-", "[prefix.commands]\n\"script:lua:work-\"")?.contains("the prefix of Work commands: a sum") == true)
        for prefix in ["", ";", "/", "'", "b", "2nd", "-b", "(:", "@", "ä", "🙂", "go to"] { #expect(refusal(prefix) == nil, "\(prefix)") }
        #expect(throws: ConfigError.self) { try Config.parse("[prefix]\nlinks = 1") }
        #expect(throws: ConfigError.self) { try Config.parse("[prefix.commands]\n\"a:\" = true") }
    }

    @Test func whatIsTypedForARowFindsIt() throws {
        let p = try prefixes("links = \"b\"\nfiles = \"'\"")
        for prefix in ["b", "'", ""] { #expect(split(p, Prefixes.typed(prefix, "inv 24")) == [prefix, "inv 24"]) }
        #expect(split(p, Prefixes.typed("b", "")) == ["b", ""] && Prefixes.typed("", "") == "")
    }

    // MARK: the lists

    @Test func eachListHasOnlyWhatIsBehindItsPrefix() {
        let names = ["Wallpaper Engine", "Next wallpaper", "Safari", "Wall clock", "Wallpaper folder"]
        let lists = RootList.lists(names: names, hidden: ["", "", "", "", "walls"], aliases: [["w"], [], [], [], ["w", "x"]],
                                   prefixes: ["", ";", "", "", ";"])
        #expect(Set(lists.keys) == ["", ";"])
        #expect(lists[""]?.items == [0, 2, 3] && lists[";"]?.items == [1, 4])
        #expect(lists[""]?.rank("wall") == [3, 0] && lists[";"]?.rank("wall") == [4, 1])
        #expect(lists[";"]?.rank("saf") == [] && lists[""]?.rank("saf") == [2])
        // The same alias in both lists finds the one that is there.
        #expect(lists[""]?.rank("W").first == 0 && lists[";"]?.rank("w").first == 4 && lists[""]?.rank("x") == [])
        #expect(RootList.lists(names: ["A"], hidden: [""], aliases: [[]], prefixes: ["a"])[""]?.items == [])
    }

    @Test func usageDecidesWithinAList() {
        var lists = RootList.lists(names: ["Notes", "Notion", "Notary"], hidden: ["", "", ""], aliases: [[], [], []], prefixes: ["", ";", ";"])
        #expect(lists[";"]?.rank("not") == [1, 2])
        lists[";"]?.boosts = [0, 300]  // one for each item of the list, not of everything
        #expect(lists[";"]?.rank("not") == [2, 1])
    }
}
