import AppKit
import Testing
@testable import Thyra

/// Answers for made-up addresses inside the process, in pieces, as a slow line does. Nothing goes to the network.
private final class Pieces: URLProtocol, @unchecked Sendable {
    struct Answer { var type: String, body: Data, length: Int? = nil }
    nonisolated(unsafe) static var answers: [String: Answer] = [:]
    nonisolated(unsafe) static var sent: [String: Int] = [:]
    static let lock = NSLock()
    private var stopped = false

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() { Self.lock.withLock { stopped = true } }
    override func startLoading() {
        let url = request.url!, path = url.path
        guard let answer = Self.lock.withLock({ Self.answers[path] }) else {
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: 404, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
            client?.urlProtocolDidFinishLoading(self)
            return
        }
        var fields = ["Content-Type": answer.type]
        if let length = answer.length { fields["Content-Length"] = String(length) }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: fields)!, cacheStoragePolicy: .notAllowed)
        let here = self
        DispatchQueue.global().async {
            var rest = answer.body[...]
            while !rest.isEmpty, !Self.lock.withLock({ here.stopped }) {
                let piece = rest.prefix(1 << 16)
                rest = rest.dropFirst(piece.count)
                Self.lock.withLock { Self.sent[path, default: 0] += piece.count }
                here.client?.urlProtocol(here, didLoad: Data(piece))
                usleep(1000)
            }
            here.client?.urlProtocolDidFinishLoading(here)
        }
    }
}

@Suite(.serialized) @MainActor struct LinkIconTests {
    private let megabyte = 1 << 20

    private func icon(_ answers: [String: Pieces.Answer]) async -> (icon: Data?, sent: [String: Int]) {
        Pieces.lock.withLock { Pieces.answers = answers; Pieces.sent = [:] }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [Pieces.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let icon = await LinkIcons.download(URL(string: "https://site.invalid/link")!, with: session)
        return (icon, Pieces.lock.withLock { Pieces.sent })
    }
    private var picture: Data {
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 4, pixelsHigh: 4, bitsPerSample: 8, samplesPerPixel: 4,
                                      hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        return bitmap.representation(using: .png, properties: [:])!
    }

    @Test func aLinkToABigFileIsNotLoaded() async {
        let (icon, sent) = await icon(["/link": .init(type: "application/octet-stream", body: Data(count: 32 * megabyte)),
                                       "/favicon.ico": .init(type: "image/png", body: picture)])
        #expect(icon == picture)
        #expect(sent["/link", default: 0] < 4 * megabyte, "\(sent)")
    }

    @Test func aPageIsReadOnlyAsFarAsItsIconTagsCanBe() async {
        let head = Data("<html><head><link rel=\"icon\" href=\"/own.png\"></head>".utf8)
        let (icon, sent) = await icon(["/link": .init(type: "text/html; charset=utf-8", body: head + Data(repeating: 32, count: 32 * megabyte)),
                                       "/own.png": .init(type: "image/png", body: picture)])
        #expect(icon == picture)
        #expect(sent["/link", default: 0] < 8 * megabyte, "\(sent)")
    }

    @Test func aHugeIconIsGivenUp() async {
        let huge = picture + Data(count: 32 * megabyte)
        for length in [nil, huge.count] {
            let (icon, sent) = await icon(["/link": .init(type: "text/html", body: Data("<html>".utf8)),
                                           "/favicon.ico": .init(type: "image/png", body: huge, length: length)])
            #expect(icon == nil)
            #expect(sent["/favicon.ico", default: 0] < 8 * megabyte, "\(sent)")
        }
    }
}
