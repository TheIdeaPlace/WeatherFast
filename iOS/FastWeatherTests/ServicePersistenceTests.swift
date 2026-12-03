//
//  ServicePersistenceTests.swift
//  FastWeatherTests
//
//  Regression tests for critical service paths: persistence, data integrity,
//  and cache behaviour. These guard against silent data loss bugs like
//  swallowed try? errors or unbounded cache growth.
//

import XCTest
@testable import WeatherFast

// MARK: - WeatherService Persistence Tests

final class WeatherServicePersistenceTests: XCTestCase {

    private let citiesKey = "SavedCities"

    override func setUp() {
        super.setUp()
        // Clean slate for each test
        UserDefaults.standard.removeObject(forKey: citiesKey)
    }

    override func tearDown() {
        UserDefaults.standard.removeObject(forKey: citiesKey)
        super.tearDown()
    }

    // Corrupted bytes in UserDefaults should not crash the app; service falls
    // back to default cities and the in-memory list is non-empty.
    func testCorruptedCityDataDoesNotCrashApp() async {
        UserDefaults.standard.set(Data("not valid json".utf8), forKey: citiesKey)

        let service = await MainActor.run { WeatherService() }
        let count = await MainActor.run { service.savedCities.count }

        XCTAssertGreaterThan(count, 0, "App should seed default cities when stored data is corrupt")
    }

    // Entirely missing key => first-launch path should also yield default cities.
    func testMissingCityKeyYieldsDefaultCities() async {
        let service = await MainActor.run { WeatherService() }
        let count = await MainActor.run { service.savedCities.count }

        XCTAssertGreaterThan(count, 0, "First-launch initialisation should seed default cities")
    }
}

// MARK: - SettingsManager Persistence Tests

final class SettingsManagerPersistenceTests: XCTestCase {

    private let settingsKey = "AppSettings"

    override func setUp() {
        super.setUp()
        UserDefaults.standard.removeObject(forKey: settingsKey)
    }

    override func tearDown() {
        UserDefaults.standard.removeObject(forKey: settingsKey)
        super.tearDown()
    }

    // Storing garbage bytes should not cause a crash; app falls back to defaults.
    func testCorruptedSettingsDataDoesNotCrashApp() throws {
        UserDefaults.standard.set(Data("not valid json".utf8), forKey: settingsKey)

        let manager = SettingsManager()

        // Default temperature unit is celsius; just verify we got something back.
        XCTAssertNotNil(manager.settings, "SettingsManager should recover from corrupt data")
    }

    // Round-trip: save then reload should preserve the setting value.
    func testSettingsRoundTrip() throws {
        let manager = SettingsManager()
        manager.settings.temperatureUnit = .fahrenheit
        manager.saveSettings()

        let reloaded = SettingsManager()
        XCTAssertEqual(reloaded.settings.temperatureUnit, .fahrenheit,
                       "Temperature unit should survive a settings round-trip")
    }
}

// MARK: - BrowseFavoritesService Persistence Tests

final class BrowseFavoritesServicePersistenceTests: XCTestCase {

    private let favoritesKey = "BrowseFavorites"

    override func setUp() {
        super.setUp()
        UserDefaults.standard.removeObject(forKey: favoritesKey)
    }

    override func tearDown() {
        UserDefaults.standard.removeObject(forKey: favoritesKey)
        super.tearDown()
    }

    func testCorruptedFavoritesDataDoesNotCrashApp() async {
        UserDefaults.standard.set(Data("not valid json".utf8), forKey: favoritesKey)

        let service = await MainActor.run { BrowseFavoritesService() }
        let count = await MainActor.run { service.favorites.count }

        // Should start with an empty list, not crash.
        XCTAssertEqual(count, 0,
                       "Service should start with empty favorites when stored data is corrupt")
    }

    func testFavoritesRoundTrip() async {
        let service = await MainActor.run { BrowseFavoritesService() }
        await MainActor.run { service.add(name: "Wisconsin", regionType: .us, sortOrder: .nameAZ) }

        let reloaded = await MainActor.run { BrowseFavoritesService() }
        let count = await MainActor.run { reloaded.favorites.count }
        let name = await MainActor.run { reloaded.favorites.first?.name }

        XCTAssertEqual(count, 1, "Favourite should persist across service instances")
        XCTAssertEqual(name, "Wisconsin")
    }
}

// MARK: - AppSettings Version Encoding Tests (CR-1)

final class AppSettingsVersionTests: XCTestCase {

    // The version gate in SettingsManager reads settingsVersion from the stored JSON.
    // It is only meaningful if encode(to:) actually writes the key — regression guard for CR-1.
    func testSettingsVersionIsEncoded() throws {
        let data = try JSONEncoder().encode(AppSettings())
        let json = try XCTUnwrap(
            try JSONSerialization.jsonObject(with: data) as? [String: Any],
            "Encoded settings should be a JSON object"
        )
        let storedVersion = try XCTUnwrap(
            json["settingsVersion"] as? Int,
            "encode(to:) must write settingsVersion so the version-mismatch reset can fire"
        )
        XCTAssertEqual(storedVersion, AppSettings.currentVersion,
                       "Freshly encoded settings should carry the current version")
    }

    // settingsVersion must survive a full encode/decode round-trip.
    func testSettingsVersionRoundTrips() throws {
        let data = try JSONEncoder().encode(AppSettings())
        let decoded = try JSONDecoder().decode(AppSettings.self, from: data)
        XCTAssertEqual(decoded.settingsVersion, AppSettings.currentVersion)
    }

    // A legacy blob with no settingsVersion key (all existing users) must still decode
    // — without wiping settings — defaulting to the current version.
    func testLegacyBlobWithoutVersionDecodesToCurrent() throws {
        let data = try JSONEncoder().encode(AppSettings())
        var json = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        json.removeValue(forKey: "settingsVersion")
        let strippedData = try JSONSerialization.data(withJSONObject: json)

        let decoded = try JSONDecoder().decode(AppSettings.self, from: strippedData)
        XCTAssertEqual(decoded.settingsVersion, AppSettings.currentVersion,
                       "A versionless legacy blob should decode as the current version, not crash")
    }
}

// MARK: - Safe Array Access Tests (CR-3)

final class SafeArrayAccessTests: XCTestCase {

    func testValueAtReturnsElementInRange() {
        let arr: [Double?] = [10.0, 20.0, 30.0]
        XCTAssertEqual(arr.value(at: 0), 10.0)
        XCTAssertEqual(arr.value(at: 2), 30.0)
    }

    func testValueAtReturnsNilOutOfRange() {
        let arr: [Double?] = [10.0]
        XCTAssertNil(arr.value(at: 1), "Out-of-range index must return nil, not trap")
        XCTAssertNil(arr.value(at: 15), "Far-out-of-range index (e.g. a partial daily response) must return nil")
    }

    func testValueAtReturnsNilForNegativeIndex() {
        let arr: [Double?] = [10.0]
        XCTAssertNil(arr.value(at: -1))
    }

    func testValueAtOnEmptyArray() {
        let arr: [String?] = []
        XCTAssertNil(arr.value(at: 0), "Empty companion array (shorter than the master) must not trap")
    }

    func testValueAtPreservesStoredNil() {
        let arr: [Double?] = [nil, 5.0]
        // Element exists but is nil — value(at:) returns that nil, distinct from out-of-range nil.
        XCTAssertNil(arr.value(at: 0))
        XCTAssertEqual(arr.value(at: 1), 5.0)
    }
}

// MARK: - TTLCache Tests (review finding 4)

final class TTLCacheTests: XCTestCase {

    func testReturnsValueWithinTTL() {
        let cache = TTLCache<String, Int>(ttl: 100)
        cache.set(42, for: "a")
        XCTAssertEqual(cache.value(for: "a"), 42)
    }

    func testMissingKeyReturnsNil() {
        let cache = TTLCache<String, Int>(ttl: 100)
        XCTAssertNil(cache.value(for: "absent"))
    }

    func testExpiredEntryReturnsNil() {
        // ttl 0 → any entry is already older than its window.
        let cache = TTLCache<String, String>(ttl: 0)
        cache.set("stale", for: "k")
        XCTAssertNil(cache.value(for: "k"), "Entry past its TTL must not be served")
    }

    func testOverwriteRefreshesValue() {
        let cache = TTLCache<String, Int>(ttl: 100)
        cache.set(1, for: "k")
        cache.set(2, for: "k")
        XCTAssertEqual(cache.value(for: "k"), 2)
    }
}

// MARK: - Alert Fetch Failure-vs-Empty Tests (product review #1)

/// Stubs the network so alert fetches can be driven deterministically.
final class StubURLProtocol: URLProtocol {
    // Serialized by XCTest's serial test execution; reset in tearDown.
    static var handler: ((URLRequest) throws -> (HTTPURLResponse, Data))?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let handler = StubURLProtocol.handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        do {
            let (response, data) = try handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }
    override func stopLoading() {}
}

final class AlertFetchTests: XCTestCase {

    private let usCity = City(name: "Testville", state: "KS", country: "United States",
                              latitude: 39.0, longitude: -98.0)

    private func stubbedSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubURLProtocol.self]
        return URLSession(configuration: config)
    }

    override func tearDown() {
        StubURLProtocol.handler = nil
        super.tearDown()
    }

    // A server error must THROW so the UI shows "couldn't check for alerts" — never a false
    // "No active alerts". This is the core of product-review fix #1.
    func testServerErrorThrowsInsteadOfReportingNoAlerts() async {
        StubURLProtocol.handler = { req in
            (HTTPURLResponse(url: req.url!, statusCode: 503, httpVersion: nil, headerFields: nil)!, Data())
        }
        let service = await MainActor.run { WeatherService() }
        await MainActor.run { service.alertsURLSession = stubbedSession() }
        do {
            _ = try await service.fetchNWSAlerts(for: usCity)
            XCTFail("A 503 must throw (couldn't check), not resolve to an empty 'no alerts' list")
        } catch {
            // expected
        }
    }

    // A network failure (no connectivity) must likewise throw.
    func testNetworkFailureThrows() async {
        StubURLProtocol.handler = { _ in throw URLError(.notConnectedToInternet) }
        let service = await MainActor.run { WeatherService() }
        await MainActor.run { service.alertsURLSession = stubbedSession() }
        do {
            _ = try await service.fetchNWSAlerts(for: usCity)
            XCTFail("A network failure must throw so the UI can distinguish it from 'no alerts'")
        } catch {
            // expected
        }
    }

    // A genuine empty 200 response IS "no active alerts" and must NOT throw.
    func testEmptySuccessReturnsNoAlerts() async throws {
        StubURLProtocol.handler = { req in
            (HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!,
             Data(#"{"features":[]}"#.utf8))
        }
        let service = await MainActor.run { WeatherService() }
        await MainActor.run { service.alertsURLSession = stubbedSession() }
        let alerts = try await service.fetchNWSAlerts(for: usCity)
        XCTAssertTrue(alerts.isEmpty, "An empty 200 is a genuine 'no active alerts', not a failure")
    }
}

// MARK: - Alert Coverage Tests

/// A city no alert service covers must throw notCovered, never return an empty "no alerts" list.
final class AlertCoverageTests: XCTestCase {

    override func tearDown() {
        StubURLProtocol.handler = nil
        super.tearDown()
    }

    private func city(_ name: String, _ country: String) -> City {
        City(name: name, state: nil, country: country, latitude: 0, longitude: 0)
    }

    @MainActor
    private func assertNotCovered(_ city: City, line: UInt = #line) async {
        do {
            _ = try await WeatherService().fetchNWSAlerts(for: city)
            XCTFail("\(city.name) has no alert service and must not resolve to 'no alerts'", line: line)
        } catch WeatherService.AlertFetchError.notCovered {
            // expected
        } catch {
            XCTFail("Expected notCovered, got \(error)", line: line)
        }
    }

    // An empty WeatherKit list is "no alerts" only where WeatherKit says it has alert data.
    func testEmptyWeatherKitAnswerDependsOnAvailability() {
        XCTAssertNil(WeatherService.meaningOfNoAlerts(.available))
        guard case .notCovered? = WeatherService.meaningOfNoAlerts(.unsupported) else {
            return XCTFail("unsupported must be notCovered")
        }
        guard case .unavailable? = WeatherService.meaningOfNoAlerts(.temporarilyUnavailable) else {
            return XCTFail("temporarilyUnavailable must be a failed check")
        }
        guard case .unavailable? = WeatherService.meaningOfNoAlerts(.unknown) else {
            return XCTFail("unknown must be a failed check")
        }
    }

    @MainActor
    func testInternationalAlertsTurnedOffThrowsNotCovered() async {
        let flags = FeatureFlags.shared
        let saved = flags.weatherKitAlertsEnabled
        defer { flags.weatherKitAlertsEnabled = saved }
        flags.weatherKitAlertsEnabled = false
        await assertNotCovered(city("London", "United Kingdom"))
    }

    @MainActor
    func testUSTerritoriesAreCheckedWithNWS() async throws {
        StubURLProtocol.handler = { req in
            XCTAssertEqual(req.url?.host, "api.weather.gov")
            return (HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!,
                    Data(#"{"features":[]}"#.utf8))
        }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubURLProtocol.self]
        let service = WeatherService()
        service.alertsURLSession = URLSession(configuration: config)
        let alerts = try await service.fetchNWSAlerts(for: city("San Juan", "Puerto Rico"))
        XCTAssertTrue(alerts.isEmpty)
    }

    /// checkAlerts with an empty alert list and the given number of land zones at the point.
    @MainActor
    private func checkAlerts(landZones: String, zoneStatus: Int = 200) async throws -> [WeatherAlert] {
        StubURLProtocol.handler = { req in
            let isZones = req.url!.path == "/zones"
            return (HTTPURLResponse(url: req.url!, statusCode: isZones ? zoneStatus : 200,
                                    httpVersion: nil, headerFields: nil)!,
                    Data((isZones ? "{\"features\":\(landZones)}" : "{\"features\":[]}").utf8))
        }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubURLProtocol.self]
        let service = WeatherService()
        service.alertsURLSession = URLSession(configuration: config)
        return try await service.checkAlerts(for: city("South Beach", "United States"))
    }

    /// Alerts over the water and on land are both shown, one at both only once, and either
    /// request failing is a failed check.
    @MainActor
    func testPlacePinnedOverWaterIsCheckedThereAndOnLand() async throws {
        let bridge = try XCTUnwrap(CityDataService().placeCategories.flatMap(\.places)
            .first { $0.name == "Brooklyn Bridge" })
        let pin = "\(bridge.latitude),\(bridge.longitude)"
        let landLatitude = try XCTUnwrap(bridge.alertLatitude)
        let landLongitude = try XCTUnwrap(bridge.alertLongitude)
        let land = "\(landLatitude),\(landLongitude)"
        func alert(_ id: String) -> String {
            "{\"properties\":{\"id\":\"\(id)\",\"event\":\"\(id)\",\"severity\":\"Severe\",\"headline\":\"\(id)\","
                + "\"description\":\"d\",\"instruction\":null,\"areaDesc\":\"A\"}}"
        }
        let lists = [pin: [alert("Gale"), alert("Flood")], land: [alert("Flood"), alert("Heat")]]
        func service(failing: String?) -> WeatherService {
            StubURLProtocol.handler = { req in
                let point = URLComponents(url: req.url!, resolvingAgainstBaseURL: false)?
                    .queryItems?.first { $0.name == "point" }?.value ?? ""
                let features = (lists[point] ?? []).joined(separator: ",")
                return (HTTPURLResponse(url: req.url!, statusCode: point == failing ? 503 : 200,
                                        httpVersion: nil, headerFields: nil)!,
                        Data("{\"features\":[\(features)]}".utf8))
            }
            let config = URLSessionConfiguration.ephemeral
            config.protocolClasses = [StubURLProtocol.self]
            let service = WeatherService()
            service.alertsURLSession = URLSession(configuration: config)
            return service
        }

        let alerts = try await service(failing: nil).checkAlerts(for: bridge.toCity())
        XCTAssertEqual(alerts.map(\.id), ["Gale", "Flood", "Heat"])

        for down in [pin, land] {
            do {
                _ = try await service(failing: down).checkAlerts(for: bridge.toCity())
                XCTFail("A failed request for \(down) must be a failed check")
            } catch WeatherService.AlertFetchError.badStatus(let status) {
                XCTAssertEqual(status, 503)
            }
        }
    }

    @MainActor
    func testEmptyAnswerOverLandIsNoAlerts() async throws {
        let alerts = try await checkAlerts(landZones: #"[{"id":"zone"}]"#)
        XCTAssertTrue(alerts.isEmpty)
    }

    @MainActor
    func testEmptyAnswerOverSeaOnlyIsAFailedCheck() async {
        do {
            _ = try await checkAlerts(landZones: "[]")
            XCTFail("Only the sea was checked, so this must not resolve to 'no alerts'")
        } catch {
            // expected
        }
    }

    @MainActor
    func testFailedLandCheckIsAFailedCheck() async {
        do {
            _ = try await checkAlerts(landZones: "[]", zoneStatus: 503)
            XCTFail("A failed land check must not resolve to 'no alerts'")
        } catch {
            // expected
        }
    }
}

// MARK: - Wind-Derived Movement Tests

/// Wind direction is where the wind blows FROM. These pin that down: movement was once reversed.
final class WeatherMovementTests: XCTestCase {

    private func movement(wind: Double, bearing: Double, speed: Double = 20)
        -> WeatherMovementAnalyzer.MovementDirection {
        WeatherMovementAnalyzer.analyzeMovement(
            windDirection: wind, windSpeed: speed, bearingToLocation: bearing).direction
    }

    func testWeatherUpwindApproachesAndDownwindRecedes() {
        for bearing in stride(from: 0.0, to: 360.0, by: 45.0) {
            let opposite = (bearing + 180).truncatingRemainder(dividingBy: 360)
            XCTAssertEqual(movement(wind: bearing, bearing: bearing), .approaching, "bearing \(bearing)")
            XCTAssertEqual(movement(wind: opposite, bearing: bearing), .receding, "bearing \(bearing)")
        }
    }

    func testAcrossNorthCrosswindAndCalm() {
        XCTAssertEqual(movement(wind: 350, bearing: 10), .approaching)
        XCTAssertEqual(movement(wind: 10, bearing: 350), .approaching)
        XCTAssertEqual(movement(wind: 360, bearing: 0), .approaching)
        XCTAssertEqual(movement(wind: 0, bearing: 270), .parallel)
        XCTAssertEqual(movement(wind: 270, bearing: 270, speed: 4), .calm)
    }

    func testPrecipitationComesFromUpwindAndMovesDownwind() {
        XCTAssertEqual(RadarService.upwindDirection(windFrom: 270), "west")
        XCTAssertEqual(RadarService.downwindDirection(windFrom: 270), "East")
        XCTAssertEqual(RadarService.upwindDirection(windFrom: 350), "north")
        XCTAssertEqual(RadarService.downwindDirection(windFrom: 350), "South")
    }
}

// MARK: - BrowseSortOrder Model Tests

final class BrowseSortOrderModelTests: XCTestCase {

    // BrowseSortOrder lives in the Models layer — confirm it can be encoded/decoded
    // without importing any View type.
    func testBrowseSortOrderEncodingRoundTrip() throws {
        let original = BrowseSortOrder.northSouth

        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(BrowseSortOrder.self, from: data)

        XCTAssertEqual(decoded, original,
                       "BrowseSortOrder should survive JSON encode/decode round-trip")
    }

    func testAllCasesHaveValidSystemImages() {
        for order in BrowseSortOrder.allCases {
            XCTAssertFalse(order.systemImage.isEmpty,
                           "\(order.rawValue) should have a non-empty system image name")
        }
    }
}
