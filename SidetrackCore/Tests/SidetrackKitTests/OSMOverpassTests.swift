import Testing
import Foundation
import SidetrackCore
@testable import SidetrackKit

@Suite("OSM Overpass")
struct OSMOverpassTests {
    @Test func queryBoundsToRadiusAndKeys() {
        let q = OSMOverpass.query(near: Coordinate(latitude: 40.44, longitude: -79.99), radiusMeters: 1200)
        #expect(q.contains("around:1200,40.44,-79.99"))
        #expect(q.contains("[out:json]"))
        #expect(q.contains("tourism"))
    }

    @Test func decodesNodesWithTags() throws {
        let json = Data("""
        {"elements":[
          {"type":"node","id":42,"lat":40.44,"lon":-79.99,"tags":{"tourism":"viewpoint","name":"Grandview"}},
          {"type":"node","id":43,"lat":40.45,"lon":-79.98,"tags":{"amenity":"cafe"}},
          {"type":"way","id":99,"tags":{"leisure":"park"}}
        ]}
        """.utf8)
        let els = try #require(OSMOverpass.elements(from: json))
        #expect(els.count == 2)   // way dropped (no lat/lon)
        #expect(els[0].id == "osm:node/42")
        #expect(els[0].name == "Grandview")
        #expect(els[0].tags["tourism"] == "viewpoint")
        #expect(els[1].name == nil)
    }

    @Test func malformedDataYieldsNil() {
        #expect(OSMOverpass.elements(from: Data("nonsense".utf8)) == nil)
    }

    /// Overpass reports a runtime error as a 200 with a `remark`. Partial results are still used.
    @Test func remarkWithNoElementsYieldsNil() throws {
        let failed = Data(#"{"elements":[],"remark":"runtime error: Query timed out"}"#.utf8)
        #expect(OSMOverpass.elements(from: failed) == nil)

        let partial = Data("""
        {"elements":[{"type":"node","id":42,"lat":40.44,"lon":-79.99}],"remark":"runtime error"}
        """.utf8)
        #expect(OSMOverpass.elements(from: partial)?.count == 1)
    }
}
