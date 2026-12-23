//
//  NightLow.swift
//  Fast Weather
//
//  A day's low as a forecaster means it: the coldest hour of the night that follows, 7 PM to
//  8 AM. Open-Meteo's own daily low runs midnight to midnight, so it often belongs to the night
//  before, and disagreed with the National Weather Service's "Tonight".
//
//  In the app and the widget, so it uses nothing else from either.
//

import Foundation

enum NightLow {
    private static let evening = 19...23
    private static let morning = 0...8

    /// The low of the night after each day in `times` (Open-Meteo's "yyyy-MM-dd'T'HH:mm", the
    /// place's own time). A night with an hour missing gets nil, as the last day's always does.
    static func lows(times: [String?], temperatures: [Double?]) -> [Double?] {
        var days: [String] = []
        var byHour: [String: Double] = [:]
        for (time, temperature) in zip(times, temperatures) {
            guard let time else { continue }
            let day = String(time.prefix(10))
            if days.last != day { days.append(day) }
            if let temperature { byHour[String(time.prefix(13))] = temperature }
        }
        return days.indices.map { index in
            guard index + 1 < days.count else { return nil }
            let hours = evening.map { hour(days[index], $0) } + morning.map { hour(days[index + 1], $0) }
            let night = hours.compactMap { byHour[$0] }
            return night.count == hours.count ? night.min() : nil
        }
    }

    /// `daily` with each day's low replaced by the night's, where the whole night is known.
    static func replacing(_ daily: [Double?], times: [String?]?, temperatures: [Double?]?) -> [Double?] {
        guard let times, let temperatures else { return daily }
        let nights = lows(times: times, temperatures: temperatures)
        return daily.enumerated().map { index, low in
            (index < nights.count ? nights[index] : nil) ?? low
        }
    }

    private static func hour(_ day: String, _ hour: Int) -> String {
        day + (hour < 10 ? "T0\(hour)" : "T\(hour)")
    }
}
