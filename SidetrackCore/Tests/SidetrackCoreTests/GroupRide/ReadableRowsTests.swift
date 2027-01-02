import Foundation
import Testing
import SidetrackCore

struct ReadableRowsTests {
    private struct Row: Decodable, Equatable { let name: String; let lat: Double }

    private func rows(_ json: String) throws -> [Row] {
        try JSONDecoder().decode(ReadableRows<Row>.self, from: Data(json.utf8)).rows
    }

    @Test func keepsTheRowsItCanReadInOrder() throws {
        let json = #"[{"name":"A","lat":1},{"name":"B","lat":"x"},{"name":"C"},null,7,{"name":"D","lat":2}]"#
        #expect(try rows(json) == [Row(name: "A", lat: 1), Row(name: "D", lat: 2)])
    }

    @Test func anEmptyListIsEmpty() throws {
        #expect(try rows("[]").isEmpty)
    }

    @Test func anythingButAListIsAnError() {
        #expect(throws: DecodingError.self) { try rows(#"{"message":"no"}"#) }
    }
}
