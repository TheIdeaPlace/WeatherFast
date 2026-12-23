//
//  ForecastAgreementTests.swift
//  FastWeatherTests
//
//  Four ways the app's own forecast used to disagree with the National Weather Service's: the
//  wind's unit, which night a low belongs to, rain on a day with snow, and words Apple Weather
//  didn't use. Nothing here uses the network.
//

import XCTest
#if canImport(WeatherKit)
import WeatherKit
#endif
@testable import WeatherFast

// MARK: - Wind

final class WindTextTests: XCTestCase {
    func testKilometersAreConvertedToTheUnitNamed() {
        // 15 and 25 mph. This read "24 mph S, gusts 40 mph".
        XCTAssertEqual(formatWind(kmh: 24.14, gustsKmh: 40.23, direction: 180, unit: .mph), "15 mph S, gusts 25 mph")
        XCTAssertEqual(formatWind(kmh: 24.14, gustsKmh: 40.23, direction: 180, unit: .kmh), "24 km/h S, gusts 40 km/h")
        XCTAssertEqual(formatWind(kmh: 36, gustsKmh: 54, direction: 270, unit: .ms), "10 m/s W, gusts 15 m/s")
    }

    func testNoGustsWhenTheyAreNoStronger() {
        XCTAssertEqual(formatWind(kmh: 24.14, gustsKmh: 24.14, direction: 0, unit: .mph), "15 mph N")
    }
}

// MARK: - Lows

final class NightLowTests: XCTestCase {
    /// Every hour of `days`, at 10 degrees except where `other` says.
    private func hours(_ days: [String], other: [String: Double]) -> (times: [String?], temperatures: [Double?]) {
        let times = days.flatMap { day in (0...23).map { day + String(format: "T%02d:00", $0) } }
        return (times, times.map { other[$0] ?? 10 })
    }

    func testLowIsTheComingNightsNotTheLastOnes() {
        // The morning of the 23rd was colder than the night of the 23rd will be.
        let (times, temperatures) = hours(["2026-12-23", "2026-12-24"],
                                          other: ["2026-12-23T05:00": -9, "2026-12-24T07:00": -3])
        XCTAssertEqual(NightLow.lows(times: times, temperatures: temperatures), [-3, nil])
    }

    func testNightRunsFromSevenToEight() {
        let days = ["2026-12-23", "2026-12-24"]
        func low(at time: String) -> Double? {
            let (times, temperatures) = hours(days, other: [time: 1])
            return NightLow.lows(times: times, temperatures: temperatures)[0]
        }
        XCTAssertEqual(low(at: "2026-12-23T18:00"), 10)
        XCTAssertEqual(low(at: "2026-12-23T19:00"), 1)
        XCTAssertEqual(low(at: "2026-12-24T08:00"), 1)
        XCTAssertEqual(low(at: "2026-12-24T09:00"), 10)
    }

    func testANightWithAnHourMissingKeepsTheDaysOwnLow() {
        var (times, temperatures) = hours(["2026-12-23", "2026-12-24", "2026-12-25"], other: ["2026-12-25T02:00": -7])
        temperatures[22] = nil
        XCTAssertEqual(NightLow.replacing([1, 2, 3], times: times, temperatures: temperatures), [1, -7, 3])
        times[23] = nil
        XCTAssertEqual(NightLow.replacing([1, 2, 3], times: times, temperatures: temperatures), [1, -7, 3])
        XCTAssertEqual(NightLow.replacing([1, 2, 3], times: nil, temperatures: nil), [1, 2, 3])
    }

    func testAReplyGetsNightLowsAndNothingElseChanges() throws {
        let (times, temperatures) = hours(["2026-12-23", "2026-12-24"], other: ["2026-12-24T03:00": -5.5])
        let json: [String: Any] = [
            "utc_offset_seconds": -21600,
            "current": ["temperature_2m": 3.0, "weather_code": 3, "cloud_cover": 90],
            "daily": ["temperature_2m_max": [12.5, 4.0], "temperature_2m_min": [8.0, -6.0],
                      "rain_sum": [7.0, 0.0], "wind_speed_10m_max": [30.0, 20.0]],
            "hourly": ["time": times.map { $0! }, "temperature_2m": temperatures.map { $0! }]
        ]
        let data = try JSONSerialization.data(withJSONObject: json)
        let reply = try JSONDecoder().decode(WeatherResponse.self, from: data).withNightLows()
        XCTAssertEqual(reply.daily?.temperature2mMin, [-5.5, -6])
        XCTAssertEqual(reply.daily?.temperature2mMax, [12.5, 4])
        XCTAssertEqual(reply.daily?.rainSum, [7, 0])
        XCTAssertEqual(reply.daily?.windSpeed10mMax, [30, 20])
        XCTAssertEqual(reply.hourly?.time?.count, 48)
        XCTAssertEqual(reply.utcOffsetSeconds, -21600)
    }
}

// MARK: - Rain and snow on one day

final class PrecipitationWordingTests: XCTestCase {
    /// A day whose hours are wet as listed: the hour, its condition and its snow in cm.
    private func day(_ wet: [(hour: Int, code: Int, snow: Double)]) -> WeatherData.HourlyWeather {
        var codes = [Int?](repeating: 3, count: 24)
        var amounts = [Double?](repeating: 0, count: 24)
        var snow = amounts
        var chances = [Int?](repeating: 10, count: 24)
        for item in wet {
            codes[item.hour] = item.code
            amounts[item.hour] = 1.5
            snow[item.hour] = item.snow
            chances[item.hour] = 80
        }
        return WeatherData.HourlyWeather(
            time: (0...23).map { String(format: "2026-12-23T%02d:00", $0) }, temperature2m: nil, weatherCode: codes,
            precipitation: amounts, relativeHumidity2m: nil, windSpeed10m: nil, cloudCover: nil,
            precipitationProbability: chances, uvIndex: nil, windGusts10m: nil, dewPoint2m: nil, snowfall: snow)
    }

    private func timing(_ wet: [(hour: Int, code: Int, snow: Double)]) -> String? {
        PrecipitationTiming.text(for: day(wet), hours: Array(0...23))
    }

    private let rain = WeatherCode.rain.rawValue
    private let snow = WeatherCode.snow.rawValue

    func testRainThatTurnsToSnowIsNotAllSnow() {
        let text = timing([(13, rain, 0), (14, rain, 0), (15, rain, 0), (16, snow, 0.4)])
        XCTAssertEqual(text, "Rain most likely 1 PM–4 PM, changing to snow around 4 PM")
        let long = timing((6...15).map { ($0, $0 < 14 ? rain : snow, 0) })
        XCTAssertEqual(long, "Rain expected throughout the day, changing to snow around 2 PM")
    }

    func testOneKindOrBothMixed() {
        XCTAssertEqual(timing([(13, rain, 0), (14, rain, 0)]), "Rain most likely 1 PM–2 PM")
        XCTAssertEqual(timing([(20, snow, 0.5)]), "Snow most likely around 8 PM")
        XCTAssertEqual(timing([(13, rain, 0), (14, snow, 0.2), (15, rain, 0)]), "Rain and snow most likely 1 PM–3 PM")
        XCTAssertNil(timing([]))
    }

    func testRainAndSnowInSeparateSpells() {
        XCTAssertEqual(timing([(1, rain, 0), (2, rain, 0), (3, rain, 0), (20, snow, 0.3), (21, snow, 0.3)]),
                       "Rain most likely 1 AM–3 AM, then snow 8 PM–9 PM")
        XCTAssertEqual(timing(((1...4).map { ($0, rain, 0) }) + ((19...22).map { ($0, snow, 0.3) })),
                       "Rain most likely 1 AM–4 AM, then snow 7 PM–10 PM")
    }

    func testTwoSpellsAndLater() {
        XCTAssertEqual(timing([(3, rain, 0), (9, rain, 0), (17, rain, 0)]),
                       "Rain most likely around 3 AM and around 9 AM and later")
    }

    func testAmountsDecideWhenTheConditionIsDry() {
        XCTAssertEqual(timing([(13, 3, 0.3)]), "Snow most likely around 1 PM")
        XCTAssertEqual(timing([(13, 3, 0)]), "Rain most likely around 1 PM")
    }

    func testAnHourGivesRainAndSnowWhenThereIsEnoughOfBoth() {
        func hour(_ precipitation: Double, _ snowfall: Double?, _ unit: PrecipitationUnit = .inches) -> HourAmounts {
            HourAmounts(precipitation: precipitation, snowfall: snowfall, unit: unit)
        }
        // 0.7 cm of snow is 1 mm of the total
        XCTAssertEqual(hour(3, 0.7).snow, 0.7)
        XCTAssertEqual(hour(3, 0.7).rain ?? 0, 2, accuracy: 0.001)
        XCTAssertNil(hour(1.2, 0.7).rain)
        // A trace leaves the rain alone, but 0.1 cm isn't a trace to someone who reads centimeters
        XCTAssertEqual(hour(3, 0.1), hour(3, nil))
        XCTAssertEqual(hour(3, 0.1).rain, 3)
        XCTAssertEqual(hour(0.2, 0.1, .millimeters).snow, 0.1)
        XCTAssertNil(hour(0, nil).rain)
    }

    private func daily(rain: Double?, snow: Double?) -> WeatherData.DailyWeather {
        WeatherData.DailyWeather(
            temperature2mMax: [5], temperature2mMin: [0], sunrise: nil, sunset: nil, weatherCode: nil,
            precipitationSum: nil, rainSum: [rain], snowfallSum: [snow], precipitationProbabilityMax: nil,
            uvIndexMax: nil, daylightDuration: nil, sunshineDuration: nil, windSpeed10mMax: nil,
            windDirectionDominant: nil, apparentTemperatureMax: nil, apparentTemperatureMin: nil)
    }

    func testRainIsKeptBesideSnowAndATraceOfSnowDoesNotCount() {
        let both = daily(rain: 8, snow: 1.2)
        XCTAssertEqual(both.measurableSnow(at: 0), 1.2)
        XCTAssertEqual(both.rainBesideSnow(at: 0), 8)

        let trace = daily(rain: 8, snow: 0.05)
        XCTAssertNil(trace.measurableSnow(at: 0))
        XCTAssertNil(trace.rainBesideSnow(at: 0))

        XCTAssertNil(daily(rain: 0.2, snow: 3).rainBesideSnow(at: 0))
        XCTAssertNil(both.measurableSnow(at: 1))
    }

    func testShowersCountAsRain() {
        var day = daily(rain: 1, snow: 2)
        XCTAssertNil(day.rainBesideSnow(at: 0))
        day.showersSum = [4]
        XCTAssertEqual(day.rainBesideSnow(at: 0), 5)
        XCTAssertNil(daily(rain: 0, snow: 0).rain(at: 0))
    }
}

// MARK: - The city list's own fetch

final class LightFetchTests: XCTestCase {
    /// The quick fetch asks for hourly temperatures to work out the low, then drops them, because
    /// an entry with hourly data counts as a full fetch.
    @MainActor
    func testKeepsTheNightLowAndBothAmountsButNoHourlyData() async throws {
        let flags = FeatureFlags.shared
        let saved = (flags.weatherKitConditionsEnabled, flags.weatherKitForecastConditionsEnabled, flags.weatherKitSnowEnabled)
        flags.weatherKitConditionsEnabled = false
        flags.weatherKitForecastConditionsEnabled = false
        flags.weatherKitSnowEnabled = false
        // Coordinates no real city uses, so only this test's request reaches the stub.
        OpenMeteoStubProtocol.urlFilter = "latitude=12.6543"
        URLProtocol.registerClass(OpenMeteoStubProtocol.self)
        defer {
            URLProtocol.unregisterClass(OpenMeteoStubProtocol.self)
            OpenMeteoStubProtocol.urlFilter = nil
            (flags.weatherKitConditionsEnabled, flags.weatherKitForecastConditionsEnabled, flags.weatherKitSnowEnabled) = saved
        }

        let times = ["2026-12-23", "2026-12-24"].flatMap { day in (0...23).map { day + String(format: "T%02d:00", $0) } }
        let json: [String: Any] = [
            "utc_offset_seconds": -21600,
            "current": ["temperature_2m": 3.0, "weather_code": 63, "cloud_cover": 90],
            "daily": ["temperature_2m_max": [12.0, 4.0], "temperature_2m_min": [8.0, -6.0],
                      "precipitation_sum": [10.0, 0.0], "rain_sum": [6.0, 0.0], "showers_sum": [2.0, 0.0],
                      "snowfall_sum": [1.4, 0.0]],
            "hourly": ["time": times, "temperature_2m": times.map { $0 == "2026-12-24T04:00" ? -5.0 : 9.0 }]
        ]
        let body = String(decoding: try JSONSerialization.data(withJSONObject: json), as: UTF8.self)
        OpenMeteoStubProtocol.script([.init(status: 200, body: body)])

        let service = WeatherFast.WeatherService() // WeatherKit has one too
        let city = City(id: UUID(), name: "Madison", state: "Wisconsin", country: "United States",
                        latitude: 12.6543, longitude: -65.4321)
        await service.fetchWeatherForDate(for: city, dateOffset: 0, includeHourly: false)

        let weather = try XCTUnwrap(service.weatherCache[WeatherCacheKey(cityId: city.id, dateOffset: 0)])
        XCTAssertEqual(weather.daily?.temperature2mMin, [-5, -6])
        XCTAssertNil(weather.hourly)
        XCTAssertEqual(weather.listSnowfall, 1.4)
        XCTAssertEqual(weather.daily?.rainBesideSnow(at: 0), 8)
    }
}

// MARK: - The low's name

final class LowNameTests: XCTestCase {
    func testTheComingNightIsNamedWhileTheLastOneIsStillGoing() throws {
        let json = #"{"current": {"temperature_2m": 3, "weather_code": 3, "cloud_cover": 90}, "utc_offset_seconds": -21600}"#
        let reply = try JSONDecoder().decode(WeatherResponse.self, from: Data(json.utf8))
        let weather = WeatherData(current: reply.current, daily: nil, hourly: nil, utcOffsetSeconds: reply.utcOffsetSeconds)
        func name(at time: String) throws -> String {
            weather.todaysLowName(at: try XCTUnwrap(ISO8601DateFormatter().date(from: time)))
        }
        XCTAssertEqual(try name(at: "2026-12-22T23:50:00-06:00"), "Low tonight")
        XCTAssertEqual(try name(at: "2026-12-23T01:00:00-06:00"), "Low Wednesday night")
        XCTAssertEqual(try name(at: "2026-12-23T06:00:00-06:00"), "Low tonight")
    }

    func testDataFromBeforeMidnightIsStillAboutThisNight() throws {
        let json = #"""
            {"current": {"temperature_2m": 3, "weather_code": 3, "cloud_cover": 90}, "utc_offset_seconds": -21600,
             "daily": {"temperature_2m_max": [5], "temperature_2m_min": [1], "sunrise": ["2026-12-22T07:19"]}}
            """#
        let reply = try JSONDecoder().decode(WeatherResponse.self, from: Data(json.utf8))
        let weather = WeatherData(current: reply.current, daily: reply.daily, hourly: nil, utcOffsetSeconds: reply.utcOffsetSeconds)
        let justAfterMidnight = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-23T00:03:00-06:00"))
        XCTAssertEqual(weather.todaysLowName(at: justAfterMidnight), "Low tonight")
    }
}

// MARK: - Apple Weather's words

final class AppleConditionWordsTests: XCTestCase {
    #if canImport(WeatherKit)
    func testNoStrengthIsAdded() {
        let words: [(WeatherCondition, String)] = [
            (.rain, "Rain"), (.heavyRain, "Heavy rain"), (.mostlyCloudy, "Mostly cloudy"), (.cloudy, "Cloudy"),
            (.clear, "Clear"), (.mostlyClear, "Mostly clear"), (.scatteredThunderstorms, "Scattered thunderstorms"),
            (.snow, "Snow"), (.heavySnow, "Heavy snow"), (.flurries, "Snow flurries"), (.drizzle, "Drizzle"),
            (.sleet, "Sleet"), (.wintryMix, "Wintry mix"), (.freezingRain, "Freezing rain")
        ]
        for (condition, text) in words {
            XCTAssertEqual(WeatherCode(weatherKitCondition: condition)?.description, text)
        }
    }
    #endif

    func testChanceGoesWithWetConditionsOnly() {
        XCTAssertEqual(WeatherCode.rain.description(precipitationProbability: 70), "70% Rain")
        XCTAssertEqual(WeatherCode.mostlyCloudy.description(precipitationProbability: 70), "Mostly cloudy")
        XCTAssertNil(WeatherCode.mostlyCloudy.precipitationKind)
        XCTAssertNil(WeatherCode.fog.precipitationKind)
        XCTAssertEqual(WeatherCode.thunderstorm.precipitationKind, .rain)
        XCTAssertEqual(WeatherCode.flurries.precipitationKind, .snow)
    }
}
