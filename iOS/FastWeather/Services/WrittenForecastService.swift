//
//  WrittenForecastService.swift
//  Fast Weather
//
//  The National Weather Service's own forecast in sentences, for a U.S. place: one
//  paragraph for each day and each night, about seven days ahead. Free, no key.
//
//  Two requests: /points/<lat>,<lon> says which forecast area a place is in (kept for a
//  day), and that area's forecast has the text (kept as long as the reply says it's good
//  for, usually an hour). Asked for only when someone opens a city.
//

import Foundation

struct WrittenForecast: Equatable {
    /// The service writes its text in U.S. or metric units, and says "low around 46" without
    /// naming one, so the units have to be told alongside the text.
    enum Units: String {
        case us, si

        init(_ unit: TemperatureUnit) { self = unit == .fahrenheit ? .us : .si }

        var temperatureName: String { self == .us ? "Fahrenheit" : "Celsius" }
    }

    /// One day or night, such as "Tonight" or "Christmas Day".
    struct Period: Identifiable, Equatable {
        let id: Int
        let name: String
        let text: String
        let end: Date?

        /// What VoiceOver says for the whole period, in one stop.
        var spoken: String { "\(name). \(WrittenForecast.spoken(text))" }
    }

    let periods: [Period]
    let updated: Date?
    let units: Units

    /// The periods that aren't over yet.
    func periods(at now: Date) -> [Period] {
        periods.filter { period in period.end.map { $0 > now } ?? true }
    }

    /// Says once what the text doesn't: whose words these are, the unit, and how fresh they are.
    func sourceLine(now: Date = Date(), timeZone: TimeZone = .current, locale: Locale = .current) -> String {
        var line = "National Weather Service. Temperatures in \(units.temperatureName)"
        if let updated {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = timeZone
            let formatter = DateFormatter()
            formatter.locale = locale
            formatter.timeZone = timeZone
            formatter.dateStyle = calendar.isDate(updated, inSameDayAs: now) ? .none : .medium
            formatter.timeStyle = .short
            line += ", updated \(formatter.string(from: updated))"
        }
        return line + "."
    }

    /// The text as VoiceOver should get it. The screen shows the service's own words; only two
    /// things that can be misheard change here. Metric text writes "low around -6", where the
    /// sign can go unsaid, and "2,5 cm".
    static func spoken(_ text: String) -> String {
        text
            .replacingOccurrences(of: #"(?<![\w-])-(?=\d)"#, with: "minus ", options: .regularExpression)
            .replacingOccurrences(of: #"(?<=\d),(?=\d{1,2}(?!\d))"#, with: ".", options: .regularExpression)
    }
}

@MainActor
final class WrittenForecastService {
    static let shared = WrittenForecastService()

    enum FetchError: Error {
        /// The service has no written forecast for this place, such as open water.
        case notCovered
        /// Something went wrong, so whether there is a forecast isn't known.
        case unavailable
    }

    /// Where the service writes these forecasts. Shorter than the list for its alerts: it has
    /// none for American Samoa, and its server fails for Palau, Micronesia and the Marshall
    /// Islands (asked December 22, 2026).
    private static let countries: Set<String> = [
        "United States", "Puerto Rico", "United States Virgin Islands", "U.S. Virgin Islands",
        "Guam", "Northern Mariana Islands"
    ]

    static func covers(_ city: City) -> Bool { countries.contains(city.country) }

    private let session: URLSession
    private let retryDelay: UInt64

    /// "lat,lon" -> the address of its forecast. Areas are redrawn now and then, so not for good.
    private let areas = TTLCache<String, URL>(ttl: 24 * 60 * 60)
    private var forecasts: [URL: (forecast: WrittenForecast, expires: Date)] = [:]

    init(session: URLSession = .shared, retryDelay: UInt64 = 1_000_000_000) {
        self.session = session
        self.retryDelay = retryDelay
    }

    func forecast(for city: City, units: WrittenForecast.Units) async throws -> WrittenForecast {
        let point = Self.point(for: city)
        if let area = areas.value(for: point) {
            // A remembered area that's gone has been redrawn, so look it up again.
            do { return try await forecast(at: area, units: units) } catch FetchError.notCovered {}
        }
        let found = try await area(at: point)
        areas.set(found, for: point)
        return try await forecast(at: found, units: units)
    }

    /// The point to ask about: land beside a bridge or beach pinned over water, since the
    /// service has no written forecast for water. It works in four decimals at most.
    static func point(for city: City) -> String {
        let place = WorldPlace.alertCoordinate(latitude: city.latitude, longitude: city.longitude)
        return [place.latitude, place.longitude]
            .map { "\(($0 * 10_000).rounded() / 10_000)" }
            .joined(separator: ",")
    }

    private func area(at point: String) async throws -> URL {
        struct Reply: Decodable {
            struct Properties: Decodable { let forecast: String? }
            let properties: Properties
        }
        guard let url = URL(string: "https://api.weather.gov/points/\(point)") else { throw FetchError.unavailable }
        let (data, _) = try await get(url)
        guard let reply = try? JSONDecoder().decode(Reply.self, from: data) else { throw FetchError.unavailable }
        // American Samoa has an entry with no forecast in it.
        guard let address = reply.properties.forecast else { throw FetchError.notCovered }
        guard let area = URL(string: address), area.scheme == "https", area.host == "api.weather.gov" else {
            throw FetchError.unavailable
        }
        return area
    }

    private func forecast(at area: URL, units: WrittenForecast.Units) async throws -> WrittenForecast {
        let url = area.appending(queryItems: [URLQueryItem(name: "units", value: units.rawValue)])
        if let kept = forecasts[url], kept.expires > Date() { return kept.forecast }
        let (data, response) = try await get(url)
        let forecast = try Self.parse(data)
        forecasts = forecasts.filter { $0.value.expires > Date() }
        forecasts[url] = (forecast, Date().addingTimeInterval(Self.lifetime(of: response)))
        return forecast
    }

    /// How long a reply says it's good for: at most an hour, and a few minutes if it doesn't say.
    static func lifetime(of response: HTTPURLResponse) -> TimeInterval {
        let directives = (response.value(forHTTPHeaderField: "Cache-Control") ?? "")
            .split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        guard let maxAge = directives.first(where: { $0.hasPrefix("max-age=") }),
              let seconds = TimeInterval(maxAge.dropFirst("max-age=".count)) else { return 5 * 60 }
        return min(max(seconds, 0), 60 * 60)
    }

    static func parse(_ data: Data) throws -> WrittenForecast {
        struct Reply: Decodable {
            struct Period: Decodable {
                let number: Int
                let name: String
                let endTime: String?
                let detailedForecast: String?
            }
            struct Properties: Decodable {
                let units: String
                let updateTime: String?
                let periods: [Period]
            }
            let properties: Properties
        }
        guard let reply = try? JSONDecoder().decode(Reply.self, from: data),
              // The reply's own word, never the units asked for: a mislabeled 46 is a wrong forecast.
              let units = WrittenForecast.Units(rawValue: reply.properties.units) else {
            throw FetchError.unavailable
        }
        let dates = ISO8601DateFormatter()
        let periods = reply.properties.periods.compactMap { period -> WrittenForecast.Period? in
            let text = (period.detailedForecast ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return nil }
            return WrittenForecast.Period(id: period.number, name: period.name, text: text,
                                          end: period.endTime.flatMap(dates.date(from:)))
        }
        guard !periods.isEmpty else { throw FetchError.unavailable }
        return WrittenForecast(periods: periods,
                               updated: reply.properties.updateTime.flatMap(dates.date(from:)),
                               units: units)
    }

    /// One request, tried once more when the service has a server error, which it often gets over
    /// in a moment. A 404 is its answer for a place it has no forecast for.
    private func get(_ url: URL) async throws -> (Data, HTTPURLResponse) {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.setValue("WeatherFast/1.0 iOS", forHTTPHeaderField: "User-Agent")
        for attempt in 0...1 {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { break }
            switch http.statusCode {
            case 200: return (data, http)
            case 404: throw FetchError.notCovered
            case 500...599 where attempt == 0: try await Task.sleep(nanoseconds: retryDelay)
            default:
                AppLogger.network.error("Written forecast status \(http.statusCode, privacy: .public)")
                throw FetchError.unavailable
            }
        }
        throw FetchError.unavailable
    }
}
