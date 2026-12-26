import Testing
@testable import ThyraCore

@Suite struct WebAddressTests {
    @Test func recognisesAddresses() {
        #expect(WebAddress.url(from: "example.com")?.absoluteString == "https://example.com")
        #expect(WebAddress.url(from: " github.com/apple/swift ")?.absoluteString == "https://github.com/apple/swift")
        #expect(WebAddress.url(from: "http://example.com/a?b=c")?.absoluteString == "http://example.com/a?b=c")
        #expect(WebAddress.url(from: "HTTPS://Example.com")?.absoluteString == "HTTPS://Example.com")
        #expect(WebAddress.url(from: "sub.domain.co.uk")?.absoluteString == "https://sub.domain.co.uk")
        #expect(WebAddress.url(from: "localhost:3000")?.absoluteString == "http://localhost:3000")
        #expect(WebAddress.url(from: "192.168.1.1/admin")?.absoluteString == "http://192.168.1.1/admin")
    }

    @Test func aFileNameIsNoAddress() {
        for name in ["invoice.pdf", "Notes.TXT", "report.final.docx", "photo.jpg", "data.json", "Thyra.dmg", "config.toml"] {
            #expect(WebAddress.url(from: name) == nil, "\(name)")
        }
        // With a path it is an address again, and endings that are also domains stay one.
        #expect(WebAddress.url(from: "example.com/invoice.pdf") != nil)
        #expect(WebAddress.url(from: "readme.md") != nil)
    }

    @Test func ignoresOtherText() {
        #expect(WebAddress.url(from: "safari") == nil)
        #expect(WebAddress.url(from: "1.5 + 2") == nil)
        #expect(WebAddress.url(from: "3.14") == nil)
        #expect(WebAddress.url(from: "visual studio.code") == nil)
        #expect(WebAddress.url(from: "example.") == nil)
        #expect(WebAddress.url(from: "localhost:abc") == nil)
        #expect(WebAddress.url(from: "ftp://example.com") == nil)
        #expect(WebAddress.url(from: "https://") == nil)
        #expect(WebAddress.url(from: "") == nil)
    }
}
