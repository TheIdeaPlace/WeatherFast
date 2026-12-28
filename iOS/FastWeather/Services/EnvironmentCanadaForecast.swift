//
//  EnvironmentCanadaForecast.swift
//  Fast Weather
//
//  Environment Canada's detailed forecast, for a place in Canada. Its City Page Weather service
//  has one for each of about 840 places, so a city gets the nearest place's, named. Free, no key.
//
//  What its replies are like (read December 23, 2026):
//  - The text is metric only, and writes "minus 6" in words.
//  - A period is named by weekday ("Thursday night") with no times, so its end is worked out here.
//  - 21 of the places had stopped being updated two weeks before, and still said "Tonight". One
//    was Greater Sudbury, at the same spot as Sudbury, which was current. So old text is passed
//    over, however near the place is.
//  - The service is marked experimental, so a change in its replies has to read as a failed load.
//

import CoreLocation
import Foundation

enum EnvironmentCanadaForecast {

    /// Its licence asks for this wording, spelled this way.
    static let credit = "Contains information licenced under the Data Server End-use Licence of Environment and Climate Change Canada."
    static let licence = URL(string: "https://eccc-msc.github.io/open-data/licence/readme_en/")!

    /// How far to look for a place, in kilometers: close by first, because near a big city the
    /// wider search brings dozens of forecasts. Past the last one, it's another area's weather.
    static let searches: [Double] = [25, 100]

    /// The service issues new text several times a day. Older than this, it has stopped.
    static let oldest: TimeInterval = 24 * 60 * 60

    /// The replies don't say how long they're good for. The service updates about hourly.
    static let lifetime: TimeInterval = 15 * 60

    /// Only the parts used here: whole entries are ten times the size.
    private static let properties = [
        "identifier", "name.en", "forecastGroup.timestamp.en",
        "forecastGroup.forecasts.period.textForecastName.en",
        "forecastGroup.forecasts.period.value.en",
        "forecastGroup.forecasts.textSummary.en",
        "forecastGroup.forecasts.temperatures.textSummary.en",
        "forecastGroup.forecasts.windChill.textSummary.en"
    ].joined(separator: ",")

    /// The places in a box that holds everything within `reach` kilometers of a point.
    static func address(latitude: Double, longitude: Double, reach: Double) -> URL? {
        let tall = reach / 111
        // A degree of longitude narrows toward the pole. Alert, the northernmost place, is at 82.5.
        let wide = tall / max(cos((abs(latitude) + tall) * .pi / 180), 0.05)
        let box = [max(longitude - wide, -180), max(latitude - tall, -90),
                   min(longitude + wide, 180), min(latitude + tall, 90)]
            .map { "\(($0 * 1_000).rounded() / 1_000)" }
        var parts = URLComponents(string: "https://api.weather.gc.ca/collections/citypageweather-realtime/items")
        parts?.queryItems = [URLQueryItem(name: "f", value: "json"),
                             URLQueryItem(name: "limit", value: "500"),
                             URLQueryItem(name: "bbox", value: box.joined(separator: ",")),
                             URLQueryItem(name: "properties", value: properties)]
        return parts?.url
    }

    /// The nearest place's forecast that is still being updated, or nil if none is within `reach`.
    static func nearest(in data: Data, latitude: Double, longitude: Double, reach: Double,
                        timeZone: TimeZone, now: Date = Date()) throws -> WrittenForecast? {
        guard let reply = try? JSONDecoder().decode(Reply.self, from: data) else {
            throw WrittenForecastService.FetchError.unavailable
        }
        // A few places have an entry and no forecast. But when none of several has any text, or no
        // place with text can be named and dated, the service's replies have changed.
        let dates = ISO8601DateFormatter()
        let withText = reply.features.map(\.properties).filter { place in
            (place.forecastGroup?.forecasts ?? []).contains { $0.textSummary?.en != nil }
        }
        let isReadable = withText.isEmpty
            ? reply.features.count < 2
            : withText.contains { $0.name?.en != nil && $0.forecastGroup?.timestamp?.en.flatMap(dates.date(from:)) != nil }
        guard isReadable else { throw WrittenForecastService.FetchError.unavailable }
        let here = CLLocation(latitude: latitude, longitude: longitude)
        return reply.features
            .compactMap { place -> (place: Reply.Feature, kilometers: Double)? in
                guard let at = place.geometry?.coordinates, at.count >= 2 else { return nil }
                return (place, here.distance(from: CLLocation(latitude: at[1], longitude: at[0])) / 1_000)
            }
            .filter { $0.kilometers <= reach }
            .sorted { $0.kilometers < $1.kilometers }
            .lazy
            .compactMap { candidate -> WrittenForecast? in
                let entry = candidate.place.properties
                guard let name = entry.name?.en, let group = entry.forecastGroup,
                      let issued = group.timestamp?.en.flatMap(dates.date(from:)),
                      now.timeIntervalSince(issued) < oldest else { return nil }
                let forecast = WrittenForecast(
                    periods: periods(group.forecasts ?? [], issued: issued, timeZone: timeZone),
                    updated: issued, units: .si,
                    source: .environmentCanada(place: name, kilometers: candidate.kilometers))
                return forecast.periods(at: now).isEmpty ? nil : forecast
            }
            .first
    }

    // MARK: - Periods

    private static func periods(_ forecasts: [Reply.Forecast], issued: Date, timeZone: TimeZone) -> [WrittenForecast.Period] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        // Text issued after midnight can still start with the night before.
        var day = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: issued)) ?? issued
        return forecasts.enumerated().compactMap { index, forecast in
            let span = forecast.period?.value?.en.flatMap { self.span(of: $0, from: day, calendar: calendar) }
            if let span { day = span.day }
            let text = (forecast.textSummary?.en ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty, let name = forecast.period?.textForecastName?.en ?? forecast.period?.value?.en else { return nil }
            return WrittenForecast.Period(id: index, name: name, text: text, end: span?.end,
                                          fahrenheit: fahrenheit(temperature: forecast.temperatures?.textSummary?.en,
                                                                 windChill: forecast.windChill?.textSummary?.en))
        }
    }

    /// When "Thursday" or "Thursday night" is, counting from `start`: a day is over at 6 PM and a
    /// night at 6 AM, as in the National Weather Service's forecasts.
    static func span(of name: String, from start: Date, calendar: Calendar) -> (day: Date, end: Date)? {
        let words = name.lowercased().split(separator: " ")
        let weekdays = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"]
        guard let first = words.first, let weekday = weekdays.firstIndex(of: String(first)),
              let day = (0...6).lazy
                .compactMap({ calendar.date(byAdding: .day, value: $0, to: start) })
                .first(where: { calendar.component(.weekday, from: $0) == weekday + 1 }) else { return nil }
        let isNight = words.dropFirst().first == "night"
        guard let endDay = calendar.date(byAdding: .day, value: isNight ? 1 : 0, to: day),
              let end = calendar.date(bySettingHour: isNight ? 6 : 18, minute: 0, second: 0, of: endDay) else { return nil }
        return (day, end)
    }

    // MARK: - Fahrenheit

    /// The service's temperature and wind chill sentences with Fahrenheit numbers, for people who
    /// use Fahrenheit: "In Fahrenheit: low 21 with temperature rising to 37 by morning." The app
    /// shows it after the official text, which stays as it was written.
    static func fahrenheit(temperature: String?, windChill: String?) -> String? {
        // Wind chill comes with other advice, such as "Risk of frostbite."
        let chill = (windChill ?? "").components(separatedBy: ". ").filter { $0.hasPrefix("Wind chill") }
        let sentences = ([temperature ?? ""] + chill)
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ". ")) }
            .filter { !$0.isEmpty }
            .compactMap(converted)
        guard !sentences.isEmpty else { return nil }
        let joined = sentences.joined(separator: ". ")
        return "In Fahrenheit: \(joined.prefix(1).lowercased())\(joined.dropFirst())."
    }

    /// Every number in the sentence as Fahrenheit, or nil if one of them might not be a
    /// temperature ("north of Highway 7", "after 4 PM"), since a wrong number is worse than none.
    private static func converted(_ sentence: String) -> String? {
        let notATemperature = #"\b(?!High\b|Low\b)[A-Z][A-Za-z]* \d|\d ?(?:%|percent|km|cm|mm|kilomet|met(?:re|er)|minute|hour|degree|[AaPp]\.?[Mm]\b)|\d[.,:]\d"#
        guard sentence.range(of: notATemperature, options: .regularExpression) == nil,
              let numbers = try? NSRegularExpression(pattern: #"\b(?:(minus|plus) )?(\d+|zero)\b"#) else { return nil }
        let result = NSMutableString(string: sentence)
        let matches = numbers.matches(in: sentence, range: NSRange(location: 0, length: result.length))
        guard !matches.isEmpty else { return nil }
        // From the end, so the places of the earlier ones stay right.
        for match in matches.reversed() {
            let sign = match.range(at: 1)
            let celsius = Double(result.substring(with: match.range(at: 2))) ?? 0
            let isMinus = sign.location != NSNotFound && result.substring(with: sign) == "minus"
            let value = Int(TemperatureUnit.fahrenheit.convert(isMinus ? -celsius : celsius).rounded())
            result.replaceCharacters(in: match.range, with: value < 0 ? "minus \(-value)" : "\(value)")
        }
        return result as String
    }

    // MARK: - The reply

    private struct Reply: Decodable {
        struct Text: Decodable { let en: String? }
        struct Summary: Decodable { let textSummary: Text? }
        struct Period: Decodable {
            let textForecastName: Text?
            let value: Text?
        }
        struct Forecast: Decodable {
            let period: Period?
            let textSummary: Text?
            let temperatures: Summary?
            let windChill: Summary?
        }
        struct Group: Decodable {
            let timestamp: Text?
            let forecasts: [Forecast]?
        }
        struct Properties: Decodable {
            let name: Text?
            let forecastGroup: Group?
        }
        struct Geometry: Decodable { let coordinates: [Double] }
        struct Feature: Decodable {
            let geometry: Geometry?
            let properties: Properties
        }
        let features: [Feature]
    }
}
