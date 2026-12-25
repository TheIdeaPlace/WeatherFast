//
//  ClippedTextTests.swift
//  FastWeatherTests
//
//  Shows the app's own screens with made-up weather, long names and long conditions, at normal
//  and very large text sizes on a narrow iPhone, and fails if any text is cut short with "…".
//  VoiceOver reads the whole text either way, so listening can't catch this; the test can.
//  Nothing here uses the network.
//
//  Not covered: titles and tab names, which iOS draws itself; the experimental table view, which
//  is off by default and does cut text; the alert browser, city search and Places of the World;
//  and text that runs into something else without being cut short.
//

import SwiftUI
import XCTest
@testable import WeatherFast

/// The texts SwiftUI drew on a screen, and the ones it cut short.
private final class TextTally: @unchecked Sendable {
    private let lock = NSLock()
    private var drawnCount = 0
    private var cutSizes = Set<String>()

    func add(cut size: String?) {
        lock.lock(); defer { lock.unlock() }
        drawnCount += 1
        if let size { cutSizes.insert(size) }
    }

    var result: (drawn: Int, cut: [String]) {
        lock.lock(); defer { lock.unlock() }
        return (drawnCount, cutSizes.sorted())
    }
}

/// Draws text as usual, and reports whether it was cut short.
@available(iOS 18.0, *)
private struct CutTextReporter: TextRenderer {
    let tally: TextTally

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        var box = CGRect.null
        for line in layout {
            context.draw(line)
            box = box.union(line.typographicBounds.rect)
        }
        tally.add(cut: layout.isTruncated ? "\(Int(box.width)) by \(Int(box.height)) points" : nil)
    }
}

@available(iOS 18.0, *)
@MainActor
final class ClippedTextTests: XCTestCase {

    private let sizes: [UIContentSizeCategory] = [.large, .extraExtraExtraLarge, .accessibilityExtraExtraExtraLarge]
    private let narrow = CGSize(width: 375, height: 667)

    private let milwaukee = City(name: "Milwaukee", state: "Wisconsin", country: "United States", latitude: 43.0386, longitude: -87.9091)
    private let toronto = City(name: "Toronto", state: "Ontario", country: "Canada", latitude: 43.6535, longitude: -79.3839)
    private let stJohns = City(name: "St. John's", state: "Newfoundland and Labrador", country: "Canada", latitude: 47.5615, longitude: -52.7126)
    private let washington = City(name: "Washington", state: "District of Columbia", country: "United States", latitude: 38.8951, longitude: -77.0364)
    private let ventura = City(name: "San Buenaventura (Ventura)", state: "California", country: "United States", latitude: 34.2783, longitude: -119.2932)

    private var weather: WeatherService!
    private var settings: SettingsManager!
    private var flagValues: [Bool] = []
    private var savedFlags: [String: Any?] = [:]
    private let flagKeys = ["feature_weatherkit_conditions_enabled", "feature_weatherkit_forecast_conditions_enabled",
                            "feature_weatherkit_snow_enabled", "feature_weatherkit_nowcast_enabled", "feature_weatherkit_alerts_enabled"]

    override func setUp() async throws {
        URLProtocol.registerClass(FakeServices.self)
        // WeatherKit doesn't go through URLSession, so it's off here. Setting a flag saves it,
        // so what was saved before is put back afterwards.
        let flags = FeatureFlags.shared
        flagValues = [flags.weatherKitConditionsEnabled, flags.weatherKitForecastConditionsEnabled,
                      flags.weatherKitSnowEnabled, flags.weatherKitNowcastEnabled, flags.weatherKitAlertsEnabled]
        for key in flagKeys { savedFlags[key] = .some(UserDefaults.standard.object(forKey: key)) }
        setWeatherKit([false, false, false, false, false])
        weather = WeatherService()
        weather.savedCities = [milwaukee, washington, ventura, toronto, stJohns]
        settings = SettingsManager()
        settings.settings = AppSettings()
        settings.settings.myLocationEnabled = false
        settings.settings.showUVIndexInCityList = true
    }

    private func turnOnEveryDailyField() {
        for index in settings.settings.dailyFields.indices { settings.settings.dailyFields[index].isEnabled = true }
    }

    override func tearDown() async throws {
        URLProtocol.unregisterClass(FakeServices.self)
        setWeatherKit(flagValues)
        for (key, value) in savedFlags {
            if let value { UserDefaults.standard.set(value, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
        }
        weather = nil
        settings = nil
    }

    private func setWeatherKit(_ values: [Bool]) {
        let flags = FeatureFlags.shared
        flags.weatherKitConditionsEnabled = values[0]
        flags.weatherKitForecastConditionsEnabled = values[1]
        flags.weatherKitSnowEnabled = values[2]
        flags.weatherKitNowcastEnabled = values[3]
        flags.weatherKitAlertsEnabled = values[4]
    }

    /// The flat view needs the weather to be there already.
    private func loadSavedCities() async {
        for city in weather.savedCities { await weather.fetchWeatherForDate(for: city, dateOffset: 0, includeHourly: true) }
    }

    func testMyCitiesList() async throws {
        await loadSavedCities()
        settings.settings.viewMode = .list
        try await assertNothingIsCut("My Cities, list", MyCitiesView(), atLeast: 20)
    }

    func testMyCitiesFlat() async throws {
        await loadSavedCities()
        settings.settings.viewMode = .flat
        try await assertNothingIsCut("My Cities, flat", MyCitiesView(), atLeast: 50)
    }

    func testCityPageInTheUnitedStates() async throws {
        try await assertNothingIsCut("City page, Milwaukee", NavigationStack { CityDetailView(city: milwaukee) }, atLeast: 200, loadsItself: true)
        turnOnEveryDailyField()
        try await assertNothingIsCut("City page with every daily field, Milwaukee", NavigationStack { CityDetailView(city: milwaukee) }, atLeast: 200, loadsItself: true)
    }

    func testCityPageInCanada() async throws {
        try await assertNothingIsCut("City page, Toronto", NavigationStack { CityDetailView(city: toronto) }, atLeast: 200, loadsItself: true)
    }

    func testBrowseRows() async throws {
        await weather.fetchWeatherForDate(for: milwaukee, dateOffset: 0)
        let loaded = try XCTUnwrap(weather.weatherCache[WeatherCacheKey(cityId: milwaukee.id, dateOffset: 0)])
        let places = [milwaukee, washington, ventura, toronto, stJohns].map {
            CityLocation(name: $0.name, state: $0.state, country: $0.country, latitude: $0.latitude, longitude: $0.longitude)
        }
        try await assertNothingIsCut("Browse", List(places, id: \.self) {
            CityLocationRowOptimized(cityLocation: $0, weatherData: loaded, isLoading: false)
        }, atLeast: 15)
    }

    /// The home screen and lock screen widgets, in Apple's sizes for the narrow iPhone.
    func testWidgets() async throws {
        let days = [("Today", "-1°", "-20°", 100), ("Sat", "12°", "-14°", 85), ("Sun", "28°", "9°", 95), ("Wed", "101°", "78°", 60), ("Tue", "33°", "20°", 10)]
            .map { DayForecastEntry(dayName: $0.0, sfSymbol: "cloud.bolt.rain.fill", highTemp: $0.1, lowTemp: $0.2, precipProbability: $0.3) }
        let entries = [(milwaukee, "Overcast", "-10°"), (washington, "Thunderstorm with heavy hail", "101°"),
                       (ventura, "Violent rain showers", "101°"), (toronto, "Moderate snow fall", "-10°"), (stJohns, "Unable to load", "--°")]
            .map { WeatherEntry(date: Date(), cityName: $0.0.displayName, temperature: $0.2, condition: $0.1, sfSymbol: "cloud.bolt.rain.fill",
                                isDay: true, highTemp: "-1°", lowTemp: "-20°", precipProbability: 100, dailyForecasts: days) }
        // The home screen sizes are less the margin iOS puts around a widget's content.
        try await assertNothingIsCut("Widgets", ScrollView {
            VStack(spacing: 20) {
                ForEach(entries, id: \.cityName) { entry in
                    SmallWidgetView(entry: entry).frame(width: 109, height: 109)   // the smallest, on some iPads
                    SmallWidgetView(entry: entry).frame(width: 116, height: 116)
                    MediumWidgetView(entry: entry).frame(width: 289, height: 116)
                    LargeWidgetView(entry: entry).frame(width: 289, height: 292)
                    RectangularWidgetView(entry: entry).frame(width: 157, height: 72)
                    CircularWidgetView(entry: entry).frame(width: 72, height: 72)
                }
            }
        }, atLeast: 125)
    }

    // MARK: - Showing a screen

    /// Shows a screen at each text size, scrolls through it, and fails if any text in it is cut short.
    /// `loadsItself` is for a screen that fetches its own weather, so there's something to wait for.
    private func assertNothingIsCut(_ name: String, _ screen: some View, atLeast: Int, loadsItself: Bool = false,
                                    file: StaticString = #filePath, line: UInt = #line) async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        for size in sizes {
            let tally = TextTally()
            let window = UIWindow(windowScene: scene)
            window.frame = CGRect(origin: .zero, size: narrow)
            window.traitOverrides.preferredContentSizeCategory = size
            window.rootViewController = UIHostingController(rootView: screen
                .environmentObject(weather).environmentObject(settings).environmentObject(MyLocationService.shared)
                .textRenderer(CutTextReporter(tally: tally)))
            window.windowLevel = .alert
            window.makeKeyAndVisible()
            defer { window.isHidden = true; window.windowScene = nil }
            try await settle(tally, atLeast: loadsItself ? atLeast : 1)
            var reachedEnd = false
            for _ in 0..<200 {
                guard let scroll = mainScroll(in: window) else { reachedEnd = true; break }
                let inset = scroll.adjustedContentInset
                let last = max(-inset.top, scroll.contentSize.height + inset.bottom - scroll.bounds.height)
                guard scroll.contentOffset.y < last - 1 else { reachedEnd = true; break }
                let step = scroll.bounds.height - inset.top - inset.bottom - 24
                scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: min(scroll.contentOffset.y + step, last)), animated: false)
                try await pause(0.2)
            }
            let result = tally.result
            XCTAssertTrue(reachedEnd, "\(name) at \(size.rawValue) was too long to check to the end", file: file, line: line)
            // Too few texts means the screen didn't load, and the check would pass without checking anything.
            XCTAssertGreaterThanOrEqual(result.drawn, atLeast, "\(name) at \(size.rawValue) drew too little text to check", file: file, line: line)
            XCTAssertEqual(result.cut, [], "\(name) at \(size.rawValue): text cut short", file: file, line: line)
        }
    }

    /// Waits until enough text is drawn and none has been added for a second, up to 20 seconds.
    private func settle(_ tally: TextTally, atLeast: Int) async throws {
        var last = -1
        var quiet = 0
        for _ in 0..<80 where quiet < 4 {
            try await pause(0.25)
            let drawn = tally.result.drawn
            quiet = drawn == last && drawn >= atLeast ? quiet + 1 : 0
            last = drawn
        }
    }

    private func pause(_ seconds: Double) async throws {
        try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }

    /// The page's own scroll view: the tallest one on the screen that scrolls up and down.
    private func mainScroll(in window: UIWindow) -> UIScrollView? {
        func all(_ view: UIView) -> [UIView] { [view] + view.subviews.flatMap(all) }
        return all(window).compactMap { $0 as? UIScrollView }
            .filter { !$0.isHidden && $0.bounds.height > window.bounds.height * 0.5
                && $0.contentSize.height > $0.bounds.height - $0.adjustedContentInset.top - $0.adjustedContentInset.bottom }
            .max { $0.bounds.height < $1.bounds.height }
    }
}

// MARK: - The stand-in for the weather services

final class FakeServices: URLProtocol {
    static let failing = 41.0
    override class func canInit(with request: URLRequest) -> Bool { request.url?.scheme?.hasPrefix("http") == true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let url = request.url!
        let (status, body) = Self.answer(url)
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }

    private static func json(_ object: Any) -> Data { try! JSONSerialization.data(withJSONObject: object) }

    static func answer(_ url: URL) -> (Int, Data) {
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { query.first { $0.name == name }?.value }
        let latitude = Double(value("latitude") ?? "") ?? 0
        let longitude = Double(value("longitude") ?? "") ?? 0
        switch url.host {
        case "api.open-meteo.com": return (200, json(weather(latitude, longitude)))
        case "marine-api.open-meteo.com": return (200, json(marine(longitude)))
        case "air-quality-api.open-meteo.com": return (200, json(["current": ["us_aqi": 158]] as [String: Any]))
        case "api.weather.gc.ca": return (200, json(canada()))
        case "api.weather.gov":
            let all = url.absoluteString
            if all.contains("\(failing)") || all.contains("41,") { return (500, Data()) }
            if all.contains("/alerts/") { return (200, json(alerts(all))) }
            if all.contains("/zones") { return (200, json(["features": [[String: String]()]])) }
            if all.contains("/points/") { return (200, json(["properties": ["forecast": "https://api.weather.gov/gridpoints/MKX/88,65/forecast"]])) }
            if all.contains("/gridpoints/") { return (200, json(unitedStates())) }
            return (404, Data())
        default: return (404, Data())
        }
    }

    static func zone(_ longitude: Double) -> TimeZone {
        TimeZone(identifier: longitude < -110 ? "America/Los_Angeles" : longitude < -85 ? "America/Chicago" : longitude < -60 ? "America/New_York" : "America/St_Johns")!
    }

    private static func calendar(_ longitude: Double) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone(longitude)
        return calendar
    }

    private static func local(_ date: Date, _ longitude: Double) -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = zone(longitude)
        format.dateFormat = "yyyy-MM-dd'T'HH:mm"
        return format.string(from: date)
    }

    private static let codes = [99, 67, 86, 75, 61, 95, 3, 0, 96, 57, 82, 48, 2, 66, 71, 45]
    private static let chances = [100, 85, 95, 100, 60, 75, 10, 0, 90, 55, 80, 5, 20, 100, 65, 5]

    private static func weather(_ latitude: Double, _ longitude: Double) -> [String: Any] {
        let midnight = calendar(longitude).startOfDay(for: Date())
        let days = (0..<16).map { midnight.addingTimeInterval(Double($0) * 86_400) }
        let hours = (0..<384).map { midnight.addingTimeInterval(Double($0) * 3_600) }
        // Each city starts at another place in the list of conditions.
        let start = Int(abs(latitude)) % 4
        func by(_ list: [Int], _ index: Int) -> Int { list[(index + (start == 3 ? 0 : start * 5)) % list.count] }
        let snowy = days.indices.map { $0 % 3 == 2 ? 0.0 : 27.9 }
        let current: [String: Any] = [
            "temperature_2m": -23.4, "relative_humidity_2m": 100, "apparent_temperature": -34.6, "is_day": 1,
            "precipitation": 2.3, "rain": 1.2, "showers": 0.5, "snowfall": 1.4, "weather_code": by(codes, 0),
            "cloud_cover": 100, "pressure_msl": 1013.2, "wind_speed_10m": 48.3, "wind_direction_10m": 225,
            "visibility": 16093.0, "wind_gusts_10m": 101.2, "uv_index": 8.4, "dew_point_2m": -25.1
        ]
        func each<T>(_ value: T) -> [T] { days.map { _ in value } }
        var daily: [String: Any] = [:]
        daily["temperature_2m_max"] = days.indices.map { -18.2 + Double($0) }
        daily["temperature_2m_min"] = days.indices.map { -28.9 + Double($0) }
        daily["apparent_temperature_max"] = each(-26.0)
        daily["apparent_temperature_min"] = each(-38.0)
        daily["sunrise"] = days.map { local($0.addingTimeInterval(26_580), longitude) }
        daily["sunset"] = days.map { local($0.addingTimeInterval(58_860), longitude) }
        daily["weather_code"] = days.indices.map { by(codes, $0) }
        daily["precipitation_probability_max"] = days.indices.map { by(chances, $0) }
        daily["precipitation_sum"] = each(31.8)
        daily["rain_sum"] = each(12.4)
        daily["showers_sum"] = each(3.1)
        daily["snowfall_sum"] = snowy
        daily["uv_index_max"] = each(8.4)
        daily["daylight_duration"] = days.indices.map { 32_340.0 + Double($0) * 95 }
        daily["sunshine_duration"] = each(21_000.0)
        daily["wind_speed_10m_max"] = each(62.0)
        daily["wind_direction_10m_dominant"] = each(225)
        func hourlyEach<T>(_ value: T) -> [T] { hours.map { _ in value } }
        var hourly: [String: Any] = [:]
        hourly["time"] = hours.map { local($0, longitude) }
        hourly["temperature_2m"] = hours.indices.map { -22.0 + Double($0 % 24) / 2 }
        hourly["weather_code"] = hours.indices.map { by(codes, $0 / 3) }
        hourly["precipitation"] = hourlyEach(2.4)
        hourly["precipitation_probability"] = hours.indices.map { by(chances, $0 / 3) }
        hourly["relative_humidity_2m"] = hourlyEach(100)
        hourly["wind_speed_10m"] = hourlyEach(48.0)
        hourly["wind_gusts_10m"] = hourlyEach(101.0)
        hourly["uv_index"] = hourlyEach(8.4)
        hourly["dew_point_2m"] = hourlyEach(-25.0)
        hourly["snowfall"] = hours.indices.map { $0 % 4 < 2 ? 1.1 : 0.0 }
        hourly["cloud_cover"] = hourlyEach(100)
        return ["utc_offset_seconds": zone(longitude).secondsFromGMT(), "current": current, "daily": daily, "hourly": hourly]
    }

    private static func marine(_ longitude: Double) -> [String: Any] {
        let midnight = calendar(longitude).startOfDay(for: Date())
        let hours = (0..<168).map { midnight.addingTimeInterval(Double($0) * 3_600) }
        func all(_ value: Any) -> [Any] { hours.map { _ in value } }
        let hourly: [String: Any] = [
            "time": hours.map { local($0, longitude) }, "wave_height": all(3.4), "wave_direction": all(225), "wave_period": all(10.5),
            "wave_peak_period": all(12.5), "swell_wave_height": all(2.8), "ocean_current_velocity": all(12.3),
            "sea_surface_temperature": all(4.2), "sea_level_height_msl": all(-0.42)
        ]
        return ["hourly": hourly]
    }

    private static func alerts(_ address: String) -> [String: Any] {
        let iso = ISO8601DateFormatter()
        func alert(_ id: String, _ event: String, _ severity: String, _ headline: String) -> [String: Any] {
            let properties: [String: Any] = ["id": id, "event": event, "severity": severity, "headline": headline, "description": "Heavy snow.",
                            "instruction": "Stay indoors.", "onset": iso.string(from: Date()), "expires": iso.string(from: Date().addingTimeInterval(86_400)),
                            "areaDesc": "Milwaukee"]
            return ["properties": properties]
        }
        return ["features": [
            alert("a", "Winter Weather Advisory", "Moderate", "Winter Weather Advisory issued December 25 at 2:15PM CST until December 26 at 6:00PM CST by NWS Milwaukee/Sullivan WI"),
            alert("b", "Air Quality Alert", "Unknown", "Air Quality Alert issued December 25 at 11:02AM CST by NWS Milwaukee/Sullivan WI, in effect until midnight CST Saturday night for fine particles")
        ]]
    }

    private static let american = [
        "Snow before 9pm, then rain and snow likely between 9pm and midnight, then a chance of snow after midnight. Areas of blowing snow before midnight. Cloudy, with a low around -11. Wind chill values as low as -28. Blustery, with a northwest wind 20 to 25 mph, with gusts as high as 40 mph. Chance of precipitation is 100%. New snow accumulation of 7 to 11 inches possible.",
        "Partly sunny, with a high near 9. West wind 10 to 15 mph.",
        "A chance of rain, snow, and freezing rain before noon, then a chance of rain and thunderstorms. Mostly cloudy, with a high near 38. Chance of precipitation is 50%. New ice accumulation of less than a 0.1 of an inch possible."
    ]

    private static func unitedStates() -> [String: Any] {
        let iso = ISO8601DateFormatter()
        let names = ["This Afternoon", "Tonight", "Christmas Day", "Saturday Night", "Sunday", "Sunday Night", "Monday", "Monday Night",
                     "Tuesday", "Tuesday Night", "Wednesday", "Wednesday Night", "New Year's Day", "Thursday Night"]
        let periods = names.enumerated().map { index, name -> [String: Any] in
            ["number": index + 1, "name": name, "endTime": iso.string(from: Date().addingTimeInterval(Double(index + 1) * 43_200)),
             "detailedForecast": american[(index + 1) % 3]]
        }
        let properties: [String: Any] = ["units": "us", "updateTime": iso.string(from: Date().addingTimeInterval(-3_600)), "periods": periods]
        return ["properties": properties]
    }

    private static func canada() -> [String: Any] {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = TimeZone(identifier: "America/Toronto")
        format.dateFormat = "EEEE"
        let texts = [
            ("Periods of snow ending overnight then cloudy with 60 percent chance of flurries. Risk of freezing drizzle overnight. Local blowing snow this evening. Amount 5 to 10 cm. Wind northwest 40 km/h gusting to 70 diminishing to 20 gusting to 40 after midnight. Temperature steady near minus 11. Wind chill minus 23 this evening and minus 30 overnight. Risk of frostbite.",
             "Temperature steady near minus 11.", "Wind chill minus 23 this evening and minus 30 overnight. Risk of frostbite."),
            ("A mix of sun and cloud. 30 percent chance of flurries in the morning. Wind becoming southwest 20 km/h in the afternoon. High minus 6. Wind chill near minus 24. UV index 1 or low.",
             "High minus 6.", "Wind chill near minus 24."),
            ("Clear. Low minus 14.", "Low minus 14.", "")
        ]
        // Tomorrow onward, so nothing is over whatever the hour.
        let periods: [[String: Any]] = (1...6).flatMap { day -> [[String: Any]] in
            let name = format.string(from: Date().addingTimeInterval(Double(day) * 86_400))
            return [name, name + " night"].enumerated().map { half, name -> [String: Any] in
                let text = texts[(day * 2 + half) % 3]
                return ["period": ["textForecastName": ["en": name], "value": ["en": name]], "textSummary": ["en": text.0],
                        "temperatures": ["textSummary": ["en": text.1]], "windChill": ["textSummary": ["en": text.2]]]
            }
        }
        let issued = ISO8601DateFormatter().string(from: Date().addingTimeInterval(-7_200))
        func place(_ name: String, _ longitude: Double, _ latitude: Double) -> [String: Any] {
            let geometry: [String: Any] = ["type": "Point", "coordinates": [longitude, latitude]]
            let group: [String: Any] = ["timestamp": ["en": issued], "forecasts": periods]
            let properties: [String: Any] = ["name": ["en": name], "forecastGroup": group]
            return ["geometry": geometry, "properties": properties]
        }
        return ["features": [place("Richmond Hill", -79.44, 43.87), place("St. John's", -52.71, 47.56)]]
    }
}
