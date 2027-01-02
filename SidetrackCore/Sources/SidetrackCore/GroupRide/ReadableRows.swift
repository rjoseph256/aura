/// A list from the server that keeps the rows it can read and leaves out the rest.
public struct ReadableRows<Row: Decodable>: Decodable {
    public let rows: [Row]

    public init(from decoder: any Decoder) throws {
        rows = try decoder.singleValueContainer().decode([Attempt].self).compactMap(\.row)
    }

    private struct Attempt: Decodable {
        let row: Row?
        init(from decoder: any Decoder) throws { row = try? Row(from: decoder) }
    }
}

extension ReadableRows: Sendable where Row: Sendable {}
