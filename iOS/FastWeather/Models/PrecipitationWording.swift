//
//  PrecipitationWording.swift
//  Fast Weather
//
//  What the app says about a day with rain, snow or both: which falls when, and how much of each.
//

import Foundation

extension WeatherCode {
    enum PrecipitationKind: String {
        case rain = "Rain"
        case snow = "Snow"
        case ice = "Freezing rain or sleet"
        case mix = "Wintry mix"
    }

    /// What's falling, or nil for a dry condition.
    var precipitationKind: PrecipitationKind? {
        switch self {
        case .slightSnowFall, .moderateSnowFall, .heavySnowFall, .snowGrains,
             .slightSnowShowers, .heavySnowShowers, .snow, .blowingSnow, .flurries, .blizzard:
            return .snow
        case .lightFreezingDrizzle, .denseFreezingDrizzle, .lightFreezingRain, .heavyFreezingRain,
             .freezingDrizzle, .freezingRain, .sleet:
            return .ice
        case .wintryMix:
            return .mix
        default:
            return involvesPrecipitation ? .rain : nil
        }
    }
}

enum PrecipitationTiming {
    /// When it's likely in `hours` (indices into `hourly`), such as "Rain most likely 1 PM–6 PM,
    /// changing to snow around 5 PM". Each hour says for itself what falls, so a little snow
    /// late in the day doesn't turn the day's rain into snow.
    static func text(for hourly: WeatherData.HourlyWeather, hours: [Int]) -> String? {
        guard let times = hourly.time else { return nil }
        let wet = hours.filter { hour in
            guard hour < times.count, times[hour] != nil else { return false }
            // 1 mm catches a wet hour even when its probability is below the threshold.
            return (hourly.precipitationProbability?.value(at: hour) ?? 0) >= 40
                || (hourly.precipitation?.value(at: hour) ?? 0) >= 1
        }
        guard let first = wet.first else { return nil }

        func timeLabel(_ hour: Int) -> String {
            times[hour].map(FormatHelper.formatTimeCompact) ?? ""
        }

        let kinds = wet.compactMap { hour in kind(at: hour, in: hourly).map { (hour: hour, kind: $0) } }
        var order: [WeatherCode.PrecipitationKind] = []
        for item in kinds where !order.contains(item.kind) { order.append(item.kind) }

        let name: String
        var change = ""
        switch order.count {
        case 0:
            name = "Precipitation"
        case 1:
            name = order[0].rawValue
        case 2:
            let starts = kinds.first { $0.kind == order[1] }!.hour
            if kinds.contains(where: { $0.kind == order[0] && $0.hour > starts }) {
                name = "\(order[0].rawValue) and \(order[1].rawValue.lowercased())"
            } else {
                name = order[0].rawValue
                change = ", changing to \(order[1].rawValue.lowercased()) around \(timeLabel(starts))"
            }
        default:
            name = "Wintry mix"
        }

        if wet.count >= 8 { return "\(name) expected throughout the day\(change)" }

        // Contiguous windows, with a one-hour gap allowed to merge nearby showers
        var windows: [(start: Int, end: Int)] = [(first, first)]
        for hour in wet.dropFirst() {
            if hour <= windows[windows.count - 1].end + 2 {
                windows[windows.count - 1].end = hour
            } else {
                windows.append((hour, hour))
            }
        }
        let parts = windows.prefix(2).map { window in
            window.start == window.end
                ? "around \(timeLabel(window.start))"
                : "\(timeLabel(window.start))–\(timeLabel(window.end))"
        }
        let later = windows.count > 2 ? " and later" : ""
        return "\(name) most likely " + parts.joined(separator: " and ") + later + change
    }

    /// The hour's condition says what falls. An hour that's only likely to be wet can have a dry
    /// condition, such as overcast, so then the amounts decide.
    private static func kind(at hour: Int, in hourly: WeatherData.HourlyWeather) -> WeatherCode.PrecipitationKind? {
        if let kind = hourly.weatherCode?.value(at: hour).flatMap(WeatherCode.init(rawValue:))?.precipitationKind {
            return kind
        }
        if (hourly.snowfall?.value(at: hour) ?? 0) > 0 { return .snow }
        if (hourly.precipitation?.value(at: hour) ?? 0) > 0 { return .rain }
        return nil
    }
}

extension WeatherData.DailyWeather {
    /// The day's snow (cm), or nil when it's too little to read as 0.1 inch. A trace isn't a
    /// snow day, and used to hide the day's rain.
    func measurableSnow(at day: Int) -> Double? {
        guard let snow = snowfallSum?.value(at: day), snow >= 0.127 else { return nil }
        return snow
    }

    /// The rain (mm) to give along with the snow, on a day with both. Nil under 0.05 inch.
    func rainBesideSnow(at day: Int) -> Double? {
        guard measurableSnow(at: day) != nil, let rain = rainSum?.value(at: day), rain >= 1.27 else { return nil }
        return rain
    }
}

extension WeatherData {
    /// Today's snow (cm) for the city lists, or what's falling now when there's no daily figure.
    var listSnowfall: Double {
        guard let daily, daily.snowfallSum?.value(at: 0) != nil else { return current.snowfall ?? 0 }
        return daily.measurableSnow(at: 0) ?? 0
    }
}
