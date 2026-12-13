import CoreLocation
import Foundation
import Observation
import WeatherKit

/// Test-only check that WeatherKit works in sideloaded builds (needs the WeatherKit
/// entitlement and the service enabled on the App ID). Not used by Gemini yet.
@Observable
@MainActor
final class WeatherProbe {
    private(set) var isRunning = false
    private(set) var result: String?
    private(set) var succeeded = false
    private(set) var attributionLogo: URL?
    private(set) var attributionLink: URL?

    func run() async {
        isRunning = true
        defer { isRunning = false }
        result = nil

        let location = LocationService.shared.lastLocation
            ?? CLLocation(latitude: 39.9208, longitude: 32.8541) // Ankara, if no fix yet
        do {
            let weather = try await WeatherService.shared.weather(for: location)
            let now = weather.currentWeather
            let today = weather.dailyForecast.first
            var text = "\(now.temperature.formatted(.measurement(width: .abbreviated, usage: .weather))), \(now.condition.description)"
            if let today {
                text += " · today \(today.lowTemperature.formatted(.measurement(width: .narrow, usage: .weather)))–\(today.highTemperature.formatted(.measurement(width: .narrow, usage: .weather)))"
            }
            if LocationService.shared.lastLocation == nil { text += " (Ankara, no location fix yet)" }
            result = text
            succeeded = true

            let attribution = try await WeatherService.shared.attribution
            attributionLogo = attribution.combinedMarkDarkURL
            attributionLink = attribution.legalPageURL
        } catch {
            succeeded = false
            result = "WeatherKit failed: \(error.localizedDescription) [\(String(describing: error))]"
        }
    }
}
