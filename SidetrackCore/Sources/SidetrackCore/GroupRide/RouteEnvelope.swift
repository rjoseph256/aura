import Foundation

/// The `route` column of a ride, read straight into a `Route` (ROH-114). It has three outcomes, and
/// the caller needs all three:
///
/// - **No route, by design** (an open ride): the column is absent or JSON `null`, and `data` is nil.
/// - **A route**: `data` holds it.
/// - **Something else**: `data` is there but does not decode as a `Route`. A corrupt route is not an
///   open ride, so this must not become nil. It doesn't throw either, because that would fail the
///   whole ride and tell a guest to check a code that is fine.
///
/// Only the fields of a `Route` are read; anything else in the column is left out.
public struct RouteEnvelope: Decodable, Sendable {
    public let data: Data?

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        guard !container.decodeNil() else { data = nil; return }
        data = (try? JSONEncoder().encode(container.decode(Route.self))) ?? Data()
    }
}
