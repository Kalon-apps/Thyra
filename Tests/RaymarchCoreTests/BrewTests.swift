import Testing
@testable import RaymarchCore

@Suite struct BrewPluginTests {
    @Test func jobArgumentsAndCompletion() {
        #expect(Brew.arguments(.install, ["--cask", "firefox"]) == ["install", "--cask", "firefox"])
        #expect(Brew.arguments(.uninstall, []) == nil)
        #expect(Brew.arguments(.uninstall, ["wget"]) == ["uninstall", "wget"])
        #expect(Brew.arguments(.upgrade, []) == ["upgrade"])
        #expect(Brew.completion(.upgrade, [], last: "Installed wget") == "Upgraded everything")
        #expect(Brew.completion(.uninstall, ["wget"], last: "Removed wget 1.2") == "Removed wget 1.2")
    }

    @Test func batchedProgress() {
        let result = Brew.progress(["Error: first", " Error: second ", "==> Downloading https://example.org/My%20App.zip?q=1"])
        #expect(result?.reason == "second")
        #expect(result?.latest == "Downloading My App.zip")
    }
}

@Suite struct BrewSearchTests {
    let catalog = Brew.Catalog(formulae: "git\ngit-lfs\n--help\n", casks: "google-chrome\nfirefox\ngithub\n")

    @Test func rankedSuggestions() {
        #expect(catalog.matches(["git"]).first == ["--formula", "git"])
        #expect(catalog.matches(["GCm"]) == [["--cask", "google-chrome"]])
        #expect(catalog.matches(["google", "chr"]) == [["--cask", "google-chrome"]])
        #expect(catalog.matches(["--cask", "git"]) == [["--cask", "github"]])
        #expect(catalog.matches(["--force", "git"]).isEmpty)
        #expect(catalog.matches([]).count == 5)
        #expect(catalog.matches(["--formula"]).count == 2)
    }
}
