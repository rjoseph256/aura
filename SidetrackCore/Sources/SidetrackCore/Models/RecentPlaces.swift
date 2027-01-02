import Foundation

/// The stored form of Home's recent destinations.
public enum RecentPlaces {
    /// Decodes a stored list, keeping only places on Earth. Empty when the data is unreadable.
    public static func decode(_ data: Data) -> [Place] {
        let places = (try? JSONDecoder().decode([Place].self, from: data)) ?? []
        return places.filter(\.coordinate.isOnEarth)
    }
}
