//
//  WrittenForecastView.swift
//  Fast Weather
//
//  The Written Forecast section of a city's details: the National Weather Service's forecast
//  in its own words. Each day or night is one VoiceOver stop. The unit, the source and the
//  update time are said once, first.
//

import SwiftUI

struct WrittenForecastSection: View {
    let city: City
    /// Goes up when the person pulls to refresh, so the text is asked for again too.
    let refreshCount: Int
    var service: WrittenForecastService = .shared

    @EnvironmentObject private var settingsManager: SettingsManager
    @State private var phase = Phase.loading
    @State private var showsAll = false
    @State private var isRetrying = false
    @AccessibilityFocusState private var focus: Focus?

    private enum Phase {
        case loading, failed, notCovered
        case loaded(WrittenForecast)
    }

    private enum Focus: Hashable {
        case source
        case period(Int)
    }

    /// What the text on screen depends on. A change asks again.
    private struct Request: Equatable {
        let city: UUID
        let units: WrittenForecast.Units
        let refreshCount: Int
    }

    /// Periods shown before "Show Whole Week": today and tonight, or tonight and tomorrow.
    private static let shortCount = 2

    private var units: WrittenForecast.Units { .init(settingsManager.settings.temperatureUnit) }

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 12) {
                switch phase {
                case .loading:
                    ProgressView("Loading the written forecast...")
                        .frame(maxWidth: .infinity, minHeight: 60)
                case .failed:
                    failure
                case .notCovered:
                    Text("The National Weather Service has no written forecast for \(city.name).")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                case .loaded(let forecast):
                    content(forecast)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 8)
        } label: {
            Label("Written Forecast", systemImage: "text.alignleft")
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Written Forecast")
                .accessibilityAddTraits(.isHeader)
        }
        .padding(.horizontal)
        .accessibilityElement(children: .contain)
        .task(id: Request(city: city.id, units: units, refreshCount: refreshCount)) {
            await load()
        }
    }

    private var failure: some View {
        VStack(spacing: 8) {
            Text("Couldn't load the written forecast")
                .font(.subheadline)
                .foregroundColor(.secondary)
            Button(isRetrying ? "Trying Again..." : "Try Again") {
                Task { await retry() }
            }
        }
        .frame(maxWidth: .infinity, minHeight: 60)
    }

    @ViewBuilder
    private func content(_ forecast: WrittenForecast) -> some View {
        let periods = forecast.periods(at: Date())

        Text(forecast.sourceLine())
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
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(period.spoken)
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
    }

    private func load() async {
        // Text already showing in the right units stays put while newer text is fetched, so a
        // refresh doesn't take away what someone is reading.
        var hasText = false
        if case .loaded(let shown) = phase, shown.units == units { hasText = true }
        if !hasText && !isRetrying { phase = .loading }

        do {
            let forecast = try await service.forecast(for: city, units: units)
            guard !Task.isCancelled else { return }
            phase = forecast.periods(at: Date()).isEmpty ? .failed : .loaded(forecast)
        } catch WrittenForecastService.FetchError.notCovered {
            guard !Task.isCancelled else { return }
            phase = .notCovered
        } catch {
            // The older text says when it was updated, so it can stay.
            guard !Task.isCancelled, !hasText else { return }
            phase = .failed
        }
    }

    /// The button stays while it tries, so VoiceOver keeps its place, and the result is spoken:
    /// the text itself when it arrives, or that it failed again.
    private func retry() async {
        guard !isRetrying else { return }
        isRetrying = true
        await load()
        isRetrying = false
        if case .failed = phase {
            UIAccessibility.post(notification: .announcement, argument: "Still couldn't load the written forecast")
        } else {
            moveFocus(to: .source)
        }
    }

    /// Focus can only go to something already on screen, so wait for it to be drawn.
    private func moveFocus(to target: Focus) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { focus = target }
    }
}
