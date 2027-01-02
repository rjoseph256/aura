import Testing
import Foundation
import SidetrackCore
@testable import SidetrackKit

/// A live source that plays back scripted answers and records where it was asked.
/// Runs out into failures, so an unexpected extra lookup shows up in `coords`.
private actor ScriptedLive: GemProviding {
    enum Answer { case fails, hangs, gems([Gem]) }
    private var answers: [Answer]
    private(set) var coords: [Coordinate] = []
    init(_ answers: [Answer]) { self.answers = answers }

    func gems(near coordinate: Coordinate) async -> [Gem] { await lookup(near: coordinate).gems }
    func lookup(near coordinate: Coordinate) async -> GemLookup {
        coords.append(coordinate)
        switch answers.isEmpty ? Answer.fails : answers.removeFirst() {
        case .fails: return GemLookup(gems: [], liveFailed: true)
        case .gems(let gems): return GemLookup(gems: gems, liveFailed: false)
        case .hangs:
            try? await Task.sleep(for: .seconds(3600))   // ends only when the timeout cancels it
            return GemLookup(gems: [], liveFailed: true)
        }
    }
}

private struct FixedLocal: GemProviding {
    let gems: [Gem]
    func gems(near coordinate: Coordinate) async -> [Gem] { gems }
}

@MainActor
@Suite("GemDiscoveryStore live retry (ROH-289)")
struct GemDiscoveryStoreRetryTests {
    private let start = Coordinate(latitude: 40.44, longitude: -79.99)
    private let haptics = SpyHaptics()

    private func north(_ meters: Double) -> Coordinate {
        Coordinate(latitude: start.latitude + meters / 111_320.0, longitude: start.longitude)
    }
    private func gem(_ id: String, _ source: GemSource, at c: Coordinate, tier: GemTier = .card) -> Gem {
        Gem(id: id, name: id, coordinate: c, category: .cafe, tier: tier, source: source)
    }
    private func at(_ seconds: TimeInterval) -> Date { Date(timeIntervalSince1970: 1_000 + seconds) }

    private func makeStore(local: [Gem] = [], live: ScriptedLive,
                           timeout: @escaping @Sendable () async -> Void = GemDiscoveryStoreRetryTests.never)
        -> GemDiscoveryStore {
        GemDiscoveryStore(
            provider: CompositeGemProvider(local: [FixedLocal(gems: local)], live: live,
                                           timeout: timeout, retryTimeout: Self.never),
            seen: InMemorySeen(), haptics: haptics)
    }
    /// A timeout that never wins; the race cancels it.
    nonisolated private static func never() async { try? await Task.sleep(for: .seconds(3600)) }

    /// First fix at 0 s, the failed load, then the update that starts the 60 s wait.
    private func startRide(_ store: GemDiscoveryStore) async {
        store.update(at: start, now: at(0))
        await store.loadTask?.value
        store.update(at: start, now: at(1))
    }

    @Test func failedLookupIsRetriedFromTheCurrentPosition() async {
        let live = ScriptedLive([.fails, .gems([gem("osm:node/1", .live, at: north(900))])])
        let store = makeStore(live: live)
        await startRide(store)
        #expect(store.visiblePins.isEmpty)

        store.update(at: north(500), now: at(61))
        await store.retryTask?.value
        #expect(store.visiblePins.isEmpty)      // the retry itself shows nothing
        store.update(at: north(510), now: at(62))
        #expect(store.visiblePins.map(\.id) == ["osm:node/1"])
        #expect(await live.coords.map(\.latitude) == [start.latitude, north(500).latitude])
    }

    @Test func timedOutLookupIsRetriedOnce() async {
        let live = ScriptedLive([.hangs, .gems([gem("osm:node/1", .live, at: north(900))])])
        let store = makeStore(live: live, timeout: { /* fire immediately */ })
        await startRide(store)

        store.update(at: start, now: at(61))
        await store.retryTask?.value
        store.update(at: start, now: at(62))
        #expect(store.visiblePins.map(\.id) == ["osm:node/1"])

        let firstRetry = store.retryTask
        store.update(at: start, now: at(600))
        #expect(store.retryTask == firstRetry)
    }

    @Test func secondFailureStopsAndKeepsLocalGems() async {
        let live = ScriptedLive([.fails, .fails])
        let store = makeStore(local: [gem("curated:a", .curated, at: north(400)),
                                      gem("personal:b", .personal, at: north(600))], live: live)
        await startRide(store)
        store.update(at: start, now: at(61))
        await store.retryTask?.value

        for seconds in [62.0, 130, 600] {
            store.update(at: start, now: at(seconds))
            await store.retryTask?.value
        }
        #expect(await live.coords.count == 2)
        #expect(store.visiblePins.map(\.id) == ["curated:a", "personal:b"])
    }

    @Test func emptyAnswerIsNotRetried() async {
        let live = ScriptedLive([.gems([])])
        let store = makeStore(live: live)
        await startRide(store)
        store.update(at: start, now: at(61))
        store.update(at: start, now: at(600))
        #expect(store.retryTask == nil)
        #expect(await live.coords.count == 1)
    }

    @Test func noRetryBeforeTheWaitIsUp() async {
        let store = makeStore(live: ScriptedLive([.fails]))
        await startRide(store)
        store.update(at: start, now: at(60.9))
        #expect(store.retryTask == nil)
        store.update(at: start, now: at(61))
        #expect(store.retryTask != nil)
    }

    /// The ride's first fix can be an old cached one. It must not count towards the wait.
    @Test func staleFirstFixDoesNotShortenTheWait() async {
        let store = makeStore(live: ScriptedLive([.fails]))
        store.update(at: start, now: at(-300))
        await store.loadTask?.value
        store.update(at: start, now: at(0))
        store.update(at: start, now: at(1))
        #expect(store.retryTask == nil)
    }

    @Test func retryKeepsShownGemsAndTheGapBetweenCards() async {
        let newGem = gem("osm:node/1", .live, at: north(100), tier: .cardHaptic)
        let live = ScriptedLive([.fails, .gems([newGem])])
        let store = makeStore(local: [gem("curated:a", .curated, at: start)], live: live)
        await startRide(store)                    // curated:a's card shows at 0 s
        #expect(store.activeCard?.id == "curated:a")
        store.dismissActiveCard()

        store.update(at: start, now: at(61))
        await store.retryTask?.value
        store.update(at: start, now: at(70))      // inside the 75 s gap
        #expect(store.visiblePins.count == 2)
        #expect(store.activeCard == nil)
        #expect(haptics.count == 0)

        store.update(at: start, now: at(76))      // gap over: the new gem, not curated:a again
        #expect(store.activeCard?.id == "osm:node/1")
        store.dismissActiveCard()
        store.update(at: start, now: at(200))
        #expect(store.activeCard == nil)
    }

    @Test func retriedGemsAreDedupedAgainstLocalOnes() async {
        let live = ScriptedLive([.fails, .gems([gem("osm:node/1", .live, at: north(410))])])
        let store = makeStore(local: [gem("curated:a", .curated, at: north(400))], live: live)
        await startRide(store)
        store.update(at: start, now: at(61))
        await store.retryTask?.value
        store.update(at: start, now: at(62))
        #expect(store.visiblePins.map(\.id) == ["curated:a"])
    }
}
