import Testing
import Foundation
import SwiftData
import SidetrackCore
@testable import SidetrackKit

/// The off-launch half of spec D2's backfill. `RideSegmentBackfill` fills `segmentsData` on
/// rows that do not have it — rides recorded before V6, and rides that keep arriving from a V5
/// device long after the migration ran, which is why it has to be re-runnable rather than a
/// one-shot migration stage.
///
/// The properties under test are the ones that let it run unattended on a rider's phone: it
/// never rewrites a row that already has segments — including one filled underneath it by
/// another writer — it survives rows it cannot read, it is resumable and cancellable, unreadable
/// rows cannot starve the budget, and it cannot throw into its caller.
///
/// Every case here calls `run` synchronously. That is deliberate: see the note on the type.
///
/// This suite was quarantined for ROH-110 and is not any more. It was never at fault: the abort
/// came from an `async` closure passed as a default argument (see `GroupRideSession.sleep`),
/// reached through the group-ride end path, and nothing here goes near it.
///
/// Why disabling this suite once measured green is still unexplained, and is most likely noise:
/// those were 4/4 and 3/4 samples against a ~30% per-process failure rate, which is far too few
/// to mean much. The tempting story — that this suite is slow enough to hold the run open — does
/// not survive measurement either: at 0.135s it is the fifth-slowest suite here, and
/// `RideSessionCoordinatorPauseTests` takes eleven times longer.
@MainActor
@Suite("Ride segment backfill", .swiftDataSerialized)
struct RideSegmentBackfillTests {
    /// Every row this suite writes starts here, comfortably outside the settling window, so a
    /// test opts into the unsettled case rather than tripping over it.
    private let longAgo = Date(timeIntervalSince1970: 1_000_000)
    private var settledBefore: Date { longAgo.addingTimeInterval(60) }

    private func pt(_ lat: Double, _ t: TimeInterval) -> TrackPoint {
        TrackPoint(coordinate: .init(latitude: lat, longitude: -80.0), elevation: nil,
                   timestamp: Date(timeIntervalSince1970: t))
    }

    /// Inserts a row in the pre-V6 shape: a flat track and no segmented blob.
    @discardableResult
    private func insertUnbackfilled(_ store: RideStore, id: UUID = UUID(),
                                    startedAt: Date? = nil, trackData: Data) throws -> UUID {
        store.container.mainContext.insert(RideRecord(
            id: id, kindRaw: "freeRide", startedAt: startedAt ?? longAgo,
            endedAt: (startedAt ?? longAgo).addingTimeInterval(1000),
            trackData: trackData, segmentsData: nil, statsData: nil,
            routeId: nil, destinationPlaceId: nil))
        try store.container.mainContext.save()
        return id
    }

    private func rawSegments(in store: RideStore, id: UUID) throws -> Data? {
        let descriptor = FetchDescriptor<RideRecord>(predicate: #Predicate { $0.id == id })
        let record = try #require(try store.container.mainContext.fetch(descriptor).first)
        return record.segmentsData
    }

    private func segments(in store: RideStore, id: UUID) throws -> [RideSegment]? {
        guard let data = try rawSegments(in: store, id: id) else { return nil }
        return try JSONDecoder().decode([RideSegment].self, from: data)
    }

    @Test func anUnbackfilledRowGainsOneSegmentCarryingEveryPoint() async throws {
        let store = try RideStore.inMemory()
        let track = [pt(40.0, 0), pt(40.1, 10), pt(40.2, 20)]
        let id = try insertUnbackfilled(store, trackData: try JSONEncoder().encode(track))

        let result = RideSegmentBackfill.run(container: store.container, settledBefore: settledBefore)

        #expect(result == .init(backfilled: 1, unreadable: 0, failedWrites: 0, remaining: 0))
        #expect(try segments(in: store, id: id) == [RideSegment(points: track)])
    }

    /// An empty flat blob is LEFT alone rather than stamped as an empty ride. It already reads
    /// as an empty ride through the mapper, so writing `[]` buys nothing — and it would freeze
    /// the row that way forever, because reads prefer `segmentsData` and nothing re-derives it.
    /// A CloudKit row whose asset has not materialized yet has exactly this shape.
    @Test func anEmptyTrackBlobIsLeftPendingRatherThanStampedEmpty() async throws {
        let store = try RideStore.inMemory()
        let id = try insertUnbackfilled(store, trackData: Data())

        let result = RideSegmentBackfill.run(container: store.container, settledBefore: settledBefore)

        #expect(result.backfilled == 0)
        #expect(result.remaining == 1)
        #expect(try rawSegments(in: store, id: id) == nil)
        // And it still reads as a whole (empty) ride meanwhile.
        #expect(try #require(try store.ride(id: id)).segments.isEmpty)
    }

    /// A ride encoded as zero points is a real fix-less ride, not a missing asset: it gets the
    /// canonical zero-segment encoding.
    @Test func anEncodedEmptyTrackBackfillsToZeroSegments() async throws {
        let store = try RideStore.inMemory()
        let id = try insertUnbackfilled(store, trackData: try JSONEncoder().encode([TrackPoint]()))

        let result = RideSegmentBackfill.run(container: store.container, settledBefore: settledBefore)

        #expect(result.backfilled == 1)
        #expect(try segments(in: store, id: id) == [])
    }

    /// A ride that started inside the settling window may still be being recorded — or paused —
    /// on another device, arriving here in pieces. Backfilling from a piece would pin the ride
    /// to that piece permanently, since reads prefer `segmentsData`.
    @Test func aRecentRideIsLeftForALaterRun() async throws {
        let store = try RideStore.inMemory()
        let track = try JSONEncoder().encode([pt(40.0, 0), pt(40.1, 10)])
        let settled = try insertUnbackfilled(store, trackData: track)
        let fresh = try insertUnbackfilled(store, startedAt: settledBefore.addingTimeInterval(60),
                                           trackData: track)

        let result = RideSegmentBackfill.run(container: store.container, settledBefore: settledBefore)

        #expect(result == .init(backfilled: 1, unreadable: 0, failedWrites: 0, remaining: 1))
        #expect(try rawSegments(in: store, id: settled) != nil)
        #expect(try rawSegments(in: store, id: fresh) == nil, "not settled yet")
    }

    /// Unreadable rows are counted and stepped over. This is the shape that broke the
    /// offset-paged design reviewed out of the first plan revision: bad rows never leave the
    /// pending set, so they have to interleave with good ones without the sweep losing its
    /// place. Hence 24 rows with every third one corrupt.
    @Test func unreadableRowsAreCountedWithoutStrandingTheRest() async throws {
        let store = try RideStore.inMemory()
        let track = try JSONEncoder().encode([pt(40.0, 0), pt(40.1, 10)])
        var goodIds: [UUID] = []
        var badIds: [UUID] = []
        for index in 0..<24 {
            let id = UUID()
            if index.isMultiple(of: 3) {
                try insertUnbackfilled(store, id: id, trackData: Data("not json \(index)".utf8))
                badIds.append(id)
            } else {
                try insertUnbackfilled(store, id: id, trackData: track)
                goodIds.append(id)
            }
        }

        let result = RideSegmentBackfill.run(container: store.container, settledBefore: settledBefore)

        #expect(result == .init(backfilled: 16, unreadable: 8, failedWrites: 0, remaining: 8))
        for id in goodIds {
            #expect(try rawSegments(in: store, id: id) != nil, "good row \(id) was stranded")
        }
        for id in badIds {
            #expect(try rawSegments(in: store, id: id) == nil, "a bad row stays nil, never garbage")
        }
    }

    /// Unreadable rows must not spend the budget, or a few corrupt rows at the front of the
    /// history would consume every run and the good rows behind them would never be reached.
    @Test func unreadableRowsDoNotSpendTheBudget() async throws {
        let store = try RideStore.inMemory()
        let track = try JSONEncoder().encode([pt(40.0, 0), pt(40.1, 10)])
        for _ in 0..<3 { try insertUnbackfilled(store, trackData: Data("garbage".utf8)) }
        var goodIds: [UUID] = []
        for _ in 0..<3 { goodIds.append(try insertUnbackfilled(store, trackData: track)) }

        let result = RideSegmentBackfill.run(container: store.container, maxRows: 3, settledBefore: settledBefore)

        #expect(result.backfilled == 3, "the budget buys three FILLED rows, not three examined")
        for id in goodIds {
            #expect(try rawSegments(in: store, id: id) != nil)
        }
    }

    /// The sweep must never touch a row that already has segments — clobbering a real
    /// multi-segment ride with a flattened one would destroy exactly what V6 exists to keep.
    /// A pending row rides along so the test cannot pass against a sweep that does nothing.
    @Test func aRowThatAlreadyHasSegmentsIsLeftByteForByteAlone() async throws {
        let store = try RideStore.inMemory()
        let ride = Ride(kind: .freeRide, startedAt: longAgo,
                        endedAt: longAgo.addingTimeInterval(610),
                        segments: [RideSegment(points: [pt(40.0, 0), pt(40.1, 10)]),
                                   RideSegment(points: [pt(41.0, 600)])],
                        stats: nil, routeId: nil, destinationPlaceId: nil)
        try store.save(ride)
        let before = try #require(try rawSegments(in: store, id: ride.id))
        let pending = try insertUnbackfilled(store,
                                             trackData: try JSONEncoder().encode([pt(42.0, 0)]))

        let result = RideSegmentBackfill.run(container: store.container, settledBefore: settledBefore)

        #expect(result.backfilled == 1, "only the pending row")
        #expect(try rawSegments(in: store, id: ride.id) == before, "existing blob untouched")
        #expect(try segments(in: store, id: ride.id)?.count == 2)
        #expect(try rawSegments(in: store, id: pending) != nil)
    }

    @Test func aSecondRunFindsNothingToDo() async throws {
        let store = try RideStore.inMemory()
        try insertUnbackfilled(store, trackData: try JSONEncoder().encode([pt(40.0, 0)]))

        #expect(RideSegmentBackfill.run(container: store.container, settledBefore: settledBefore).backfilled == 1)
        #expect(RideSegmentBackfill.run(container: store.container, settledBefore: settledBefore) == .init())
    }

    /// A budgeted run leaves the rest pending and the next run finishes the job. This is what
    /// makes a kill mid-sweep cost only the row in flight: a row is pending precisely while its
    /// `segmentsData` is nil, so there is no progress state to lose.
    @Test func aBudgetedRunIsResumable() async throws {
        let store = try RideStore.inMemory()
        let track = try JSONEncoder().encode([pt(40.0, 0), pt(40.1, 10)])
        for _ in 0..<10 { try insertUnbackfilled(store, trackData: track) }

        let first = RideSegmentBackfill.run(container: store.container, maxRows: 4, settledBefore: settledBefore)
        #expect(first == .init(backfilled: 4, unreadable: 0, failedWrites: 0, remaining: 6))

        let second = RideSegmentBackfill.run(container: store.container, settledBefore: settledBefore)
        #expect(second == .init(backfilled: 6, unreadable: 0, failedWrites: 0, remaining: 0))
    }

    /// Cancellation is how a starting ride takes the device back (`SidetrackApp` cancels the sweep
    /// on `isRideActive`). A cancelled run stops rather than grinding through the history under
    /// the rider's ride, and whatever it already wrote stays written — it saves per row, so a
    /// cancelled run is a shorter run, not a lost one.
    ///
    /// `isCancelled` is injected rather than read from an ambient `Task`, so this is exact: no
    /// racing a `cancel()` against the first rows, and no task machinery in the test at all.
    ///
    /// **No `Task` here, and none needed.** This test used to spawn a detached task and cancel
    /// it. Injecting `isCancelled` is simply the better test — it removes a race rather than
    /// managing one. (It was rewritten under the belief that the detached task caused the
    /// ROH-110 abort; it did not, see the note on `RideSegmentBackfill`. The shape is kept on
    /// its own merits.)
    @Test func cancellationStopsTheSweep() throws {
        let store = try RideStore.inMemory()
        let track = try JSONEncoder().encode([pt(40.0, 0), pt(40.1, 10)])
        for _ in 0..<40 { try insertUnbackfilled(store, trackData: track) }

        let result = RideSegmentBackfill.run(container: store.container,
                                             settledBefore: settledBefore,
                                             isCancelled: { true })

        #expect(result.backfilled == 0, "a cancelled sweep does no work")
        #expect(result.remaining == 40)
        let stillPending = try store.container.mainContext.fetchCount(
            FetchDescriptor<RideRecord>(predicate: #Predicate { $0.segmentsData == nil }))
        #expect(stillPending == result.remaining, "the reported remainder matches the store")
    }

    /// A second writer fills one of the pending rows while the sweep is mid-run — another sweep
    /// on a scene reconnect, or a CloudKit import landing. The nil re-check immediately before
    /// the write is what stops the sweep rewriting (and re-exporting) that row.
    ///
    /// The `isCancelled` hook is the injection point: it is called before every row, so the first
    /// call is a deterministic "meanwhile, elsewhere…" without spawning anything. Two real
    /// concurrent sweeps would test the same property, but only by reintroducing the task shape
    /// that aborts CI — and non-deterministically at that.
    @Test func aRowFilledMidSweepByAnotherWriterIsNotRewritten() throws {
        let store = try RideStore.inMemory()
        let track = try JSONEncoder().encode([pt(40.0, 0), pt(40.1, 10)])
        var ids: [UUID] = []
        for _ in 0..<4 { ids.append(try insertUnbackfilled(store, trackData: track)) }

        // Whatever the sweep's own encoding would be, this is deliberately different, so a
        // rewrite is visible rather than idempotent.
        let foreignBlob = try JSONEncoder().encode([RideSegment(points: [pt(99.0, 0)])])
        let interloper = ModelContext(store.container)
        var fired = false
        let fillOneRowElsewhere: () -> Bool = {
            guard !fired else { return false }
            fired = true
            let target = ids[2]
            let descriptor = FetchDescriptor<RideRecord>(predicate: #Predicate { $0.id == target })
            if let record = try? interloper.fetch(descriptor).first {
                record.segmentsData = foreignBlob
                try? interloper.save()
            }
            return false
        }

        let result = RideSegmentBackfill.run(container: store.container,
                                             settledBefore: settledBefore,
                                             isCancelled: fillOneRowElsewhere)

        #expect(result.backfilled == 3, "the row the other writer filled is not counted or rewritten")
        #expect(try rawSegments(in: store, id: ids[2]) == foreignBlob,
                "the other writer's blob survives byte-for-byte")
        #expect(result.remaining == 0)
    }

    /// End to end on a REAL on-disk store with an externalized track — the shape the sweep only
    /// ever meets in production, and the one the in-memory cases above cannot exercise
    /// (`SidetrackApp` skips ephemeral stores entirely).
    @Test func backfillsAnExternalizedTrackOnDiskAndReadsBackAsSegments() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("sidetrack-backfill-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let container = try ModelContainer(
            for: RideRecord.self, SavedPlaceRecord.self, SeenGemRecord.self,
            migrationPlan: RideMigrationPlan.self,
            configurations: ModelConfiguration(url: dir.appendingPathComponent("rides.store")))
        let store = RideStore(container: container)

        // 3000 points is ~300 KB of JSON — over CoreData's externalization threshold, so both
        // blobs live in the _EXTERNAL_DATA sidecar rather than inline in the row.
        let track = (0..<3000).map { pt(40.0 + Double($0) * 0.00001, TimeInterval($0)) }
        let id = try insertUnbackfilled(store, trackData: try JSONEncoder().encode(track))

        let result = RideSegmentBackfill.run(container: container, settledBefore: settledBefore)

        #expect(result.backfilled == 1)
        #expect(try rawSegments(in: store, id: id) != nil, "the blob was really written")
        let ride = try #require(try RideStore(container: container).ride(id: id))
        #expect(ride.segments == [RideSegment(points: track)])
    }
}
