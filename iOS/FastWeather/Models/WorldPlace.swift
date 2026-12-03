//
//  WorldPlace.swift
//  Fast Weather
//
//  Models for Places of the World: curated categories of famous places
//  (bridges, beaches, extreme-weather spots) loaded from places-of-the-world.json
//

import Foundation

struct WorldPlacesFile: Codable {
    let categories: [WorldPlaceCategory]
}

struct WorldPlaceCategory: Codable, Hashable, Identifiable {
    let name: String
    let description: String
    let places: [WorldPlace]

    var id: String { name }
}

struct WorldPlace: Codable, Hashable {
    let name: String
    let description: String
    let city: String?
    let state: String?
    let country: String
    let latitude: Double
    let longitude: Double
    /// Some US bridges and beaches are pinned over water, where the National Weather Service
    /// answers only for the sea. Those have a second point on land, asked about as well as the
    /// pin and used for alerts only.
    var alertLatitude: Double? = nil
    var alertLongitude: Double? = nil

    enum CodingKeys: String, CodingKey {
        case name
        case description
        case city
        case state
        case country
        case latitude = "lat"
        case longitude = "lon"
        case alertLatitude = "alertLat"
        case alertLongitude = "alertLon"
    }

    /// Bundled places that have an alert point.
    private static let withAlertPoint: [WorldPlace] = {
        guard let url = Bundle.main.url(forResource: "places-of-the-world", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let file = try? JSONDecoder().decode(WorldPlacesFile.self, from: data) else { return [] }
        return file.categories.flatMap(\.places).filter { $0.alertLatitude != nil && $0.alertLongitude != nil }
    }()

    /// The land to ask about for a point's alerts: usually the point itself. Matched by coordinates
    /// (within about 300 m), so places saved before the data had alert points work too.
    static func alertCoordinate(latitude: Double, longitude: Double) -> (latitude: Double, longitude: Double) {
        let reach = 0.003
        for place in withAlertPoint
        where abs(place.latitude - latitude) <= reach && abs(place.longitude - longitude) <= reach {
            if let lat = place.alertLatitude, let lon = place.alertLongitude { return (lat, lon) }
        }
        return (latitude, longitude)
    }

    /// Where the place is, e.g. "San Francisco, California, United States" or "Antarctica"
    var locationLine: String {
        [city, state, country].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
    }

    var cacheKey: String {
        "\(latitude),\(longitude)"
    }

    /// Saved name follows the specific-place-name convention used by search:
    /// "Golden Gate Bridge, San Francisco", or just the name when there's no nearby town.
    func toCity() -> City {
        let savedName: String
        if let city, !city.isEmpty, city != name {
            savedName = "\(name), \(city)"
        } else {
            savedName = name
        }
        return City(name: savedName, state: state, country: country, latitude: latitude, longitude: longitude)
    }
}
