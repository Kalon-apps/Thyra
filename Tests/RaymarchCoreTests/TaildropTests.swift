import Testing
@testable import RaymarchCore

@Suite struct TaildropTests {
    @Test func parsesTargets() {
        let listing = """
        Warning: client version "1.1" != tailscaled server version "1.2"
        100.106.81.106\tip0af5c6b2\toffline; last seen 14059h57m0s ago
        100.74.192.112\tiphone172
        100.85.115.15\tmac-mini

        """
        let t = Taildrop.targets(fromListing: listing)
        #expect(t.map(\.name) == ["iphone172", "mac-mini", "ip0af5c6b2"])
        #expect(t[0].online && t[0].address == "100.74.192.112")
        #expect(!t[2].online && t[2].note.hasPrefix("offline"))
        #expect(Taildrop.targets(fromListing: "") == [])
    }

    @Test func findsPhones() {
        let status = #"{"Self":{"OS":"macOS"},"Peer":{"a":{"DNSName":"iphone172.x.ts.net.","OS":"iOS"},"b":{"DNSName":"pixel.x.ts.net.","OS":"android"},"c":{"DNSName":"mini.x.ts.net.","OS":"macOS"},"d":{"OS":"iOS"}}}"#
        #expect(Taildrop.phones(fromStatus: status) == ["iphone172", "pixel"])
        #expect(Taildrop.phones(fromStatus: #"{"Peer":null}"#).isEmpty)
        #expect(Taildrop.phones(fromStatus: "").isEmpty)
    }

    @Test func sendsFilesAsSeparateArguments() {
        #expect(Taildrop.arguments(paths: ["/a b", "/c"], name: "mini") ==
                ["file", "cp", "--update-interval=0", "/a b", "/c", "mini:"])
        #expect(Taildrop.arguments(paths: [], name: "mini").isEmpty)
    }
}
