import SwiftUI
import WidgetKit

// MARK: - What a widget shows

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

// MARK: - Entry view router

struct FastWeatherWidgetEntryView: View {
    var entry: WeatherEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        switch family {
        case .systemSmall:       SmallWidgetView(entry: entry)
        case .systemMedium:      MediumWidgetView(entry: entry)
        case .systemLarge:       LargeWidgetView(entry: entry)
        case .accessoryCircular: CircularWidgetView(entry: entry)
        case .accessoryRectangular: RectangularWidgetView(entry: entry)
        default:                 SmallWidgetView(entry: entry)
        }
    }
}

// MARK: - Fitting text into a widget
//
// A widget can't scroll or grow, so each one below lists its layouts from the fullest to the
// barest, and ViewThatFits shows the first that fits with every word whole. Text grows with the
// person's text size up to a limit, because past it there is room for only a few letters.
// What VoiceOver reads is the same whichever layout shows.

/// The city's name on one line, as full as fits: with its state and country, without the country,
/// without the state, and last without a second name in brackets, made smaller if it has to be.
private struct WidgetCityName: View {
    let name: String

    private func firstParts(_ count: Int) -> String {
        name.components(separatedBy: ", ").prefix(count).joined(separator: ", ")
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            Text(name).lineLimit(1)
            Text(firstParts(2)).lineLimit(1)
            Text(firstParts(1)).lineLimit(1)
            Text(firstParts(1).components(separatedBy: " (")[0]).lineLimit(1).minimumScaleFactor(0.6)
        }
    }
}

// MARK: - Small widget (home screen)

struct SmallWidgetView: View {
    let entry: WeatherEntry

    var body: some View {
        ViewThatFits(in: .vertical) {
            content(showsHighLow: true)
            content(showsHighLow: false)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel)
    }

    private func content(showsHighLow: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            WidgetCityName(name: entry.cityName)
                .font(.caption)
                .fontWeight(.medium)
                .foregroundStyle(.secondary)

            Spacer(minLength: 0)

            HStack(spacing: 4) {
                Text(entry.temperature)
                    .font(.system(size: 36, weight: .semibold, design: .rounded))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Spacer(minLength: 0)
                Image(systemName: entry.sfSymbol)
                    .font(.system(size: 26))
                    .symbolRenderingMode(.multicolor)
                    .accessibilityHidden(true)
            }

            Text(entry.condition)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .minimumScaleFactor(0.7)

            if showsHighLow, let high = entry.highTemp, let low = entry.lowTemp {
                Text("H:\(high)  L:\(low)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var accessibilityLabel: String {
        var parts = [entry.cityName, entry.temperature, entry.condition]
        if let high = entry.highTemp, let low = entry.lowTemp {
            parts.append("High \(high), Low \(low)")
        }
        return parts.joined(separator: ", ")
    }
}

// MARK: - Medium widget (home screen)

struct MediumWidgetView: View {
    let entry: WeatherEntry

    var body: some View {
        ViewThatFits(in: .vertical) {
            content(showsIcon: true, showsRain: true, showsTime: true)
            content(showsIcon: true, showsRain: true, showsTime: false)
            content(showsIcon: false, showsRain: true, showsTime: false)
            content(showsIcon: false, showsRain: false, showsTime: false)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel)
    }

    private func content(showsIcon: Bool, showsRain: Bool, showsTime: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            // Across the whole widget, so most names fit with their state
            WidgetCityName(name: entry.cityName)
                .font(.subheadline)
                .fontWeight(.medium)

            Spacer(minLength: 0)

            HStack(spacing: 14) {
                // Left: icon + temp
                HStack(spacing: 8) {
                    if showsIcon {
                        Image(systemName: entry.sfSymbol)
                            .font(.system(size: 32))
                            .symbolRenderingMode(.multicolor)
                            .accessibilityHidden(true)
                    }
                    Text(entry.temperature)
                        .font(.system(size: 42, weight: .semibold, design: .rounded))
                        .fixedSize()
                }

                // Right: detail stack
                VStack(alignment: .leading, spacing: 3) {
                    Text(entry.condition)
                        .font(.subheadline)
                        .minimumScaleFactor(0.7)

                    if let high = entry.highTemp, let low = entry.lowTemp {
                        Label("H:\(high)  L:\(low)", systemImage: "thermometer")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    if showsRain, let pct = entry.precipProbability {
                        Label("\(pct)% rain", systemImage: "drop.fill")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    if showsTime {
                        Text(entry.date, style: .time)
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var accessibilityLabel: String {
        var parts = [entry.cityName, entry.temperature, entry.condition]
        if let high = entry.highTemp, let low = entry.lowTemp {
            parts.append("High \(high), Low \(low)")
        }
        if let pct = entry.precipProbability {
            parts.append("\(pct)% chance of rain")
        }
        return parts.joined(separator: ", ")
    }
}

// MARK: - Circular lock screen / StandBy widget

struct CircularWidgetView: View {
    let entry: WeatherEntry

    var body: some View {
        ZStack {
            AccessoryWidgetBackground()
            VStack(spacing: 0) {
                Image(systemName: entry.sfSymbol)
                    .font(.system(size: 14))
                    .accessibilityHidden(true)
                Text(entry.temperature)
                    .font(.system(size: 16, weight: .semibold, design: .rounded))
                    .minimumScaleFactor(0.7)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(entry.cityName), \(entry.temperature), \(entry.condition)")
    }
}

// MARK: - Rectangular lock screen widget

struct RectangularWidgetView: View {
    let entry: WeatherEntry

    var body: some View {
        ViewThatFits(in: .vertical) {
            content(showsHighLow: true)
            content(showsHighLow: false)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(entry.cityName), \(entry.temperature), \(entry.condition)")
    }

    private func content(showsHighLow: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Image(systemName: entry.sfSymbol)
                    .font(.caption)
                    .accessibilityHidden(true)
                WidgetCityName(name: entry.cityName)
                    .font(.caption)
                    .fontWeight(.semibold)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(entry.temperature)
                    .font(.caption)
                    .fontWeight(.semibold)
                    .fixedSize()
            }
            Group {
                if showsHighLow, let high = entry.highTemp, let low = entry.lowTemp {
                    let highLow = Text("H:\(high) L:\(low)")
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 4) {
                            Text(entry.condition)
                            Spacer(minLength: 4)
                            highLow
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(entry.condition)
                            highLow
                        }
                    }
                } else {
                    Text(entry.condition)
                        .minimumScaleFactor(0.7)
                }
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
        }
    }
}

// MARK: - Large home screen widget (current conditions + 5-day forecast)

struct LargeWidgetView: View {
    let entry: WeatherEntry

    var body: some View {
        ViewThatFits(in: .vertical) {
            content(days: 5)
            content(days: 4)
            content(days: 3)
            content(days: 2)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(largeAccessibilityLabel)
    }

    private func content(days: Int) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            // ── Current conditions ─────────────────────────────────────────
            // The name goes across the whole widget, so most fit with their state
            WidgetCityName(name: entry.cityName)
                .font(.headline)
                .fontWeight(.semibold)
                .padding(.bottom, 2)

            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.condition)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .minimumScaleFactor(0.7)

                    if let high = entry.highTemp, let low = entry.lowTemp {
                        Text("H:\(high)  L:\(low)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    if let pct = entry.precipProbability {
                        Label("\(pct)% rain", systemImage: "drop.fill")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                VStack(alignment: .trailing, spacing: 2) {
                    Image(systemName: entry.sfSymbol)
                        .font(.system(size: 32))
                        .symbolRenderingMode(.multicolor)
                        .accessibilityHidden(true)
                    Text(entry.temperature)
                        .font(.system(size: 40, weight: .semibold, design: .rounded))
                        .fixedSize()
                }
            }
            .padding(.bottom, 8)

            Divider()
                .padding(.bottom, 8)

            // ── Daily forecast ─────────────────────────────────────────────
            if entry.dailyForecasts.isEmpty {
                Text("Forecast unavailable")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.top, 24)
            } else {
                VStack(spacing: 6) {
                    ForEach(entry.dailyForecasts.prefix(days), id: \.dayName) { day in
                        ForecastRow(day: day)
                    }
                }
            }
        }
    }

    private var largeAccessibilityLabel: String {
        var parts = [entry.cityName, entry.temperature, entry.condition]
        if let high = entry.highTemp, let low = entry.lowTemp {
            parts.append("High \(high), Low \(low)")
        }
        if let pct = entry.precipProbability {
            parts.append("\(pct)% chance of rain")
        }
        let forecastParts = entry.dailyForecasts.prefix(5).compactMap { day -> String? in
            guard let high = day.highTemp, let low = day.lowTemp else { return day.dayName }
            var label = "\(day.dayName): H \(high) L \(low)"
            if let pct = day.precipProbability, pct >= 20 {
                label += ", \(pct)% chance of rain"
            }
            return label
        }
        parts.append(contentsOf: forecastParts)
        return parts.joined(separator: ". ")
    }
}

// MARK: - Forecast row (used inside LargeWidgetView)

private struct ForecastRow: View {
    let day: DayForecastEntry

    // Fixed widths, so the columns line up from row to row, that grow with the text
    @ScaledMetric(relativeTo: .subheadline) private var dayWidth = 48.0
    @ScaledMetric(relativeTo: .subheadline) private var iconWidth = 24.0
    @ScaledMetric(relativeTo: .caption2) private var rainWidth = 50.0
    @ScaledMetric(relativeTo: .subheadline) private var temperatureWidth = 38.0

    var body: some View {
        HStack(spacing: 0) {
            // Day name
            Text(day.dayName)
                .font(.subheadline)
                .fontWeight(day.dayName == "Today" ? .semibold : .regular)
                .frame(width: dayWidth, alignment: .leading)

            // Weather icon
            Image(systemName: day.sfSymbol)
                .font(.subheadline)
                .symbolRenderingMode(.multicolor)
                .frame(width: iconWidth)
                .accessibilityHidden(true)

            // Rain probability (always reserve space so icons line up)
            Group {
                if let pct = day.precipProbability, pct >= 20 {
                    Label("\(pct)%", systemImage: "drop.fill")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                } else {
                    Text("")
                        .font(.caption2)
                }
            }
            .frame(width: rainWidth, alignment: .leading)

            Spacer()

            // Low temperature
            if let low = day.lowTemp {
                Text(low)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(width: temperatureWidth, alignment: .trailing)
            }

            // High temperature
            if let high = day.highTemp {
                Text(high)
                    .font(.subheadline)
                    .fontWeight(.medium)
                    .frame(width: temperatureWidth, alignment: .trailing)
            }
        }
    }
}
