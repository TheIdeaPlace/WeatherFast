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
        if let library = dlopen("/usr/lib/libAccessibility.dylib", RTLD_NOW), let symbol = dlsym(library, "_AXSSetAutomationEnabled") {
            unsafeBitCast(symbol, to: (@convention(c) (Int32) -> Void).self)(1)
        }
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
        for (offset, name) in [(-1, "list-yesterday"), (3, "list-later")] {
            UserDefaults.standard.set(offset, forKey: "probeOffset")
            try await shoot(name, ContentView(), most: 2)
        }
        UserDefaults.standard.set(0, forKey: "probeOffset")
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
                       entry(ventura.displayName, "Violent rain showers", "101°"),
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
        var heard: [String] = []
        var outside = Set<String>()
        var heights: [Int] = []
        while page < most {
            let picture = renderer.pngData { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
            try picture.write(to: out.appendingPathComponent("\(name)-\(pass.rawValue)-\(String(format: "%02d", page)).png"))
            labels.formUnion(cutLabels(in: window))
            if pass == .marked, page == 0 || ["list", "flat", "browse"].contains(where: name.hasPrefix) {
                for element in elements(window) {
                    let label = element.accessibilityLabel ?? ""
                    let value = element.accessibilityValue ?? ""
                    let said = value.isEmpty ? label : "\(label) = \(value)"
                    guard !said.isEmpty else { continue }
                    if !heard.contains(said) { heard.append(said) }
                    let frame = element.accessibilityFrame
                    if frame.minX < -1 || frame.maxX > window.bounds.width + 1 { outside.insert("'\(said.prefix(40))' \(Int(frame.minX))...\(Int(frame.maxX))") }
                }
                heights += all(window).compactMap { $0 as? UICollectionViewCell }.filter { $0.window != nil }.map { Int($0.bounds.height) }
            }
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
        if pass == .marked {
            for said in heard { print("HEARD \(name) | \(said.replacingOccurrences(of: "\n", with: " "))") }
            for item in outside.sorted() { print("OUTSIDE \(name) | \(item)") }
            if !heights.isEmpty { print("ROWS \(name) | \(Array(Set(heights)).sorted())") }
        }
        print("VISUAL \(UIScreen.main.bounds.size) \(UIApplication.shared.preferredContentSizeCategory.rawValue) \(line)")
    }

    private func pause(_ seconds: Double) async throws {
        try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }

    /// Everything VoiceOver would stop on, in order.
    private func elements(_ object: NSObject, depth: Int = 0) -> [NSObject] {
        if depth > 60 || (object as? UIView)?.isHidden == true || object.accessibilityElementsHidden { return [] }
        if object.isAccessibilityElement { return [object] }
        if let children = object.accessibilityElements as? [NSObject], !children.isEmpty { return children.flatMap { elements($0, depth: depth + 1) } }
        let count = object.accessibilityElementCount()
        if count != NSNotFound, count > 0 {
            return (0..<count).compactMap { object.accessibilityElement(at: $0) as? NSObject }.flatMap { elements($0, depth: depth + 1) }
        }
        return ((object as? UIView)?.subviews ?? []).flatMap { elements($0, depth: depth + 1) }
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
