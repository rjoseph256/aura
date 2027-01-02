import Testing
import Foundation
import SidetrackCore
@testable import SidetrackKit

class StubURLProtocol: URLProtocol {
    nonisolated(unsafe) static var body: Data = Data()
    nonisolated(unsafe) static var status: Int = 200
    nonisolated(unsafe) static var requestCount: Int = 0
    /// While true, requests start but never answer, so only cancellation can end them.
    nonisolated(unsafe) static var hangs = false
    static func set(status: Int, body: Data) { Self.status = status; Self.body = body; Self.hangs = false }
    static func resetCount() { Self.requestCount = 0 }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.requestCount += 1
        if Self.hangs { return }
        let resp = HTTPURLResponse(url: request.url!, statusCode: Self.status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Self.body)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@Suite("LiveGemProvider", .serialized)
struct LiveGemProviderTests {
    private func session() -> URLSession {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [StubURLProtocol.self]
        return URLSession(configuration: cfg)
    }

    @Test func decodesLiveGemsCappedAtTier2() async {
        StubURLProtocol.set(status: 200, body: Data())
        StubURLProtocol.body = Data("""
        {"elements":[{"type":"node","id":7,"lat":40.44,"lon":-79.99,"tags":{"tourism":"viewpoint","name":"Grandview"}}]}
        """.utf8)
        let provider = LiveGemProvider(session: session())
        let gems = await provider.gems(near: Coordinate(latitude: 40.44, longitude: -79.99))
        #expect(gems.count == 1)
        #expect(gems.first?.tier == .card)
        #expect(gems.first?.source == .live)
        #expect(gems.first?.id == "osm:node/7")
    }

    @Test func serverErrorYieldsEmpty() async {
        StubURLProtocol.set(status: 503, body: Data())
        let provider = LiveGemProvider(session: session())
        let gems = await provider.gems(near: Coordinate(latitude: 40.44, longitude: -79.99))
        #expect(gems.isEmpty)
    }

    @Test func unmappedElementsDropped() async {
        StubURLProtocol.set(status: 200, body: Data())
        StubURLProtocol.body = Data("""
        {"elements":[{"type":"node","id":8,"lat":40.44,"lon":-79.99,"tags":{"shop":"bakery"}}]}
        """.utf8)
        let provider = LiveGemProvider(session: session())
        #expect(await provider.gems(near: Coordinate(latitude: 40.44, longitude: -79.99)).isEmpty)
    }

    /// Two calls near the same coordinate, within the cache's staleness window, must hit the
    /// network only ONCE — the second is served from `GemRegionCache`. Proves Fix 1's
    /// composition, not just that the cache type itself works in isolation.
    @Test func secondCallNearSameCoordinateReusesCache() async {
        StubURLProtocol.resetCount()
        StubURLProtocol.set(status: 200, body: Data())
        StubURLProtocol.body = Data("""
        {"elements":[{"type":"node","id":7,"lat":40.44,"lon":-79.99,"tags":{"tourism":"viewpoint","name":"Grandview"}}]}
        """.utf8)
        final class Clock: @unchecked Sendable { var tick = Date(timeIntervalSince1970: 0) }
        let clock = Clock()
        let provider = LiveGemProvider(session: session(), cache: GemRegionCache(), now: { clock.tick })
        let coordinate = Coordinate(latitude: 40.44, longitude: -79.99)

        let first = await provider.gems(near: coordinate)
        clock.tick = clock.tick.addingTimeInterval(30)   // well within the default 600s staleness window
        let second = await provider.gems(near: coordinate)

        #expect(StubURLProtocol.requestCount == 1)
        #expect(first.count == 1)
        #expect(second == first)
    }

    // MARK: - Failed fetches are not cached (ROH-113)

    private let pittsburgh = Coordinate(latitude: 40.44, longitude: -79.99)
    private let oneGem = Data("""
    {"elements":[{"type":"node","id":7,"lat":40.44,"lon":-79.99,"tags":{"tourism":"viewpoint","name":"Grandview"}}]}
    """.utf8)

    /// The reported path: the composite's timeout wins and cancels the live fetch mid-flight.
    /// The next lookup in the same cell must go back to the network.
    @Test func timedOutFetchIsNotCached() async {
        StubURLProtocol.set(status: 200, body: oneGem)
        StubURLProtocol.hangs = true
        let live = LiveGemProvider(session: session(), now: { Date(timeIntervalSince1970: 0) })
        let composite = CompositeGemProvider(local: [], live: live, timeout: { /* fire immediately */ })
        #expect(await composite.gems(near: pittsburgh).isEmpty)

        StubURLProtocol.hangs = false
        #expect(await live.gems(near: pittsburgh).map(\.id) == ["osm:node/7"])
    }

    @Test func serverErrorIsNotCached() async {
        StubURLProtocol.set(status: 503, body: Data())
        let live = LiveGemProvider(session: session(), now: { Date(timeIntervalSince1970: 0) })
        #expect(await live.gems(near: pittsburgh).isEmpty)

        StubURLProtocol.set(status: 200, body: oneGem)
        #expect(await live.gems(near: pittsburgh).map(\.id) == ["osm:node/7"])
    }

    /// A 200 that isn't Overpass JSON (a captive portal page, say) says nothing about gems here.
    @Test func undecodableResponseIsNotCached() async {
        StubURLProtocol.set(status: 200, body: Data("<html>Sign in</html>".utf8))
        let live = LiveGemProvider(session: session(), now: { Date(timeIntervalSince1970: 0) })
        #expect(await live.gems(near: pittsburgh).isEmpty)

        StubURLProtocol.set(status: 200, body: oneGem)
        #expect(await live.gems(near: pittsburgh).map(\.id) == ["osm:node/7"])
    }

    /// A 200 carrying an Overpass error remark is a server failure, not an empty area (ROH-289).
    @Test func errorRemarkIsNotCached() async {
        StubURLProtocol.set(status: 200, body: Data(#"{"elements":[],"remark":"runtime error"}"#.utf8))
        let live = LiveGemProvider(session: session(), now: { Date(timeIntervalSince1970: 0) })
        #expect(await live.lookup(near: pittsburgh) == GemLookup(gems: [], liveFailed: true))

        StubURLProtocol.set(status: 200, body: oneGem)
        #expect(await live.gems(near: pittsburgh).map(\.id) == ["osm:node/7"])
    }

    /// The other side of the distinction: a real "nothing here" answer is still cached.
    @Test func genuinelyEmptyRegionIsCached() async {
        StubURLProtocol.set(status: 200, body: Data(#"{"elements":[]}"#.utf8))
        StubURLProtocol.resetCount()
        let live = LiveGemProvider(session: session(), now: { Date(timeIntervalSince1970: 0) })
        #expect(await live.lookup(near: pittsburgh) == GemLookup(gems: [], liveFailed: false))
        #expect(await live.gems(near: pittsburgh).isEmpty)
        #expect(StubURLProtocol.requestCount == 1)
    }
}
