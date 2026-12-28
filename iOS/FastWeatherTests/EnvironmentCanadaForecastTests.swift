//
//  EnvironmentCanadaForecastTests.swift
//  FastWeatherTests
//
//  Detailed Forecast for Canadian cities: which place's text a city gets, when a period is over,
//  and the Fahrenheit the app adds. The texts are Environment Canada's own from December 23,
//  2026. Nothing here uses the network.
//

import XCTest
@testable import WeatherFast

private func date(_ iso: String) -> Date { ISO8601DateFormatter().date(from: iso)! }

private let eastern = TimeZone(identifier: "America/Toronto")!
/// 9:15 PM on Wednesday in Toronto
private let evening = date("2026-12-24T02:15:00Z")

/// One place, as the service sends it.
private func place(_ name: String, _ latitude: Double, _ longitude: Double,
                   issued: String = "2026-12-23T22:50:00Z", periods: [[String]]? = nil) -> String {
    let forecasts = (periods ?? [
        ["Tonight", "Wednesday night",
         "Rain. Risk of a thunderstorm overnight. Fog patches dissipating near midnight. Amount 20 to 30 mm. Wind southeast 20 km/h gusting to 40. Low 9.",
         "Low 9."],
        ["Thursday", "Thursday",
         "Periods of rain ending in the morning then a mix of sun and cloud. Wind southwest 40 km/h gusting to 60. Temperature falling to minus 1 in the afternoon. UV index 1 or low.",
         "Temperature falling to minus 1 in the afternoon."]
    ]).map { period in
        """
        {"period": {"textForecastName": {"en": "\(period[0])"}, "value": {"en": "\(period[1])"}}, \
        "textSummary": {"en": "\(period[2])"}, "temperatures": {"textSummary": {"en": "\(period[3])"}}}
        """
    }.joined(separator: ",")
    return """
        {"id": "x", "type": "Feature", "geometry": {"type": "Point", "coordinates": [\(longitude), \(latitude)]}, \
        "properties": {"name": {"en": "\(name)"}, "forecastGroup": {"timestamp": {"en": "\(issued)"}, "forecasts": [\(forecasts)]}}}
        """
}

private func reply(_ places: String...) -> String {
    #"{"type": "FeatureCollection", "features": ["# + places.joined(separator: ",") + "]}"
}

private let withoutForecast = """
    {"id": "nu-22", "type": "Feature", "geometry": {"type": "Point", "coordinates": [-62.37, 82.5]}, \
    "properties": {"name": {"en": "Alert"}, "forecastGroup": {}}}
    """

private func nearest(_ reply: String, _ latitude: Double = 43.6534817, _ longitude: Double = -79.3839347,
                     reach: Double = 25, now: Date = evening) throws -> WrittenForecast? {
    try EnvironmentCanadaForecast.nearest(in: Data(reply.utf8), latitude: latitude, longitude: longitude,
                                          reach: reach, timeZone: eastern, now: now)
}

// MARK: - Which place, and its text

final class EnvironmentCanadaPlaceTests: XCTestCase {

    func testNearestPlaceIsUsedAndNamedWithItsOwnWords() throws {
        let forecast = try XCTUnwrap(nearest(reply(place("Markham", 43.88, -79.26), place("Toronto", 43.65, -79.38))))

        guard case .environmentCanada("Toronto", let kilometers) = forecast.source else { return XCTFail("\(forecast.source)") }
        XCTAssertLessThan(kilometers, 1)
        XCTAssertEqual(forecast.updated, date("2026-12-23T22:50:00Z"))
        XCTAssertEqual(forecast.units, .si)
        XCTAssertEqual(forecast.periods.map(\.name), ["Tonight", "Thursday"])
        XCTAssertEqual(forecast.periods[0].text,
                       "Rain. Risk of a thunderstorm overnight. Fog patches dissipating near midnight. Amount 20 to 30 mm. Wind southeast 20 km/h gusting to 40. Low 9.")
    }

    // On December 23, "Greater Sudbury" was two weeks old and still said "Tonight". "Sudbury", at
    // the same spot, was current.
    func testTextThatStoppedBeingUpdatedIsPassedOver() throws {
        let old = place("Greater Sudbury", 46.49, -81, issued: "2026-12-09T18:00:00Z")
        let both = try nearest(reply(old, place("Sudbury", 46.49, -81)), 46.49, -81)
        XCTAssertEqual(both?.source, .environmentCanada(place: "Sudbury", kilometers: 0))
        XCTAssertNil(try nearest(reply(old), 46.49, -81))

        // A day old has stopped too, though some of its days are still to come.
        XCTAssertNotNil(try nearest(reply(place("Toronto", 43.65, -79.38, issued: "2026-12-23T03:00:00Z"))))
        XCTAssertNil(try nearest(reply(place("Toronto", 43.65, -79.38, issued: "2026-12-23T02:00:00Z"))))
    }

    func testPlacesOutOfReachOrWithoutAForecastDontCount() throws {
        XCTAssertNil(try nearest(reply(place("Barrie", 44.38, -79.7))), "85 km away")
        XCTAssertNotNil(try nearest(reply(place("Barrie", 44.38, -79.7)), reach: 100))
        XCTAssertNil(try nearest(reply()))
        XCTAssertNil(try nearest(reply(withoutForecast), 82.5, -62.35))
    }

    // The service is experimental. If its replies change, that's a failed load, not "none here".
    func testChangedRepliesThrow() {
        let renamed = reply(place("Toronto", 43.65, -79.38), place("Markham", 43.88, -79.26))
            .replacingOccurrences(of: "textSummary", with: "summary")
        let undated = reply(place("Toronto", 43.65, -79.38, issued: "December 23"))
        for changed in ["", "{}", #"{"code": "InvalidParameterValue"}"#, renamed, undated] {
            XCTAssertThrowsError(try nearest(changed))
        }
    }

    // The box has to hold everything within reach, also far north, where a degree of longitude is short.
    func testSearchBoxHoldsEverythingWithinReach() throws {
        for (latitude, longitude) in [(43.65, -79.38), (82.5, -62.35)] {
            let url = try XCTUnwrap(EnvironmentCanadaForecast.address(latitude: latitude, longitude: longitude, reach: 100))
            let items = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
            let box = try XCTUnwrap(items.first { $0.name == "bbox" }?.value).split(separator: ",").compactMap { Double($0) }
            XCTAssertEqual(box.count, 4)
            let tall = 100 / 111.2, wide = tall / cos(latitude * .pi / 180)
            XCTAssertLessThanOrEqual(box[0], longitude - wide)
            XCTAssertLessThanOrEqual(box[1], latitude - tall)
            XCTAssertGreaterThanOrEqual(box[2], longitude + wide)
            XCTAssertGreaterThanOrEqual(box[3], latitude + tall)
        }
    }
}

// MARK: - When a period is over

final class EnvironmentCanadaPeriodTests: XCTestCase {

    private func names(at now: String, issued: String = "2026-12-23T22:50:00Z") throws -> [String]? {
        let now = date(now)
        return try nearest(reply(place("Toronto", 43.65, -79.38, issued: issued)), now: now)?.periods(at: now).map(\.name)
    }

    func testNightsEndAtSixAndDaysAtSixInTheCitysTime() throws {
        XCTAssertEqual(try names(at: "2026-12-24T10:59:00Z"), ["Tonight", "Thursday"], "5:59 AM")
        XCTAssertEqual(try names(at: "2026-12-24T11:00:00Z"), ["Thursday"], "6 AM")
        XCTAssertEqual(try names(at: "2026-12-24T22:49:00Z"), ["Thursday"], "5:49 PM")
        XCTAssertNil(try names(at: "2026-12-24T23:00:00Z", issued: "2026-12-24T00:00:00Z"), "6 PM, and nothing is left")
    }

    // Issued at 1:30 AM on Thursday, "Wednesday night" is the night still going, not next week's.
    func testTextIssuedAfterMidnightStartsWithTheNightBefore() throws {
        XCTAssertEqual(try names(at: "2026-12-24T07:00:00Z", issued: "2026-12-24T06:30:00Z"), ["Tonight", "Thursday"])
        XCTAssertEqual(try names(at: "2026-12-24T11:30:00Z", issued: "2026-12-24T06:30:00Z"), ["Thursday"])
    }

    func testSpanReadsWeekdaysOnly() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = eastern
        let wednesday = calendar.startOfDay(for: evening)
        XCTAssertEqual(EnvironmentCanadaForecast.span(of: "Tuesday", from: wednesday, calendar: calendar)?.end,
                       date("2026-12-29T23:00:00Z"))
        XCTAssertNil(EnvironmentCanadaForecast.span(of: "Tonight", from: wednesday, calendar: calendar))
    }
}

// MARK: - Fahrenheit, and what VoiceOver gets

final class EnvironmentCanadaUnitsTests: XCTestCase {

    func testFahrenheitFollowsTheServicesWording() {
        func added(_ temperature: String?, _ windChill: String? = nil) -> String? {
            EnvironmentCanadaForecast.fahrenheit(temperature: temperature, windChill: windChill)
        }
        XCTAssertEqual(added("Low 9."), "In Fahrenheit: low 48.")
        XCTAssertEqual(added("High zero."), "In Fahrenheit: high 32.")
        XCTAssertEqual(added("High plus 1."), "In Fahrenheit: high 34.")
        XCTAssertEqual(added("Temperature steady near minus 5."), "In Fahrenheit: temperature steady near 23.")
        XCTAssertEqual(added("High 8 with temperature falling to minus 2 in the afternoon."),
                       "In Fahrenheit: high 46 with temperature falling to 28 in the afternoon.")
        XCTAssertEqual(added("Low minus 6 except minus 12 near the Trans-Canada Highway."),
                       "In Fahrenheit: low 21 except 10 near the Trans-Canada Highway.")
        XCTAssertEqual(added("Low minus 23.", "Wind chill minus 23 this evening and minus 30 overnight. Risk of frostbite."),
                       "In Fahrenheit: low minus 9. Wind chill minus 9 this evening and minus 22 overnight.")
        XCTAssertNil(added(nil))
        XCTAssertNil(added("Temperature falling."))
    }

    // No Fahrenheit is better than a road number or a time turned into a temperature.
    func testNumbersThatArentTemperaturesGetNoFahrenheit() {
        for sentence in ["High 12 except 8 north of Highway 7.", "Temperature falling to 3 after 4 PM.",
                         "Temperature falling to 3 after 4 p.m.", "High 5 within 10 km of the lake."] {
            XCTAssertNil(EnvironmentCanadaForecast.fahrenheit(temperature: sentence, windChill: nil), sentence)
        }
    }

    // The official words are the same for everyone. Fahrenheit comes after them, in the same stop.
    func testSpokenPeriod() throws {
        let thursday = try XCTUnwrap(nearest(reply(place("Toronto", 43.65, -79.38)))).periods[1]
        let words = "Thursday. Periods of rain ending in the morning then a mix of sun and cloud. Wind southwest 40 km/h gusting to 60. Temperature falling to minus 1 in the afternoon. UV index 1 or low."
        XCTAssertEqual(thursday.spoken(for: .si), words)
        XCTAssertEqual(thursday.spoken(for: .us), words + " In Fahrenheit: temperature falling to 30 in the afternoon.")
    }

    func testSourceLineNamesThePlaceTheUnitAndTheUpdateTime() throws {
        let english = Locale(identifier: "en_US")
        func line(_ reply: String, for units: WrittenForecast.Units, _ distance: DistanceUnit, reach: Double = 25) throws -> String {
            try XCTUnwrap(nearest(reply, reach: reach))
                .sourceLine(for: units, distance: distance, now: evening, timeZone: eastern, locale: english)
                .replacingOccurrences(of: "\u{202F}", with: " ")
        }
        XCTAssertEqual(try line(reply(place("Toronto", 43.65, -79.38)), for: .si, .kilometers),
                       "Environment Canada, for Toronto. Temperatures in Celsius, updated 5:50 PM.")
        XCTAssertEqual(try line(reply(place("Barrie", 44.38, -79.7)), for: .us, .miles, reach: 100),
                       "Environment Canada, for Barrie, 53 miles away. Temperatures in Celsius, updated 5:50 PM. Fahrenheit added by WeatherFast.")
    }

    // A unit change shows the same text, so nothing has to load again. U.S. text comes in both.
    func testCanadianTextSuitsEitherUnit() throws {
        let canadian = try XCTUnwrap(nearest(reply(place("Toronto", 43.65, -79.38))))
        XCTAssertTrue(canadian.suits(.us) && canadian.suits(.si))
        let american = WrittenForecast(periods: canadian.periods, updated: nil, units: .si)
        XCTAssertFalse(american.suits(.us))
    }
}

// MARK: - The requests

@MainActor
final class EnvironmentCanadaRequestTests: XCTestCase {

    private let toronto = City(name: "Toronto", state: "Ontario", country: "Canada", latitude: 43.6534817, longitude: -79.3839347)
    private var asked: [URLRequest] = []

    override func tearDown() {
        StubURLProtocol.handler = nil
        super.tearDown()
    }

    /// Answers each request in turn with the next status and body.
    private func service(_ answers: (Int, String)...) -> WrittenForecastService {
        asked = []
        StubURLProtocol.handler = { [weak self] request in
            var answer = (500, "")
            DispatchQueue.main.sync {
                guard let self else { return }
                if self.asked.count < answers.count { answer = answers[self.asked.count] }
                self.asked.append(request)
            }
            return (HTTPURLResponse(url: request.url!, statusCode: answer.0, httpVersion: nil, headerFields: nil)!, Data(answer.1.utf8))
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubURLProtocol.self]
        return WrittenForecastService(session: URLSession(configuration: configuration), retryDelay: 0)
    }

    /// Issued an hour ago with days that aren't over, whatever day the tests run.
    private func current(_ name: String, _ latitude: Double, _ longitude: Double) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = eastern
        let weekdays = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
        let tomorrow = weekdays[calendar.component(.weekday, from: Date().addingTimeInterval(24 * 60 * 60)) - 1]
        return place(name, latitude, longitude,
                     issued: ISO8601DateFormatter().string(from: Date().addingTimeInterval(-60 * 60)),
                     periods: [[tomorrow, tomorrow, "Sunny. High minus 3.", "High minus 3."]])
    }

    func testOneRequestThenKeptForEitherUnit() async throws {
        let forecasts = service((200, reply(current("Toronto", 43.65, -79.38))))
        let first = try await forecasts.forecast(for: toronto, units: .us, timeZone: eastern)
        let second = try await forecasts.forecast(for: toronto, units: .si, timeZone: eastern)

        XCTAssertEqual(first, second)
        XCTAssertEqual(asked.count, 1)
        let request = try XCTUnwrap(asked.first)
        XCTAssertEqual(request.url?.host, "api.weather.gc.ca")
        XCTAssertEqual(request.url?.path, "/collections/citypageweather-realtime/items")
        XCTAssertEqual(request.value(forHTTPHeaderField: "User-Agent"), "WeatherFast/1.0 iOS")
        XCTAssertEqual(request.cachePolicy, .useProtocolCachePolicy, "The service asks apps not to send no-cache")
    }

    func testLooksFurtherWhenNothingIsCloseBy() async throws {
        let forecasts = service((200, reply()), (200, reply(current("Barrie", 44.38, -79.7))))
        let forecast = try await forecasts.forecast(for: toronto, units: .si, timeZone: eastern)
        XCTAssertEqual(asked.count, 2)
        guard case .environmentCanada("Barrie", _) = forecast.source else { return XCTFail("\(forecast.source)") }
    }

    func testNoneNearbyIsNotCoveredAndATroubledServiceIsAFailedLoad() async {
        await assertFails(service((200, reply()), (200, reply())), .notCovered)
        await assertFails(service((404, "")), .unavailable)
        await assertFails(service((400, #"{"code": "InvalidParameterValue"}"#)), .unavailable)
        await assertFails(service((503, ""), (503, "")), .unavailable)
    }

    private func assertFails(_ forecasts: WrittenForecastService, _ expected: WrittenForecastService.FetchError,
                             line: UInt = #line) async {
        do {
            _ = try await forecasts.forecast(for: toronto, units: .us, timeZone: eastern)
            XCTFail("Expected \(expected)", line: line)
        } catch {
            XCTAssertEqual(error as? WrittenForecastService.FetchError, expected, line: line)
        }
    }
}
