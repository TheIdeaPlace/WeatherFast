//
//  VisualCheck.swift
//  FastWeatherTests
//
//  Temporary. Takes pictures of the app's own screens on a simulated iPhone, with made-up weather,
//  and marks and counts every text that was cut short. Nothing here uses the network.
//

import SwiftUI
import WidgetKit
import XCTest
@testable import WeatherFast

// The widget's views are compiled into this test target; these are the two types they use from
// FastWeatherWidget.swift, which can't come along because it holds the widget's @main.
struct DayForecastEntry {
    let dayName: String
    let sfSymbol: String
    let highTemp: String?
    let lowTemp: String?
    let precipProbability: Int?
}

struct WeatherEntry: TimelineEntry {
    let date: Date
    let cityName: String
    let temperature: String
    let condition: String
    let sfSymbol: String
    let isDay: Bool
    let highTemp: String?
    let lowTemp: String?
    let precipProbability: Int?
    let dailyForecasts: [DayForecastEntry]
}

// MARK: - Marking

final class Tally: @unchecked Sendable {
    static let shared = Tally()
    private let lock = NSLock()
    private var drawnCount = 0
    private var cut: [String: Int] = [:]
    func add(cutSize: CGSize?) {
        lock.lock(); defer { lock.unlock() }
        drawnCount += 1
        if let cutSize { cut["\(Int(cutSize.width))x\(Int(cutSize.height))", default: 0] += 1 }
    }
    func take() -> (drawn: Int, cut: [String: Int]) {
        lock.lock(); defer { lock.unlock() }
        defer { drawnCount = 0; cut = [:] }
        return (drawnCount, cut)
    }
}

/// Draws text as usual, and puts a magenta outline around any that was cut short.
@available(iOS 18.0, *)
struct CutMarker: TextRenderer {
    var displayPadding: EdgeInsets { EdgeInsets(top: 3, leading: 3, bottom: 3, trailing: 3) }
    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        var box = CGRect.null
        for line in layout {
            context.draw(line)
            box = box.union(line.typographicBounds.rect)
        }
        let isCut = layout.isTruncated
        Tally.shared.add(cutSize: isCut ? box.size : nil)
        if isCut {
            context.stroke(Path(box.insetBy(dx: -1.5, dy: -1.5)), with: .color(Color(red: 1, green: 0, blue: 1)), lineWidth: 2)
        }
    }
}

/// Draws a see-through red block in place of each line, so two that overlap show darker.
@available(iOS 18.0, *)
struct BlockDrawer: TextRenderer {
    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        for line in layout {
            let rect = line.typographicBounds.rect
            context.fill(Path(rect.insetBy(dx: 0, dy: rect.height * 0.22)), with: .color(Color(red: 1, green: 0, blue: 0).opacity(0.5)))
        }
    }
}

enum Pass: String { case marked, blocks, plain }

// MARK: - The stand-in for the weather services

final class FakeServices: URLProtocol {
    static let failing = 41.0   // latitude of the city whose U.S. weather service is down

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

// MARK: - The pictures

@available(iOS 18.0, *)
@MainActor
final class VisualCheck: XCTestCase {

    private let milwaukee = City(name: "Milwaukee", state: "Wisconsin", country: "United States", latitude: 43.0386, longitude: -87.9091)
    private let toronto = City(name: "Toronto", state: "Ontario", country: "Canada", latitude: 43.6535, longitude: -79.3839)
    private let stJohns = City(name: "St. John's", state: "Newfoundland and Labrador", country: "Canada", latitude: 47.5615, longitude: -52.7126)
    private let washington = City(name: "Washington", state: "District of Columbia", country: "United States", latitude: 38.8951, longitude: -77.0364)
    private let ventura = City(name: "San Buenaventura (Ventura)", state: "California", country: "United States", latitude: 34.2783, longitude: -119.2932)
    private let failing = City(name: "Des Moines", state: "Iowa", country: "United States", latitude: FakeServices.failing, longitude: -93.6)

    private var out: URL!
    private var weather: WeatherService!
    private var settings: SettingsManager!
    private var log: [String] = []
    private var scale: CGFloat = 1
    private var isLargest = false

    override func setUp() async throws {
        URLProtocol.registerClass(FakeServices.self)
        let flags = FeatureFlags.shared
        flags.weatherKitConditionsEnabled = false
        flags.weatherKitForecastConditionsEnabled = false
        flags.weatherKitSnowEnabled = false
        flags.weatherKitNowcastEnabled = false
        flags.weatherKitAlertsEnabled = false
        out = URL(fileURLWithPath: ProcessInfo.processInfo.environment["VISUAL_OUT"] ?? NSTemporaryDirectory() + "visual")
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        weather = WeatherService()
        settings = SettingsManager()
        settings.settings = AppSettings()
        settings.settings.myLocationEnabled = false
        settings.settings.temperatureUnit = .fahrenheit
        settings.settings.windSpeedUnit = .mph
        settings.settings.precipitationUnit = .inches
        settings.settings.pressureUnit = .inHg
        settings.settings.distanceUnit = .miles
        isLargest = UIApplication.shared.preferredContentSizeCategory == .accessibilityExtraExtraExtraLarge
        scale = isLargest ? 1 : 2
    }

    override func tearDown() async throws {
        URLProtocol.unregisterClass(FakeServices.self)
        let file = out.appendingPathComponent("log.txt")
        let old = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
        try (old + log.joined(separator: "\n") + "\n").write(to: file, atomically: true, encoding: .utf8)
    }

    private func useMetric() {
        settings.settings.temperatureUnit = .celsius
        settings.settings.windSpeedUnit = .kmh
        settings.settings.precipitationUnit = .millimeters
        settings.settings.pressureUnit = .hPa
        settings.settings.distanceUnit = .kilometers
    }

    private func detail(_ city: City) -> some View {
        NavigationStack { CityDetailView(city: city) }
    }

    func testLists() async throws {
        weather.savedCities = [milwaukee, washington, ventura, toronto, stJohns]
        for (mode, name) in [(ViewMode.list, "list"), (.flat, "flat"), (.table, "table")] {
            settings.settings.viewMode = mode
            try await shoot(name, ContentView(), most: 12)
            try await shoot(name, ContentView(), most: 12, pass: .blocks)
        }
        settings.settings.viewMode = .list
        useMetric()
        try await shoot("list-metric", ContentView(), most: 6)
        if !isLargest { try await shoot("list", ContentView(), most: 12, pass: .plain) }
    }

    func testCityInTheUnitedStates() async throws {
        try await shoot("city-us", detail(milwaukee), most: 60, settle: 4)
        try await shoot("city-us", detail(milwaukee), most: 60, pass: .blocks)
        if !isLargest { try await shoot("city-us", detail(milwaukee), most: 60, pass: .plain) }
        settings.settings.forecastDetailLayout = .headings
        try await shoot("city-us-headings", detail(milwaukee), most: isLargest ? 40 : 25)
    }

    func testCityInCanada() async throws {
        try await shoot("city-canada", detail(toronto), most: 60, settle: 4)
        try await shoot("city-canada", detail(toronto), most: 60, pass: .blocks)
        useMetric()
        try await shoot("city-canada-long-name", detail(stJohns), most: isLargest ? 24 : 5, settle: 4)
    }

    func testServiceProblemsAndOneDay() async throws {
        try await shoot("city-failed", detail(failing), most: isLargest ? 12 : 4, settle: 6)
        await weather.fetchWeatherForDate(for: milwaukee, dateOffset: 0)
        let loaded = try XCTUnwrap(weather.weatherCache[WeatherCacheKey(cityId: milwaukee.id, dateOffset: 0)])
        try await shoot("day", NavigationStack { DayDetailView(city: milwaukee, dayIndex: 0, weather: loaded, settingsManager: settings) }, most: 20)
        try await shoot("day", NavigationStack { DayDetailView(city: milwaukee, dayIndex: 0, weather: loaded, settingsManager: settings) }, most: 20, pass: .blocks)
        let places = [milwaukee, washington, ventura, toronto, stJohns].map {
            CityLocation(name: $0.name, state: $0.state, country: $0.country, latitude: $0.latitude, longitude: $0.longitude)
        }
        try await shoot("browse", NavigationStack {
            List(places, id: \.self) { CityLocationRowOptimized(cityLocation: $0, weatherData: loaded, isLoading: false) }
                .navigationTitle("Wisconsin")
        }, most: 6)
    }

    func testWidgets() async throws {
        let days = [("Today", "-1°", "-20°", 100), ("Sat", "12°", "-14°", 85), ("Sun", "28°", "9°", 95), ("Mon", "101°", "78°", 60), ("Tue", "33°", "20°", 10)]
            .map { DayForecastEntry(dayName: $0.0, sfSymbol: "cloud.bolt.rain.fill", highTemp: $0.1, lowTemp: $0.2, precipProbability: $0.3) }
        func entry(_ city: String, _ condition: String, _ temperature: String) -> WeatherEntry {
            WeatherEntry(date: Date(), cityName: city, temperature: temperature, condition: condition, sfSymbol: "cloud.bolt.rain.fill",
                         isDay: true, highTemp: "-1°", lowTemp: "-20°", precipProbability: 100, dailyForecasts: days)
        }
        let entries = [entry("Milwaukee, Wisconsin", "Overcast", "-10°"),
                       entry(washington.displayName, "Thunderstorm with heavy hail", "101°"),
                       entry(toronto.displayName, "Moderate snow fall", "-10°"),
                       entry("Des Moines, Iowa", "Unable to load", "--°")]
        let width = UIScreen.main.bounds.width
        // Apple's widget sizes for a 375-point and a 440-point wide iPhone.
        let small: CGSize = width < 380 ? CGSize(width: 148, height: 148) : CGSize(width: 170, height: 170)
        let medium: CGSize = width < 380 ? CGSize(width: 321, height: 148) : CGSize(width: 364, height: 170)
        let large: CGSize = width < 380 ? CGSize(width: 321, height: 324) : CGSize(width: 364, height: 382)
        func home(_ view: some View, _ size: CGSize) -> some View {
            view.padding(16)   // the margin the system puts around a widget's content
                .frame(width: size.width, height: size.height)
                .background(Color(.secondarySystemBackground))
                .clipShape(RoundedRectangle(cornerRadius: 22))
        }
        func lock(_ view: some View, _ size: CGSize) -> some View {
            view.frame(width: size.width, height: size.height).clipped().border(Color.gray.opacity(0.4))
        }
        for pass in [Pass.marked, .blocks] {
            try await shoot("widgets", ScrollView {
                VStack(spacing: 12) {
                    ForEach(0..<entries.count, id: \.self) { index in
                        home(SmallWidgetView(entry: entries[index]), small)
                        home(MediumWidgetView(entry: entries[index]), medium)
                        home(LargeWidgetView(entry: entries[index]), large)
                        HStack {
                            lock(RectangularWidgetView(entry: entries[index]), CGSize(width: width < 380 ? 157 : 172, height: 72))
                            lock(CircularWidgetView(entry: entries[index]), CGSize(width: 72, height: 72))
                        }
                    }
                }
            }, most: 12, pass: pass)
        }
    }

    // MARK: - Taking them

    private func shoot(_ name: String, _ screen: some View, most: Int, pass: Pass = .marked, settle: Double = 2.5) async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let view = screen
            .environmentObject(weather).environmentObject(settings).environmentObject(MyLocationService.shared)
        let root: AnyView
        switch pass {
        case .marked: root = AnyView(view.textRenderer(CutMarker()))
        case .blocks: root = AnyView(view.textRenderer(BlockDrawer()))
        case .plain: root = AnyView(view)
        }
        _ = Tally.shared.take()
        let window = UIWindow(windowScene: scene)
        window.overrideUserInterfaceStyle = .light
        window.rootViewController = UIHostingController(rootView: root)
        window.windowLevel = .alert
        window.makeKeyAndVisible()
        defer { window.isHidden = true; window.windowScene = nil }
        try await pause(settle)

        let format = UIGraphicsImageRendererFormat()
        format.scale = pass == .blocks ? 1 : scale
        let renderer = UIGraphicsImageRenderer(bounds: window.bounds, format: format)
        var page = 0
        var labels = Set<String>()
        while page < most {
            let picture = renderer.pngData { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
            try picture.write(to: out.appendingPathComponent("\(name)-\(pass.rawValue)-\(String(format: "%02d", page)).png"))
            labels.formUnion(cutLabels(in: window))
            page += 1
            guard let scroll = mainScroll(in: window) else { break }
            let inset = scroll.adjustedContentInset
            let last = max(-inset.top, scroll.contentSize.height + inset.bottom - scroll.bounds.height)
            guard scroll.contentOffset.y < last - 1 else { break }
            let step = scroll.bounds.height - inset.top - inset.bottom - 24
            scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: min(scroll.contentOffset.y + step, last)), animated: false)
            try await pause(0.35)
        }
        let tally = Tally.shared.take()
        let line = "\(name) [\(pass.rawValue)] pages \(page)\(page == most ? " (stopped at the most)" : ""), texts drawn \(tally.drawn), cut \(tally.cut.values.reduce(0, +)): "
            + tally.cut.sorted { $0.key < $1.key }.map { "\($0.key) x\($0.value)" }.joined(separator: ", ")
            + (labels.isEmpty ? "" : "; bars: " + labels.sorted().joined(separator: " | "))
        log.append(line)
        print("VISUAL \(UIScreen.main.bounds.size) \(UIApplication.shared.preferredContentSizeCategory.rawValue) \(line)")
    }

    private func pause(_ seconds: Double) async throws {
        try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }

    private func all(_ view: UIView) -> [UIView] { [view] + view.subviews.flatMap(all) }

    /// The page's own scroll view: the tallest one on the screen that scrolls up and down.
    private func mainScroll(in window: UIWindow) -> UIScrollView? {
        all(window).compactMap { $0 as? UIScrollView }
            .filter { !$0.isHidden && $0.window != nil && $0.bounds.height > window.bounds.height * 0.5
                && $0.contentSize.height > $0.bounds.height - $0.adjustedContentInset.top - $0.adjustedContentInset.bottom }
            .max { $0.bounds.height < $1.bounds.height }
    }

    /// Text in the navigation and tab bars isn't drawn by SwiftUI, so it's measured here.
    private func cutLabels(in window: UIWindow) -> [String] {
        all(window).compactMap { $0 as? UILabel }.compactMap { label in
            guard let text = label.text, !text.isEmpty, !label.isHidden, label.bounds.width > 0, label.alpha > 0.1 else { return nil }
            let needed = label.sizeThatFits(CGSize(width: label.numberOfLines == 1 ? .greatestFiniteMagnitude : label.bounds.width, height: .greatestFiniteMagnitude))
            guard needed.width > label.bounds.width + 1 || needed.height > label.bounds.height + 1 else { return nil }
            return "'\(text)' needs \(Int(needed.width))x\(Int(needed.height)), has \(Int(label.bounds.width))x\(Int(label.bounds.height))"
        }
    }
}
