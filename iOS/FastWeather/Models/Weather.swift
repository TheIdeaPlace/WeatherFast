//
//  Weather.swift
//  Fast Weather
//
//  Weather data models
//

import Foundation
#if canImport(WeatherKit)
import WeatherKit
#endif

// WMO Weather interpretation codes
enum WeatherCode: Int, Codable {
    case clearSky = 0
    case mainlyClear = 1
    case partlyCloudy = 2
    case overcast = 3
    case fog = 45
    case depositingRimeFog = 48
    case lightDrizzle = 51
    case moderateDrizzle = 53
    case denseDrizzle = 55
    case lightFreezingDrizzle = 56
    case denseFreezingDrizzle = 57
    case slightRain = 61
    case moderateRain = 63
    case heavyRain = 65
    case lightFreezingRain = 66
    case heavyFreezingRain = 67
    case slightSnowFall = 71
    case moderateSnowFall = 73
    case heavySnowFall = 75
    case snowGrains = 77
    case slightRainShowers = 80
    case moderateRainShowers = 81
    case violentRainShowers = 82
    case slightSnowShowers = 85
    case heavySnowShowers = 86
    case thunderstorm = 95
    case thunderstormWithSlightHail = 96
    case thunderstormWithHeavyHail = 99

    // Not WMO codes: Apple Weather's conditions, in its own words. The nearest WMO code often adds
    // a strength Apple didn't give, so its "Rain" was read out as "Moderate rain".
    case clear = 1000
    case mostlyClear = 1001
    case mostlyCloudy = 1003
    case cloudy = 1004
    case drizzle = 1051
    case freezingDrizzle = 1056
    case rain = 1061
    case freezingRain = 1066
    case sleet = 1067
    case wintryMix = 1068
    case snow = 1071
    case blowingSnow = 1072
    case blizzard = 1075
    case heavySnow = 1076
    case flurries = 1077
    case sunShowers = 1080
    case thunderstorms = 1095
    case isolatedThunderstorms = 1096
    case scatteredThunderstorms = 1097
    case strongStorms = 1098

    var description: String {
        switch self {
        case .clearSky: return "Clear sky"
        case .mainlyClear: return "Mainly clear"
        case .partlyCloudy: return "Partly cloudy"
        case .overcast: return "Overcast"
        case .fog: return "Fog"
        case .depositingRimeFog: return "Depositing rime fog"
        case .lightDrizzle: return "Light drizzle"
        case .moderateDrizzle: return "Moderate drizzle"
        case .denseDrizzle: return "Dense drizzle"
        case .lightFreezingDrizzle: return "Light freezing drizzle"
        case .denseFreezingDrizzle: return "Dense freezing drizzle"
        case .slightRain: return "Slight rain"
        case .moderateRain: return "Moderate rain"
        case .heavyRain: return "Heavy rain"
        case .lightFreezingRain: return "Light freezing rain"
        case .heavyFreezingRain: return "Heavy freezing rain"
        case .slightSnowFall: return "Slight snow fall"
        case .moderateSnowFall: return "Moderate snow fall"
        case .heavySnowFall: return "Heavy snow fall"
        case .snowGrains: return "Snow grains"
        case .slightRainShowers: return "Slight rain showers"
        case .moderateRainShowers: return "Moderate rain showers"
        case .violentRainShowers: return "Violent rain showers"
        case .slightSnowShowers: return "Slight snow showers"
        case .heavySnowShowers: return "Heavy snow showers"
        case .thunderstorm: return "Thunderstorm"
        case .thunderstormWithSlightHail: return "Thunderstorm with slight hail"
        case .thunderstormWithHeavyHail: return "Thunderstorm with heavy hail"
        case .clear: return "Clear"
        case .mostlyClear: return "Mostly clear"
        case .mostlyCloudy: return "Mostly cloudy"
        case .cloudy: return "Cloudy"
        case .drizzle: return "Drizzle"
        case .freezingDrizzle: return "Freezing drizzle"
        case .rain: return "Rain"
        case .freezingRain: return "Freezing rain"
        case .sleet: return "Sleet"
        case .wintryMix: return "Wintry mix"
        case .snow: return "Snow"
        case .blowingSnow: return "Blowing snow"
        case .blizzard: return "Blizzard"
        case .heavySnow: return "Heavy snow"
        case .flurries: return "Snow flurries"
        case .sunShowers: return "Sun showers"
        case .thunderstorms: return "Thunderstorms"
        case .isolatedThunderstorms: return "Isolated thunderstorms"
        case .scatteredThunderstorms: return "Scattered thunderstorms"
        case .strongStorms: return "Strong storms"
        }
    }

    /// True for conditions that describe falling precipitation (drizzle, rain, freezing precip,
    /// snow, showers, thunderstorm). Clear/cloudy/fog return false, so a precipitation
    /// probability is never attached to a dry label like "40% Overcast".
    var involvesPrecipitation: Bool {
        switch self {
        case .clearSky, .mainlyClear, .partlyCloudy, .overcast, .fog, .depositingRimeFog,
             .clear, .mostlyClear, .mostlyCloudy, .cloudy:
            return false
        default:
            return true
        }
    }

    /// Condition label prefixed with the precipitation probability for precipitation-type
    /// conditions, e.g. "40% Thunderstorm". A forecast condition is a chance, not a certainty;
    /// showing the probability keeps the label honest and generalizes across every precipitation
    /// condition (rain, snow, showers, …), not just thunderstorms. Dry conditions, or a nil/zero
    /// probability, return the bare description.
    func description(precipitationProbability probability: Int?) -> String {
        guard involvesPrecipitation, let probability, probability > 0 else { return description }
        return "\(probability)% \(description)"
    }

    var systemImageName: String {
        return systemImageName(isDay: true)
    }

    func systemImageName(isDay: Bool) -> String {
        switch self {
        case .clearSky, .mainlyClear, .clear, .mostlyClear:
            return isDay ? "sun.max.fill" : "moon.stars.fill"
        case .partlyCloudy:
            return isDay ? "cloud.sun.fill" : "cloud.moon.fill"
        case .overcast, .mostlyCloudy, .cloudy:
            return "cloud.fill"
        case .fog, .depositingRimeFog:
            return "cloud.fog.fill"
        case .lightDrizzle, .moderateDrizzle, .denseDrizzle, .drizzle:
            return "cloud.drizzle.fill"
        case .lightFreezingDrizzle, .denseFreezingDrizzle, .freezingDrizzle, .sleet, .wintryMix:
            return "cloud.sleet.fill"
        case .slightRain, .moderateRain, .heavyRain, .rain:
            return "cloud.rain.fill"
        case .lightFreezingRain, .heavyFreezingRain, .freezingRain:
            return "cloud.sleet.fill"
        case .slightSnowFall, .moderateSnowFall, .heavySnowFall, .snowGrains,
             .snow, .heavySnow, .blowingSnow, .blizzard, .flurries:
            return "cloud.snow.fill"
        case .slightRainShowers, .moderateRainShowers, .violentRainShowers, .sunShowers:
            return "cloud.heavyrain.fill"
        case .slightSnowShowers, .heavySnowShowers:
            return "cloud.snow.fill"
        case .thunderstorm, .thunderstormWithSlightHail, .thunderstormWithHeavyHail,
             .thunderstorms, .isolatedThunderstorms, .scatteredThunderstorms, .strongStorms:
            return "cloud.bolt.rain.fill"
        }
    }
}

#if canImport(WeatherKit)
extension WeatherCode {
    /// Best-effort map from a WeatherKit `WeatherCondition` to a weather code, in Apple's own words
    /// where WMO's would add a strength it didn't give.
    ///
    /// Returns `nil` for conditions with no reasonable WMO equivalent (haze, blowing dust,
    /// smoke, hot, frigid, breezy, windy, hail, tropical storm, hurricane) — callers keep the
    /// existing Open-Meteo code in that case, so the app never shows a *worse* label than before.
    /// WMO codes are day/night agnostic, so daylight is intentionally not consulted.
    /// Surfacing the unmapped conditions as their own labels is tracked as a separate
    /// enhancement (#74).
    @available(iOS 16.0, *)
    init?(weatherKitCondition condition: WeatherCondition) {
        switch condition {
        case .clear:                         self = .clear
        case .mostlyClear:                   self = .mostlyClear
        case .partlyCloudy:                  self = .partlyCloudy
        case .mostlyCloudy:                  self = .mostlyCloudy
        case .cloudy:                        self = .cloudy
        case .foggy:                         self = .fog
        case .drizzle:                       self = .drizzle
        case .freezingDrizzle:               self = .freezingDrizzle
        case .rain:                          self = .rain
        case .heavyRain:                     self = .heavyRain
        case .freezingRain:                  self = .freezingRain
        case .sleet:                         self = .sleet
        case .wintryMix:                     self = .wintryMix
        case .sunShowers:                    self = .sunShowers
        case .flurries, .sunFlurries:        self = .flurries
        case .snow:                          self = .snow
        case .blowingSnow:                   self = .blowingSnow
        case .heavySnow:                     self = .heavySnow
        case .blizzard:                      self = .blizzard
        case .thunderstorms:                 self = .thunderstorms
        case .isolatedThunderstorms:         self = .isolatedThunderstorms
        case .scatteredThunderstorms:        self = .scatteredThunderstorms
        case .strongStorms:                  self = .strongStorms
        default:
            // .hot, .frigid, .breezy, .windy, .haze, .smoky, .blowingDust, .hail,
            // .tropicalStorm, .hurricane, and any future cases → no WMO equivalent.
            return nil
        }
    }
}
#endif

struct WeatherData: Codable {
    let current: CurrentWeather
    let daily: DailyWeather?
    let hourly: HourlyWeather?
    /// UTC offset from the Open-Meteo response (seconds). Nil for historical/browse paths.
    let utcOffsetSeconds: Int?

    /// City-local timezone derived from the API response offset.
    /// Defaults to UTC when the offset is unavailable — never the device's local timezone, which
    /// would silently show a remote city's times in the wrong zone (M7).
    var timeZone: TimeZone {
        if let offset = utcOffsetSeconds, let tz = TimeZone(secondsFromGMT: offset) {
            return tz
        }
        return TimeZone(identifier: "UTC") ?? TimeZone(secondsFromGMT: 0)!
    }
    
    struct CurrentWeather: Codable {
        let temperature2m: Double
        let relativeHumidity2m: Int?
        let apparentTemperature: Double?
        let isDay: Int?
        let precipitation: Double?
        let rain: Double?
        let showers: Double?
        let snowfall: Double?
        let weatherCode: Int
        let cloudCover: Int
        let pressureMsl: Double?
        let windSpeed10m: Double?
        let windDirection10m: Int?
        let visibility: Double?
        let windGusts10m: Double?
        let uvIndex: Double?
        let dewpoint2m: Double?
        /// Additional dynamic values from My Data parameters not in the base model
        var myDataValues: [String: Double]?
        
        // Known keys that are decoded into named properties
        private static let knownKeys: Set<String> = [
            "temperature_2m", "relative_humidity_2m", "apparent_temperature",
            "is_day", "precipitation", "rain", "showers", "snowfall",
            "weather_code", "cloud_cover", "pressure_msl", "wind_speed_10m",
            "wind_direction_10m", "visibility", "wind_gusts_10m", "uv_index",
            "dewpoint_2m", "time", "interval"
        ]
        
        enum CodingKeys: String, CodingKey {
            case temperature2m = "temperature_2m"
            case relativeHumidity2m = "relative_humidity_2m"
            case apparentTemperature = "apparent_temperature"
            case isDay = "is_day"
            case precipitation
            case rain
            case showers
            case snowfall
            case weatherCode = "weather_code"
            case cloudCover = "cloud_cover"
            case pressureMsl = "pressure_msl"
            case windSpeed10m = "wind_speed_10m"
            case windDirection10m = "wind_direction_10m"
            case visibility
            case windGusts10m = "wind_gusts_10m"
            case uvIndex = "uv_index"
            case dewPoint2m = "dew_point_2m"
            case myDataValues
        }
        
        // Custom dynamic key for sweeping extra API fields
        private struct DynamicCodingKey: CodingKey {
            var stringValue: String
            init?(stringValue: String) { self.stringValue = stringValue }
            var intValue: Int? { nil }
            init?(intValue: Int) { nil }
        }
        
        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            temperature2m = try container.decode(Double.self, forKey: .temperature2m)
            relativeHumidity2m = try container.decodeIfPresent(Int.self, forKey: .relativeHumidity2m)
            apparentTemperature = try container.decodeIfPresent(Double.self, forKey: .apparentTemperature)
            isDay = try container.decodeIfPresent(Int.self, forKey: .isDay)
            precipitation = try container.decodeIfPresent(Double.self, forKey: .precipitation)
            rain = try container.decodeIfPresent(Double.self, forKey: .rain)
            showers = try container.decodeIfPresent(Double.self, forKey: .showers)
            snowfall = try container.decodeIfPresent(Double.self, forKey: .snowfall)
            weatherCode = try container.decode(Int.self, forKey: .weatherCode)
            cloudCover = try container.decode(Int.self, forKey: .cloudCover)
            pressureMsl = try container.decodeIfPresent(Double.self, forKey: .pressureMsl)
            windSpeed10m = try container.decodeIfPresent(Double.self, forKey: .windSpeed10m)
            windDirection10m = try container.decodeIfPresent(Int.self, forKey: .windDirection10m)
            visibility = try container.decodeIfPresent(Double.self, forKey: .visibility)
            windGusts10m = try container.decodeIfPresent(Double.self, forKey: .windGusts10m)
            uvIndex = try container.decodeIfPresent(Double.self, forKey: .uvIndex)
            dewpoint2m = try container.decodeIfPresent(Double.self, forKey: .dewPoint2m)
            
            // Sweep any extra numeric keys into myDataValues
            let dynamicContainer = try decoder.container(keyedBy: DynamicCodingKey.self)
            var extras: [String: Double] = [:]
            for key in dynamicContainer.allKeys {
                guard !Self.knownKeys.contains(key.stringValue) else { continue }
                if let val = try? dynamicContainer.decode(Double.self, forKey: key) {
                    extras[key.stringValue] = val
                } else if let intVal = try? dynamicContainer.decode(Int.self, forKey: key) {
                    extras[key.stringValue] = Double(intVal)
                }
            }
            myDataValues = extras.isEmpty ? nil : extras
        }
        
        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(temperature2m, forKey: .temperature2m)
            try container.encodeIfPresent(relativeHumidity2m, forKey: .relativeHumidity2m)
            try container.encodeIfPresent(apparentTemperature, forKey: .apparentTemperature)
            try container.encodeIfPresent(isDay, forKey: .isDay)
            try container.encodeIfPresent(precipitation, forKey: .precipitation)
            try container.encodeIfPresent(rain, forKey: .rain)
            try container.encodeIfPresent(showers, forKey: .showers)
            try container.encodeIfPresent(snowfall, forKey: .snowfall)
            try container.encode(weatherCode, forKey: .weatherCode)
            try container.encode(cloudCover, forKey: .cloudCover)
            try container.encodeIfPresent(pressureMsl, forKey: .pressureMsl)
            try container.encodeIfPresent(windSpeed10m, forKey: .windSpeed10m)
            try container.encodeIfPresent(windDirection10m, forKey: .windDirection10m)
            try container.encodeIfPresent(visibility, forKey: .visibility)
            try container.encodeIfPresent(windGusts10m, forKey: .windGusts10m)
            try container.encodeIfPresent(uvIndex, forKey: .uvIndex)
            try container.encodeIfPresent(dewpoint2m, forKey: .dewPoint2m)
            try container.encodeIfPresent(myDataValues, forKey: .myDataValues)
        }
        
        // Memberwise init for synthetic weather data (historical/future dates)
        init(temperature2m: Double, relativeHumidity2m: Int?, apparentTemperature: Double?,
             isDay: Int?, precipitation: Double?, rain: Double?, showers: Double?,
             snowfall: Double?, weatherCode: Int, cloudCover: Int, pressureMsl: Double?,
             windSpeed10m: Double?, windDirection10m: Int?, visibility: Double?,
             windGusts10m: Double?, uvIndex: Double?, dewpoint2m: Double?,
             myDataValues: [String: Double]? = nil) {
            self.temperature2m = temperature2m
            self.relativeHumidity2m = relativeHumidity2m
            self.apparentTemperature = apparentTemperature
            self.isDay = isDay
            self.precipitation = precipitation
            self.rain = rain
            self.showers = showers
            self.snowfall = snowfall
            self.weatherCode = weatherCode
            self.cloudCover = cloudCover
            self.pressureMsl = pressureMsl
            self.windSpeed10m = windSpeed10m
            self.windDirection10m = windDirection10m
            self.visibility = visibility
            self.windGusts10m = windGusts10m
            self.uvIndex = uvIndex
            self.dewpoint2m = dewpoint2m
            self.myDataValues = myDataValues
        }
        
        var weatherCodeEnum: WeatherCode? {
            WeatherCode(rawValue: weatherCode)
        }

        /// Returns a copy with `weatherCode` replaced, preserving all other fields.
        /// Used by the WeatherKit current-conditions overlay.
        func withWeatherCode(_ newCode: Int) -> WeatherData.CurrentWeather {
            WeatherData.CurrentWeather(
                temperature2m: temperature2m, relativeHumidity2m: relativeHumidity2m,
                apparentTemperature: apparentTemperature, isDay: isDay, precipitation: precipitation,
                rain: rain, showers: showers, snowfall: snowfall, weatherCode: newCode,
                cloudCover: cloudCover, pressureMsl: pressureMsl, windSpeed10m: windSpeed10m,
                windDirection10m: windDirection10m, visibility: visibility, windGusts10m: windGusts10m,
                uvIndex: uvIndex, dewpoint2m: dewpoint2m, myDataValues: myDataValues)
        }
    }

    /// Returns a copy of this WeatherData with the current `weatherCode` replaced.
    func withCurrentWeatherCode(_ newCode: Int) -> WeatherData {
        WeatherData(current: current.withWeatherCode(newCode), daily: daily,
                    hourly: hourly, utcOffsetSeconds: utcOffsetSeconds)
    }

    /// Returns a copy with the `hourly` block replaced. Used by the WeatherKit
    /// forecast-conditions overlay.
    func withHourly(_ newHourly: HourlyWeather?) -> WeatherData {
        WeatherData(current: current, daily: daily, hourly: newHourly, utcOffsetSeconds: utcOffsetSeconds)
    }

    /// Returns a copy with the `daily` block replaced. Used by the WeatherKit
    /// forecast-conditions overlay.
    func withDaily(_ newDaily: DailyWeather?) -> WeatherData {
        WeatherData(current: current, daily: newDaily, hourly: hourly, utcOffsetSeconds: utcOffsetSeconds)
    }
    
    struct DailyWeather: Codable {
        let temperature2mMax: [Double?]
        let temperature2mMin: [Double?]
        let sunrise: [String?]?  // Optional for basic mode (not requested)
        let sunset: [String?]?   // Optional for basic mode (not requested)
        let weatherCode: [Int?]? // Optional for basic mode (not requested)
        let precipitationSum: [Double?]? // Optional for basic mode (not requested)
        let rainSum: [Double?]? // Amount that fell as steady rain (mm), without showers
        var showersSum: [Double?]? = nil // Amount that fell as showers (mm). Not in archive data.
        let snowfallSum: [Double?]? // Amount that fell as snow (cm)
        let precipitationProbabilityMax: [Int?]?
        let uvIndexMax: [Double?]?
        let daylightDuration: [Double?]?
        let sunshineDuration: [Double?]?
        let windSpeed10mMax: [Double?]?
        let windDirectionDominant: [Int?]?
        let apparentTemperatureMax: [Double?]?
        let apparentTemperatureMin: [Double?]?
        
        enum CodingKeys: String, CodingKey {
            case temperature2mMax = "temperature_2m_max"
            case temperature2mMin = "temperature_2m_min"
            case sunrise
            case sunset
            case weatherCode = "weather_code"
            case precipitationSum = "precipitation_sum"
            case rainSum = "rain_sum"
            case showersSum = "showers_sum"
            case snowfallSum = "snowfall_sum"
            case precipitationProbabilityMax = "precipitation_probability_max"
            case uvIndexMax = "uv_index_max"
            case daylightDuration = "daylight_duration"
            case sunshineDuration = "sunshine_duration"
            case windSpeed10mMax = "wind_speed_10m_max"
            case windDirectionDominant = "wind_direction_10m_dominant"
            case apparentTemperatureMax = "apparent_temperature_max"
            case apparentTemperatureMin = "apparent_temperature_min"
        }

        /// Returns a copy with the per-day `weatherCode` array replaced, preserving all other
        /// fields. Used by the WeatherKit forecast-conditions overlay.
        func withWeatherCodes(_ newCodes: [Int?]?) -> WeatherData.DailyWeather {
            WeatherData.DailyWeather(
                temperature2mMax: temperature2mMax, temperature2mMin: temperature2mMin,
                sunrise: sunrise, sunset: sunset, weatherCode: newCodes,
                precipitationSum: precipitationSum, rainSum: rainSum, showersSum: showersSum, snowfallSum: snowfallSum,
                precipitationProbabilityMax: precipitationProbabilityMax, uvIndexMax: uvIndexMax,
                daylightDuration: daylightDuration, sunshineDuration: sunshineDuration,
                windSpeed10mMax: windSpeed10mMax, windDirectionDominant: windDirectionDominant,
                apparentTemperatureMax: apparentTemperatureMax, apparentTemperatureMin: apparentTemperatureMin)
        }

        /// Returns a copy with each day's low replaced, preserving all other fields.
        func withLows(_ newLows: [Double?]) -> WeatherData.DailyWeather {
            WeatherData.DailyWeather(
                temperature2mMax: temperature2mMax, temperature2mMin: newLows,
                sunrise: sunrise, sunset: sunset, weatherCode: weatherCode,
                precipitationSum: precipitationSum, rainSum: rainSum, showersSum: showersSum, snowfallSum: snowfallSum,
                precipitationProbabilityMax: precipitationProbabilityMax, uvIndexMax: uvIndexMax,
                daylightDuration: daylightDuration, sunshineDuration: sunshineDuration,
                windSpeed10mMax: windSpeed10mMax, windDirectionDominant: windDirectionDominant,
                apparentTemperatureMax: apparentTemperatureMax, apparentTemperatureMin: apparentTemperatureMin)
        }
    }

    struct HourlyWeather: Codable {
        let time: [String?]?  // Optional for basic mode (not requested)
        let temperature2m: [Double?]?  // Optional for basic mode (not requested)
        let weatherCode: [Int?]?  // Optional for basic mode (not requested)
        let precipitation: [Double?]?  // Total precipitation (rain+showers+snow water equiv) in mm
        let relativeHumidity2m: [Int?]?  // Optional for basic mode (not requested)
        let windSpeed10m: [Double?]?  // Optional for basic mode (not requested)
        let cloudCover: [Int?]?  // Used in basic mode
        let precipitationProbability: [Int?]?
        let uvIndex: [Double?]?
        let windGusts10m: [Double?]?
        let dewPoint2m: [Double?]?
        let snowfall: [Double?]?  // Hourly snowfall in cm
        
        enum CodingKeys: String, CodingKey {
            case time
            case temperature2m = "temperature_2m"
            case weatherCode = "weather_code"
            case precipitation
            case relativeHumidity2m = "relative_humidity_2m"
            case windSpeed10m = "wind_speed_10m"
            case cloudCover = "cloud_cover"
            case precipitationProbability = "precipitation_probability"
            case uvIndex = "uv_index"
            case windGusts10m = "wind_gusts_10m"
            case dewPoint2m = "dew_point_2m"
            case snowfall
        }

        /// Returns a copy with the per-hour `weatherCode` array replaced, preserving all other
        /// fields. Used by the WeatherKit forecast-conditions overlay.
        func withWeatherCodes(_ newCodes: [Int?]?) -> WeatherData.HourlyWeather {
            WeatherData.HourlyWeather(
                time: time, temperature2m: temperature2m, weatherCode: newCodes,
                precipitation: precipitation, relativeHumidity2m: relativeHumidity2m,
                windSpeed10m: windSpeed10m, cloudCover: cloudCover,
                precipitationProbability: precipitationProbability, uvIndex: uvIndex,
                windGusts10m: windGusts10m, dewPoint2m: dewPoint2m, snowfall: snowfall)
        }
    }
}

// Container for API response
struct WeatherResponse: Codable {
    let current: WeatherData.CurrentWeather
    let daily: WeatherData.DailyWeather?
    let hourly: WeatherData.HourlyWeather?
    let utcOffsetSeconds: Int?

    enum CodingKeys: String, CodingKey {
        case current, daily, hourly
        case utcOffsetSeconds = "utc_offset_seconds"
    }

    /// Each day with the low of the night that follows it. For forecasts only: a past day's low
    /// is the one on record for that date.
    func withNightLows() -> WeatherResponse {
        guard let daily else { return self }
        let lows = NightLow.replacing(daily.temperature2mMin, times: hourly?.time, temperatures: hourly?.temperature2m)
        return WeatherResponse(current: current, daily: daily.withLows(lows), hourly: hourly,
                               utcOffsetSeconds: utcOffsetSeconds)
    }
}

// MARK: - Marine Weather Models

struct MarineData: Codable {
    let current: MarineCurrent?
    let hourly: MarineHourly?
    
    struct MarineCurrent: Codable {
        var myDataValues: [String: Double]?
        
        enum CodingKeys: String, CodingKey {
            // Marine API parameter keys
            case wave_height, wave_direction, wave_period, wave_peak_period
            case wind_wave_height, wind_wave_direction, wind_wave_period
            case swell_wave_height, swell_wave_direction, swell_wave_period
            case ocean_current_velocity, ocean_current_direction
            case sea_surface_temperature, sea_level_height_msl
        }
        
        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            var extras: [String: Double] = [:]
            
            // Sweep all marine current parameters into myDataValues
            for key in container.allKeys {
                if let value = try? container.decode(Double.self, forKey: key) {
                    extras[key.stringValue] = value
                }
            }
            
            myDataValues = extras.isEmpty ? nil : extras
        }
        
        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            // Encode myDataValues back to individual keys
            if let values = myDataValues {
                for (key, value) in values {
                    if let codingKey = CodingKeys(stringValue: key) {
                        try container.encode(value, forKey: codingKey)
                    }
                }
            }
        }
    }
    
    struct MarineHourly: Codable {
        let time: [String?]?
        let waveHeight: [Double?]?
        let waveDirection: [Int?]?
        let wavePeriod: [Double?]?
        let wavePeakPeriod: [Double?]?
        let windWaveHeight: [Double?]?
        let windWaveDirection: [Int?]?
        let windWavePeriod: [Double?]?
        let swellWaveHeight: [Double?]?
        let swellWaveDirection: [Int?]?
        let swellWavePeriod: [Double?]?
        let oceanCurrentVelocity: [Double?]?
        let oceanCurrentDirection: [Int?]?
        let seaSurfaceTemperature: [Double?]?
        let seaLevelHeight: [Double?]?
        
        enum CodingKeys: String, CodingKey {
            case time
            case waveHeight = "wave_height"
            case waveDirection = "wave_direction"
            case wavePeriod = "wave_period"
            case wavePeakPeriod = "wave_peak_period"
            case windWaveHeight = "wind_wave_height"
            case windWaveDirection = "wind_wave_direction"
            case windWavePeriod = "wind_wave_period"
            case swellWaveHeight = "swell_wave_height"
            case swellWaveDirection = "swell_wave_direction"
            case swellWavePeriod = "swell_wave_period"
            case oceanCurrentVelocity = "ocean_current_velocity"
            case oceanCurrentDirection = "ocean_current_direction"
            case seaSurfaceTemperature = "sea_surface_temperature"
            case seaLevelHeight = "sea_level_height_msl"
        }
    }
}

// Container for Marine API response
struct MarineResponse: Codable {
    let current: MarineData.MarineCurrent?
    let hourly: MarineData.MarineHourly?
}

// MARK: - Air Quality Models

struct AirQualityData: Codable {
    let current: AirQualityCurrent?
    
    struct AirQualityCurrent: Codable {
        var myDataValues: [String: Double]?
        
        enum CodingKeys: String, CodingKey {
            // Air Quality API parameter keys - Basic Pollutants
            case pm10, pm2_5, carbon_monoxide, nitrogen_dioxide, sulphur_dioxide, ozone
            case aerosol_optical_depth, dust, uv_index, uv_index_clear_sky
            case ammonia, carbon_dioxide, methane
            
            // Pollen
            case alder_pollen, birch_pollen, grass_pollen, mugwort_pollen
            case olive_pollen, ragweed_pollen
            
            // Air Quality Indices (main)
            case european_aqi, us_aqi
            
            // Air Quality sub-indices (returned by API even when not requested)
            case european_aqi_pm2_5, european_aqi_pm10
            case european_aqi_nitrogen_dioxide, european_aqi_ozone, european_aqi_sulphur_dioxide
            case us_aqi_pm2_5, us_aqi_pm10, us_aqi_nitrogen_dioxide
            case us_aqi_carbon_monoxide, us_aqi_ozone, us_aqi_sulphur_dioxide
        }
        
        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            var extras: [String: Double] = [:]
            
            // Sweep all air quality current parameters into myDataValues
            for key in container.allKeys {
                if let value = try? container.decode(Double.self, forKey: key) {
                    extras[key.stringValue] = value
                }
            }
            
            myDataValues = extras.isEmpty ? nil : extras
        }
        
        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            // Encode myDataValues back to individual keys
            if let values = myDataValues {
                for (key, value) in values {
                    if let codingKey = CodingKeys(stringValue: key) {
                        try container.encode(value, forKey: codingKey)
                    }
                }
            }
        }
    }
}

// Container for Air Quality API response
struct AirQualityResponse: Codable {
    let current: AirQualityData.AirQualityCurrent?
}
