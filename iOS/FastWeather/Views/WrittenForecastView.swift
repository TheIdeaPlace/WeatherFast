//
//  WrittenForecastView.swift
//  Fast Weather
//
//  The Detailed Forecast section of a city's details: the National Weather Service's or
//  Environment Canada's forecast in its own words. Each day or night is one VoiceOver stop. The
//  unit, the source and the update time are said once, first.
//

import SwiftUI

struct WrittenForecastSection: View {
    let city: City
    /// The city's own, to tell when a day or night named without times is over.
    let timeZone: TimeZone
    /// Goes up when the person refreshes the page, so the text is asked for again too.
    let refreshCount: Int
    var service: WrittenForecastService = .shared

    @EnvironmentObject private var settingsManager: SettingsManager
    @Environment(\.scenePhase) private var scenePhase
    @State private var phase = Phase.loading
    @State private var showsAll = false
    @State private var isRetrying = false
    /// Goes up with Try Again, and when the app comes back to the front.
    @State private var loadCount = 0
    @AccessibilityFocusState private var focus: Focus?

    private enum Phase {
        case loading, failed, notCovered
        /// The text, the city it's for, and when it was put on screen: what's over and whether
        /// the update was today are worked out from that.
        case loaded(WrittenForecast, city: UUID, now: Date)
    }

    private enum Focus: Hashable {
        case source
        case period(Int)
    }

    /// What the text on screen depends on. A change asks again.
    private struct Request: Equatable {
        let city: UUID
        let units: WrittenForecast.Units
        let timeZone: TimeZone
        let refreshCount: Int
        let loadCount: Int
    }

    /// Periods shown before "Show Whole Week": today and tonight, or tonight and tomorrow.
    private static let shortCount = 2

    private var units: WrittenForecast.Units { .init(settingsManager.settings.temperatureUnit) }

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 12) {
                switch phase {
                case .loading:
                    ProgressView("Loading the detailed forecast...")
                        .frame(maxWidth: .infinity, minHeight: 60)
                case .failed:
                    failure
                case .notCovered:
                    Text(WrittenForecastService.isCanadian(city)
                         ? "Environment Canada has no current detailed forecast near \(city.name)."
                         : "The National Weather Service has no detailed forecast for \(city.name).")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                        .accessibilityFocused($focus, equals: .source)
                case .loaded(let forecast, _, let now):
                    content(forecast, now: now)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 8)
        } label: {
            Label("Detailed Forecast", systemImage: "text.alignleft")
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Detailed Forecast")
                .accessibilityAddTraits(.isHeader)
        }
        .padding(.horizontal)
        .accessibilityElement(children: .contain)
        .task(id: Request(city: city.id, units: units, timeZone: timeZone, refreshCount: refreshCount, loadCount: loadCount)) {
            await load()
        }
        // The text goes out of date while the app is away. Within the reply's lifetime this asks
        // for nothing.
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .active { loadCount += 1 }
        }
        .onDisappear { isRetrying = false }
    }

    private var failure: some View {
        VStack(spacing: 8) {
            Text("Couldn't load the detailed forecast")
                .font(.subheadline)
                .foregroundColor(.secondary)
            // The button stays while it tries, so VoiceOver keeps its place.
            Button(isRetrying ? "Trying Again..." : "Try Again") {
                guard !isRetrying else { return }
                isRetrying = true
                loadCount += 1
            }
            .accessibilityHint("Retries loading the detailed forecast")
        }
        .frame(maxWidth: .infinity, minHeight: 60)
    }

    @ViewBuilder
    private func content(_ forecast: WrittenForecast, now: Date) -> some View {
        let periods = forecast.periods(at: now)

        Text(forecast.sourceLine(for: units, distance: settingsManager.settings.distanceUnit, now: now))
            .font(.caption)
            .foregroundColor(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityFocused($focus, equals: .source)

        ForEach(showsAll ? periods : Array(periods.prefix(Self.shortCount))) { period in
            VStack(alignment: .leading, spacing: 2) {
                Text(period.name)
                    .font(.subheadline.weight(.semibold))
                Text(period.text)
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
                if let addition = period.addition(for: units) {
                    Text(addition)
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(period.spoken(for: units))
            .accessibilityFocused($focus, equals: .period(period.id))
        }

        if periods.count > Self.shortCount {
            Button(showsAll ? "Show Less" : "Show Whole Week") {
                showsAll.toggle()
                // The new periods come in above the button, so go to the first of them.
                if showsAll { moveFocus(to: .period(periods[Self.shortCount].id)) }
            }
            .font(.subheadline)
        }

        // Its licence asks for this wherever its words are shown.
        if case .environmentCanada = forecast.source {
            Link(EnvironmentCanadaForecast.credit, destination: EnvironmentCanadaForecast.licence)
                .font(.caption)
                .multilineTextAlignment(.leading)
        }
    }

    private func load() async {
        // Text already showing for this city and unit stays put while newer text is fetched, so a
        // refresh doesn't take away what someone is reading.
        var shown: WrittenForecast?
        if case .loaded(let forecast, city.id, _) = phase, forecast.suits(units) { shown = forecast }
        if shown == nil && !isRetrying { phase = .loading }

        let result: Phase
        do {
            result = showing(try await service.forecast(for: city, units: units, timeZone: timeZone))
        } catch WrittenForecastService.FetchError.notCovered {
            result = .notCovered
        } catch {
            // Older text says when it was updated, so what's left of it can stay.
            result = shown.map(showing) ?? .failed
        }
        // Cancelled means the page has gone or a newer load has started, which shows its own result.
        guard !Task.isCancelled else { return }
        phase = result
        if isRetrying { finishRetry() }
    }

    /// A forecast put on screen now, or a failure if every day in it is over.
    private func showing(_ forecast: WrittenForecast) -> Phase {
        let now = Date()
        return forecast.periods(at: now).isEmpty ? .failed : .loaded(forecast, city: city.id, now: now)
    }

    /// Try Again's result is spoken: the text itself when it arrives, or that it failed again.
    private func finishRetry() {
        isRetrying = false
        if case .failed = phase {
            UIAccessibility.post(notification: .announcement, argument: "Still couldn't load the detailed forecast")
        } else {
            moveFocus(to: .source)
        }
    }

    /// Focus can only go to something already on screen, so wait for it to be drawn.
    private func moveFocus(to target: Focus) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { focus = target }
    }
}
