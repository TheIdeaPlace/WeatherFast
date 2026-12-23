//
//  WrittenForecastTests.swift
//  FastWeatherTests
//
//  The Written Forecast section: what it asks the National Weather Service for, what it makes of
//  the answers, and what VoiceOver gets. The replies are the service's own from December 22, 2026,
//  cut down to a few periods. Nothing here uses the network.
//

import XCTest
@testable import WeatherFast

private enum Reply {
    static let points = """
        {"properties": {"gridId": "MKX", "gridX": 89, "gridY": 61, \
        "forecast": "https://api.weather.gov/gridpoints/MKX/89,61/forecast"}}
        """

    static let pointsWithoutForecast = #"{"properties": {"forecast": null, "timeZone": "Pacific/Pago_Pago"}}"#

    static let notFound = #"{"title": "Not Found", "status": 404}"#

    static let us = """
        {"properties": {"units": "us", "updateTime": "2026-12-23T03:34:46+00:00", "periods": [
        {"number": 1, "name": "Tonight", "startTime": "2026-12-22T21:00:00-06:00", "endTime": "2026-12-23T06:00:00-06:00",
         "detailedForecast": "Rain before 4am, then rain likely and patchy fog. Cloudy, with a low around 46. South wind around 15 mph. Chance of precipitation is 80%. New rainfall amounts between a tenth and quarter of an inch possible."},
        {"number": 7, "name": "Saturday", "startTime": "2026-12-26T06:00:00-06:00", "endTime": "2026-12-26T18:00:00-06:00",
         "detailedForecast": "Partly sunny, with a high near 39. West wind around 10 mph."},
        {"number": 8, "name": "Saturday Night", "startTime": "2026-12-26T18:00:00-06:00", "endTime": "2026-12-27T06:00:00-06:00",
         "detailedForecast": "Partly cloudy, with a low around 26."},
        {"number": 9, "name": "Sunday", "startTime": "2026-12-27T06:00:00-06:00", "endTime": "2026-12-27T18:00:00-06:00",
         "detailedForecast": "  "}
        ]}}
        """

    /// Anchorage, in metric units
    static let si = """
        {"properties": {"units": "si", "updateTime": "2026-12-22T22:28:10+00:00", "periods": [
        {"number": 1, "name": "Tonight", "endTime": "2026-12-23T06:00:00-09:00",
         "detailedForecast": "Snow. Mostly cloudy, with a low around -6. North wind 10 to 15 km/h. Chance of precipitation is 80%. New snow accumulation of around 2,5 cm possible."}
        ]}}
        """
}

private func date(_ iso: String) -> Date { ISO8601DateFormatter().date(from: iso)! }

// MARK: - The text

final class WrittenForecastTextTests: XCTestCase {

    @MainActor
    func testPeriodsKeepTheServicesWords() throws {
        let forecast = try WrittenForecastService.parse(Data(Reply.us.utf8))

        XCTAssertEqual(forecast.units, .us)
        XCTAssertEqual(forecast.updated, date("2026-12-23T03:34:46Z"))
        XCTAssertEqual(forecast.periods.map(\.name), ["Tonight", "Saturday", "Saturday Night"],
                       "A period with no text has nothing to read, so it's left out")
        XCTAssertEqual(forecast.periods[1].text, "Partly sunny, with a high near 39. West wind around 10 mph.")
        XCTAssertEqual(forecast.periods[1].spoken,
                       "Saturday. Partly sunny, with a high near 39. West wind around 10 mph.")
    }

    // A reply that can't be read, has no periods or doesn't name its units is a failed load.
    @MainActor
    func testUnreadableRepliesThrow() {
        for reply in ["", "{}", #"{"properties": {"units": "us", "periods": []}}"#,
                      Reply.us.replacingOccurrences(of: #""units": "us""#, with: #""units": "kelvin""#)] {
            XCTAssertThrowsError(try WrittenForecastService.parse(Data(reply.utf8)))
        }
    }

    func testPeriodsThatAreOverAreLeftOut() async throws {
        let forecast = try await WrittenForecastService.parse(Data(Reply.us.utf8))
        XCTAssertEqual(forecast.periods(at: date("2026-12-23T11:59:59Z")).first?.name, "Tonight")
        XCTAssertEqual(forecast.periods(at: date("2026-12-23T12:00:00Z")).first?.name, "Saturday")
    }

    func testSpokenTextSaysMinusAndDecimals() {
        XCTAssertEqual(
            WrittenForecast.spoken("Low around -6. Wind chill values between -12 and -9. Around 2,5 cm possible."),
            "Low around minus 6. Wind chill values between minus 12 and minus 9. Around 2.5 cm possible.")
        // Words, ranges and thousands stay as they are.
        let same = "North-northwest wind 10-15 mph above 1,200 feet. Low around 46."
        XCTAssertEqual(WrittenForecast.spoken(same), same)
    }

    func testSourceLineNamesTheUnitAndTheUpdateTime() async throws {
        let chicago = TimeZone(identifier: "America/Chicago")!
        let english = Locale(identifier: "en_US")
        // The system puts a narrow no-break space before "PM".
        func line(_ reply: String, now: String) async throws -> String {
            try await WrittenForecastService.parse(Data(reply.utf8))
                .sourceLine(now: date(now), timeZone: chicago, locale: english)
                .replacingOccurrences(of: "\u{202F}", with: " ")
        }

        let sameDay = try await line(Reply.us, now: "2026-12-23T04:00:00Z")
        XCTAssertEqual(sameDay, "National Weather Service. Temperatures in Fahrenheit, updated 9:34 PM.")

        let dayBefore = try await line(Reply.si, now: "2026-12-23T12:00:00Z")
        XCTAssertTrue(dayBefore.hasPrefix("National Weather Service. Temperatures in Celsius, updated Dec 22, 2026"), dayBefore)
        XCTAssertTrue(dayBefore.hasSuffix("4:28 PM."), dayBefore)
    }
}

// MARK: - The requests

@MainActor
final class WrittenForecastServiceTests: XCTestCase {

    private let milwaukee = City(name: "Milwaukee", state: "Wisconsin", country: "United States",
                                 latitude: 43.0349931, longitude: -87.922497)
    private var asked: [URLRequest] = []

    override func tearDown() {
        StubURLProtocol.handler = nil
        super.tearDown()
    }

    /// Answers each address by the first key it contains, with a status, headers and a body.
    private func service(_ answers: [(match: String, status: Int, cache: String?, body: String)]) -> WrittenForecastService {
        asked = []
        StubURLProtocol.handler = { [weak self] request in
            DispatchQueue.main.sync { _ = self?.asked.append(request) }
            let address = request.url!.absoluteString
            guard let answer = answers.first(where: { address.contains($0.match) }) else { throw URLError(.badURL) }
            return (HTTPURLResponse(url: request.url!, statusCode: answer.status, httpVersion: nil,
                                    headerFields: answer.cache.map { ["Cache-Control": $0] })!, Data(answer.body.utf8))
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubURLProtocol.self]
        return WrittenForecastService(session: URLSession(configuration: configuration), retryDelay: 0)
    }

    private var addresses: [String] { asked.map { $0.url!.absoluteString } }

    func testAsksForTheAreaThenItsForecastInTheUnitsWanted() async throws {
        let forecasts = service([("/points/", 200, nil, Reply.points), ("/forecast", 200, nil, Reply.si)])
        let forecast = try await forecasts.forecast(for: milwaukee, units: .si)

        XCTAssertEqual(addresses, ["https://api.weather.gov/points/43.035,-87.9225",
                                   "https://api.weather.gov/gridpoints/MKX/89,61/forecast?units=si"])
        XCTAssertTrue(asked.allSatisfy { $0.value(forHTTPHeaderField: "User-Agent") == "WeatherFast/1.0 iOS" },
                      "The service refuses requests that don't say who's asking")
        XCTAssertEqual(forecast.units, .si)
    }

    // Opening a city again within the reply's lifetime asks for nothing. Other units ask for the
    // text only, since the area is known.
    func testKeepsTheReplyAsLongAsItSays() async throws {
        let forecasts = service([("/points/", 200, nil, Reply.points),
                               ("units=si", 200, "public, max-age=3600", Reply.si),
                               ("/forecast", 200, "public, max-age=3600, s-maxage=3600", Reply.us)])
        _ = try await forecasts.forecast(for: milwaukee, units: .us)
        _ = try await forecasts.forecast(for: milwaukee, units: .us)
        XCTAssertEqual(asked.count, 2)
        _ = try await forecasts.forecast(for: milwaukee, units: .si)
        XCTAssertEqual(asked.count, 3)
    }

    func testAsksAgainOnceTheReplyIsOutOfDate() async throws {
        let forecasts = service([("/points/", 200, nil, Reply.points), ("/forecast", 200, "max-age=0", Reply.us)])
        _ = try await forecasts.forecast(for: milwaukee, units: .us)
        _ = try await forecasts.forecast(for: milwaukee, units: .us)
        XCTAssertEqual(asked.count, 3, "The area once, the forecast twice")
    }

    func testLifetime() {
        func lifetime(_ value: String?) -> TimeInterval {
            WrittenForecastService.lifetime(of: HTTPURLResponse(
                url: URL(string: "https://api.weather.gov")!, statusCode: 200, httpVersion: nil,
                headerFields: value.map { ["Cache-Control": $0] })!)
        }
        XCTAssertEqual(lifetime("public, max-age=1200, s-maxage=3600"), 1200)
        XCTAssertEqual(lifetime("max-age=86400"), 3600)
        XCTAssertEqual(lifetime(nil), 300)
        XCTAssertEqual(lifetime("no-cache"), 300)
    }

    // Water gets a 404 for its forecast, and American Samoa an entry without one.
    func testPlacesWithNoForecastAreNotCovered() async {
        for answers in [[("/points/", 200, nil, Reply.points), ("/forecast", 404, nil, Reply.notFound)],
                        [("/points/", 200, nil, Reply.pointsWithoutForecast)],
                        [("/points/", 404, nil, Reply.notFound)]] as [[(String, Int, String?, String)]] {
            let forecasts = service(answers.map { (match: $0.0, status: $0.1, cache: $0.2, body: $0.3) })
            do {
                _ = try await forecasts.forecast(for: milwaukee, units: .us)
                XCTFail("Expected notCovered")
            } catch {
                XCTAssertEqual(error as? WrittenForecastService.FetchError, .notCovered)
            }
        }
    }

    // A server error is a failed load that can be tried again, never "no forecast here".
    func testServerErrorsAreTriedOnceMoreThenFail() async {
        let forecasts = service([("/points/", 503, nil, "")])
        do {
            _ = try await forecasts.forecast(for: milwaukee, units: .us)
            XCTFail("Expected a failure")
        } catch {
            XCTAssertEqual(error as? WrittenForecastService.FetchError, .unavailable)
        }
        XCTAssertEqual(asked.count, 2)
    }

    // An area that has been redrawn since it was looked up is looked up again.
    func testLooksUpARedrawnAreaAgain() async throws {
        let first = service([("/points/", 200, nil, Reply.points), ("/forecast", 200, "max-age=0", Reply.us)])
        _ = try await first.forecast(for: milwaukee, units: .us)

        StubURLProtocol.handler = { request in
            let address = request.url!.absoluteString
            let moved = Reply.points.replacingOccurrences(of: "89,61", with: "90,62")
            let (status, body) = address.contains("/points/") ? (200, moved)
                : address.contains("90,62") ? (200, Reply.us) : (404, Reply.notFound)
            return (HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!, Data(body.utf8))
        }
        let forecast = try await first.forecast(for: milwaukee, units: .us)
        XCTAssertEqual(forecast.periods.first?.name, "Tonight")
    }

    // The address of the forecast comes from the reply, so it has to stay on the service's server.
    func testRefusesAForecastAddressElsewhere() async {
        let elsewhere = Reply.points.replacingOccurrences(of: "api.weather.gov", with: "example.com")
        let forecasts = service([("/points/", 200, nil, elsewhere), ("/forecast", 200, nil, Reply.us)])
        do {
            _ = try await forecasts.forecast(for: milwaukee, units: .us)
            XCTFail("Expected a failure")
        } catch {
            XCTAssertEqual(asked.count, 1)
        }
    }

    // A place pinned over water asks about the land beside it.
    func testPlaceOverWaterAsksAboutLand() {
        let bridge = City(name: "Golden Gate Bridge", country: "United States", latitude: 37.8197, longitude: -122.4786)
        XCTAssertEqual(WrittenForecastService.point(for: bridge), "37.8077,-122.475")
    }

    func testCoverage() {
        func covers(_ country: String) -> Bool {
            WrittenForecastService.covers(City(name: "x", country: country, latitude: 0, longitude: 0))
        }
        XCTAssertTrue(covers("United States"))
        XCTAssertTrue(covers("Puerto Rico"))
        XCTAssertTrue(covers("Guam"))
        XCTAssertFalse(covers("Canada"))
        XCTAssertFalse(covers("American Samoa"))
        XCTAssertFalse(covers("Palau"))
    }
}

// MARK: - The setting

final class WrittenForecastSettingTests: XCTestCase {

    // Someone who has the app already gets the section after Today's Forecast, wherever they moved
    // that to, and keeps their own order and choices.
    func testAnUpdatePutsItAfterTodaysForecast() throws {
        var settings = AppSettings()
        settings.detailCategories = [
            DetailCategoryField(category: .location, isEnabled: false),
            DetailCategoryField(category: .todaysForecast),
            DetailCategoryField(category: .weatherAlerts)
        ]
        let decoded = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings))

        XCTAssertEqual(decoded.detailCategories.prefix(4).map(\.category),
                       [.location, .todaysForecast, .writtenForecast, .weatherAlerts])
        XCTAssertFalse(decoded.detailCategories[0].isEnabled)
        XCTAssertTrue(decoded.detailCategories[2].isEnabled)
    }

    func testTurningItOffSticks() throws {
        var settings = AppSettings()
        let index = try XCTUnwrap(settings.detailCategories.firstIndex { $0.category == .writtenForecast })
        settings.detailCategories[index].isEnabled = false
        let decoded = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings))
        XCTAssertEqual(decoded.detailCategories.filter { $0.category == .writtenForecast }.map(\.isEnabled), [false])
    }
}

import SwiftUI
// PROBE ONLY
@MainActor
final class WrittenForecastProbeTests: XCTestCase {
    override func tearDown() { StubURLProtocol.handler = nil }

    private func walk(_ o: NSObject, _ out: inout [String], depth: Int = 0) {
        if depth > 40 { return }
        if o.isAccessibilityElement {
            var t: [String] = []
            if o.accessibilityTraits.contains(.header) { t.append("HEADER") }
            if o.accessibilityTraits.contains(.button) { t.append("BUTTON") }
            out.append("[\(t.joined(separator: ","))] \(o.accessibilityLabel ?? "nil") | hint=\(o.accessibilityHint ?? "")")
            return
        }
        if let e = o.accessibilityElements as? [NSObject], !e.isEmpty { e.forEach { walk($0, &out, depth: depth + 1) }; return }
        let n = o.accessibilityElementCount()
        if n != NSNotFound, n > 0 { for i in 0..<n { if let c = o.accessibilityElement(at: i) as? NSObject { walk(c, &out, depth: depth + 1) } }; return }
        if let v = o as? UIView { v.subviews.forEach { walk($0, &out, depth: depth + 1) } }
    }
    private func activate(_ o: NSObject, _ label: String, depth: Int = 0) -> Bool {
        if depth > 40 { return false }
        if o.isAccessibilityElement { return o.accessibilityLabel == label ? o.accessibilityActivate() : false }
        if let e = o.accessibilityElements as? [NSObject], !e.isEmpty { return e.contains { activate($0, label, depth: depth + 1) } }
        let n = o.accessibilityElementCount()
        if n != NSNotFound, n > 0 { return (0..<n).contains { (o.accessibilityElement(at: $0) as? NSObject).map { activate($0, label, depth: depth + 1) } ?? false } }
        return (o as? UIView)?.subviews.contains { activate($0, label, depth: depth + 1) } ?? false
    }

    private func show(_ service: WrittenForecastService, _ city: City, _ unit: TemperatureUnit, name: String, tap: String? = nil) async {
        let settings = SettingsManager()
        settings.settings.temperatureUnit = unit
        let host = UIHostingController(rootView: ScrollView { WrittenForecastSection(city: city, refreshCount: 0, service: service) }.environmentObject(settings))
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first!
        let window = UIWindow(windowScene: scene)
        window.rootViewController = host
        window.makeKeyAndVisible()
        try? await Task.sleep(nanoseconds: 4_000_000_000)
        if let tap { print("PROBE \(name) activate \(tap): \(activate(host.view, tap))"); try? await Task.sleep(nanoseconds: 2_000_000_000) }
        var out: [String] = []
        walk(host.view, &out)
        print("PROBE \(name) stops=\(out.count)")
        out.forEach { print("PROBE    \($0)") }
        let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
        try? image.pngData()?.write(to: URL(fileURLWithPath: "/tmp/probe-\(name).png"))
        window.isHidden = true
    }

    func testShow() async {
        if let h = dlopen("/usr/lib/libAccessibility.dylib", RTLD_NOW) ?? dlopen(nil, RTLD_NOW), let f = dlsym(h, "_AXSSetAutomationEnabled") {
            typealias Fn = @convention(c) (Int32) -> Void
            unsafeBitCast(f, to: Fn.self)(1); print("PROBE automation on")
        } else { print("PROBE no automation symbol") }
        let mke = City(name: "Milwaukee", state: "Wisconsin", country: "United States", latitude: 43.0349931, longitude: -87.922497)
        await show(.shared, mke, .fahrenheit, name: "live-us")
        await show(.shared, mke, .fahrenheit, name: "live-us-week", tap: "Show Whole Week")
        await show(.shared, City(name: "Anchorage", country: "United States", latitude: 61.2181, longitude: -149.9003), .celsius, name: "live-si")
        await show(.shared, City(name: "Lake", country: "United States", latitude: 43.2, longitude: -87.2), .fahrenheit, name: "live-water")
        let c = URLSessionConfiguration.ephemeral; c.protocolClasses = [StubURLProtocol.self]
        StubURLProtocol.handler = { _ in throw URLError(.notConnectedToInternet) }
        await show(WrittenForecastService(session: URLSession(configuration: c), retryDelay: 0), mke, .fahrenheit, name: "failed")
        await show(WrittenForecastService(session: URLSession(configuration: c), retryDelay: 0), mke, .fahrenheit, name: "failed-again", tap: "Try Again")
        let good = service(Reply.us.replacingOccurrences(of: "\"endTime\": \"2026-", with: "\"endTime\": \"2096-"), failures: 2)
        await show(good, mke, .fahrenheit, name: "retry-works", tap: "Try Again")
    }

    private func service(_ body: String, failures: Int) -> WrittenForecastService {
        var left = failures
        StubURLProtocol.handler = { r in
            if left > 0 { left -= 1; return (HTTPURLResponse(url: r.url!, statusCode: 503, httpVersion: nil, headerFields: nil)!, Data()) }
            let b = r.url!.absoluteString.contains("/points/") ? Reply.points : body
            return (HTTPURLResponse(url: r.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, Data(b.utf8))
        }
        let c = URLSessionConfiguration.ephemeral; c.protocolClasses = [StubURLProtocol.self]
        return WrittenForecastService(session: URLSession(configuration: c), retryDelay: 0)
    }
}
