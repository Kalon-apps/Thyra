import Foundation
import Testing
@testable import ThyraCore

@Suite struct FaviconsTests {
    let page = URL(string: "https://example.com/docs/page")!

    @Test func noHTMLGivesFaviconIco() {
        #expect(Favicons.candidates(page: page, html: nil).map(\.absoluteString) == ["https://example.com/favicon.ico"])
    }

    @Test func readsLinkTagsNearestToWantedSizeFirst() {
        let html = """
        <html><head><title>x</title>
        <LINK REL="shortcut icon" HREF="/small.ico">
        <link rel='icon' sizes='16x16' href='i16.png'>
        <link href="https://cdn.example.net/i192.png?a=1&amp;b=2" sizes="192x192" rel="icon" />
        <link rel="apple-touch-icon" sizes="76x76" href="//static.example.com/touch.png">
        <link rel="mask-icon" href="/mask.svg" color="#000">
        <link rel="stylesheet" href="/icon.css">
        <link rel=icon type=image/svg+xml href=/v.svg>
        </head>
        """
        #expect(Favicons.candidates(page: page, html: html).map(\.absoluteString) == [
            "https://example.com/v.svg",
            "https://static.example.com/touch.png",
            "https://cdn.example.net/i192.png?a=1&b=2",
            "https://example.com/small.ico",
            "https://example.com/docs/i16.png",
            "https://example.com/favicon.ico",
        ])
    }

    @Test func leavesOutOtherSchemesAndDuplicates() {
        let html = #"<link rel="icon" href="data:image/png;base64,AAAA"><link rel="icon" href="/favicon.ico"><linker rel="icon" href="/no.png">"#
        #expect(Favicons.candidates(page: page, html: html).map(\.absoluteString) == ["https://example.com/favicon.ico"])
    }

    @Test func keyIsTheHost() {
        #expect(Favicons.key(for: "https://www.GitHub.com/apple/swift") == "github.com")
        #expect(Favicons.key(for: "https://github.com") == "github.com")
        #expect(Favicons.key(for: "http://localhost:3000/x") == "localhost_3000")
        #expect(Favicons.key(for: "nothing") == nil)
    }

    @Test func settingDefaultsOn() throws {
        #expect(try Config.parse("").search.linkFavicons)
        #expect(try !Config.parse("[search]\nlink_favicons = false").search.linkFavicons)
    }
}
