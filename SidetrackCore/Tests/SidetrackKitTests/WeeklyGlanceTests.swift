import Testing
import Foundation
import SidetrackCore
@testable import SidetrackKit

@Suite struct WeeklyGlanceTests {
    private let now = Date(timeIntervalSince1970: 1_750_000_000) // fixed
    // Fixed UTC calendar so day-bucketing + weekday are deterministic regardless of the CI
    // runner's timezone (the "today/yesterday/EEE" logic reads calendar.timeZone).
    private let utc: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()
    private func summary(_ meters: Double, daysAgo: Int) -> RideSummary {
        RideSummary(id: UUID(), kind: .freeRide,
                    startedAt: now.addingTimeInterval(Double(-daysAgo) * 86_400),
                    endedAt: now, hasStats: true, distanceMeters: meters,
                    movingTimeSeconds: 1800, elevationGainMeters: 50,
                    destinationName: nil, thumbnailCoordinates: [])
    }

    @Test func noRidesNoLast_promptsFirstRide() {
        let s = WeeklyGlance.headline(week: .zero, goalMeters: 40_000, lastRide: nil,
                                      units: .imperial, now: now)
        #expect(s == "Plan your first ride to start your weekly goal")
    }

    @Test func noRidesThisWeek_showsLastRideDistanceAndDay() {
        let last = summary(29_600, daysAgo: 1) // ~18.4 mi, yesterday
        let s = WeeklyGlance.headline(week: .zero, goalMeters: 40_000, lastRide: last,
                                      units: .imperial, now: now, calendar: utc)
        #expect(s == "18.4 mi last ride, yesterday")
    }

    @Test func noRidesThisWeek_earlierInWeek_showsWeekdayAbbrev() {
        let last = summary(29_600, daysAgo: 3) // beyond yesterday → "EEE" branch
        // Independent UTC/POSIX formatter mirrors the impl's expected weekday for this fixture.
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")!
        f.dateFormat = "EEE"
        let expectedDay = f.string(from: last.startedAt)
        let s = WeeklyGlance.headline(week: .zero, goalMeters: 40_000, lastRide: last,
                                      units: .imperial, now: now, calendar: utc)
        #expect(s == "18.4 mi last ride, \(expectedDay)")
    }

    @Test func underGoalMidWeek_showsDistanceRemaining() {
        let week = WeeklyRideStats(distanceMeters: 29_600, rideCount: 1,
                                   elevationGainMeters: 50, movingTimeSeconds: 1800)
        let s = WeeklyGlance.headline(week: week, goalMeters: 40_000, lastRide: summary(29_600, daysAgo: 1),
                                      units: .imperial, now: now)
        #expect(s == "6.5 mi to your weekly goal") // (40000-29600)m = 10400m ≈ 6.5 mi
    }

    @Test func atOrOverGoal_showsComplete() {
        let week = WeeklyRideStats(distanceMeters: 80_000, rideCount: 5,
                                   elevationGainMeters: 0, movingTimeSeconds: 0)
        let s = WeeklyGlance.headline(week: week, goalMeters: 40_000, lastRide: nil,
                                      units: .imperial, now: now)
        #expect(s == "Weekly goal complete — 200%")
    }

    @Test func ringFractionClampsToOne() {
        let week = WeeklyRideStats(distanceMeters: 80_000, rideCount: 5,
                                   elevationGainMeters: 0, movingTimeSeconds: 0)
        #expect(WeeklyGlance.ringFraction(week: week, goalMeters: 40_000) == 1.0)
    }
}
