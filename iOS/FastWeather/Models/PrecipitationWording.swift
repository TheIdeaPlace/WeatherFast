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
             .slightSnowShowers, .heavySnowShowers, .snow, .heavySnow, .blowingSnow, .flurries, .blizzard:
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
        var turn: (hour: Int, kind: WeatherCode.PrecipitationKind)?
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
                turn = (starts, order[1])
            }
        default:
            name = "Wintry mix"
        }

        // Contiguous windows, with a one-hour gap allowed to merge nearby showers
        var windows: [(start: Int, end: Int)] = [(first, first)]
        for hour in wet.dropFirst() {
            if hour <= windows[windows.count - 1].end + 2 {
                windows[windows.count - 1].end = hour
            } else {
                windows.append((hour, hour))
            }
        }
        func spans(_ windows: [(start: Int, end: Int)]) -> String {
            let parts = windows.prefix(2).map { window in
                window.start == window.end
                    ? "around \(timeLabel(window.start))"
                    : "\(timeLabel(window.start))–\(timeLabel(window.end))"
            }
            return parts.joined(separator: " and ") + (windows.count > 2 ? " and later" : "")
        }

        // Rain in one spell and snow in a later one are two things to say, not one that changes.
        if let turn, let split = windows.firstIndex(where: { $0.start == turn.hour }), split > 0 {
            return "\(name) most likely \(spans(Array(windows[..<split]))), "
                + "then \(turn.kind.rawValue.lowercased()) \(spans(Array(windows[split...])))"
        }
        let change = turn.map { ", changing to \($0.kind.rawValue.lowercased()) around \(timeLabel($0.hour))" } ?? ""
        if wet.count >= 8 { return "\(name) expected throughout the day\(change)" }
        return "\(name) most likely \(spans(windows))\(change)"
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

/// The least snow (cm) that reads as 0.1 inch. Less is a trace, which isn't worth a "0.0 in of
/// snow", and used to hide the rain that came with it.
private let leastSnow = 0.127

extension WeatherData.DailyWeather {
    /// The day's snow (cm), or nil for none or a trace.
    func measurableSnow(at day: Int) -> Double? {
        guard let snow = snowfallSum?.value(at: day), snow >= leastSnow else { return nil }
        return snow
    }

    /// The day's rain (mm), showers included, which Open-Meteo counts apart. Nil for none.
    func rain(at day: Int) -> Double? {
        let total = (rainSum?.value(at: day) ?? 0) + (showersSum?.value(at: day) ?? 0)
        return total > 0 ? total : nil
    }

    /// The rain (mm) to give along with the snow, on a day with both. Nil under 0.05 inch.
    func rainBesideSnow(at day: Int) -> Double? {
        guard measurableSnow(at: day) != nil, let rain = rain(at: day), rain >= 1.27 else { return nil }
        return rain
    }
}

/// An hour's rain (mm) and snow (cm), each nil when there's none worth saying.
struct HourAmounts: Equatable {
    let rain: Double?
    let snow: Double?

    /// `precipitation` is Open-Meteo's total in mm, which counts snow as the water in it: 0.7 cm
    /// of snow is 1 mm. `unit` is the one shown, since light snow can read as 0.1 cm but 0.0 inch.
    init(precipitation: Double?, snowfall: Double?, unit: PrecipitationUnit) {
        let total = precipitation ?? 0
        if let snowfall, snowfall >= (unit == .inches ? leastSnow : 0.05) {
            let rest = total - snowfall / 0.7
            snow = snowfall
            rain = rest >= 0.5 ? rest : nil
        } else {
            snow = nil
            rain = total > 0 ? total : nil
        }
    }
}

extension WeatherData.HourlyWeather {
    func amounts(at hour: Int, unit: PrecipitationUnit) -> HourAmounts {
        HourAmounts(precipitation: precipitation?.value(at: hour), snowfall: snowfall?.value(at: hour), unit: unit)
    }
}

extension WeatherData {
    /// Today's snow (cm) for the city lists, or what's falling now when there's no daily figure.
    /// Zero for a trace.
    var listSnowfall: Double {
        if let daily, daily.snowfallSum?.value(at: 0) != nil { return daily.measurableSnow(at: 0) ?? 0 }
        guard let now = current.snowfall, now >= leastSnow else { return 0 }
        return now
    }

    /// What the lists call today's precipitation when there's no snow to give: "Rain" only if some
    /// is rain, since Apple Weather can expect no snow where Open-Meteo does.
    var listPrecipitationName: String {
        guard let daily, daily.precipitationSum?.value(at: 0) != nil else { return "Rain" }
        return daily.rain(at: 0) != nil ? "Rain" : "Precipitation"
    }

    /// What to call today's low, which is the night after today. Before 6 AM "tonight" could mean
    /// the night still going, as it does in the detailed forecast, so the coming one gets its day.
    func todaysLowName(at now: Date = Date()) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        guard calendar.component(.hour, from: now) < 6 else { return "Low tonight" }
        // Just after midnight the data can still be yesterday's, whose night is this one.
        let today = calendar.dateComponents([.year, .month, .day], from: now)
        let date = String(format: "%04d-%02d-%02d", today.year ?? 0, today.month ?? 0, today.day ?? 0)
        if let sunrise = daily?.sunrise?.value(at: 0), !sunrise.hasPrefix(date) { return "Low tonight" }
        let weekday = DateFormatter()
        weekday.locale = Locale(identifier: "en_US")
        weekday.timeZone = timeZone
        weekday.dateFormat = "EEEE"
        return "Low \(weekday.string(from: now)) night"
    }
}
