import CoreLocation
import Foundation
import Observation

/// Current weather and a short forecast from Open-Meteo (free, no key), given to Gemini
/// at the start of each conversation. Only the ~1 km rounded coordinate is sent.
/// Attribution required: "Weather data by Open-Meteo.com" (CC BY 4.0).
/// See docs/FUTURE.md for the planned move to WeatherKit.
@Observable
@MainActor
final class WeatherProvider {
    static let shared = WeatherProvider()

    private(set) var snapshot: WeatherSnapshot?
    private(set) var lastError: String?
    @ObservationIgnored private var inFlight: Task<Void, Never>?

    /// Older than this, the snapshot is refreshed before a conversation.
    private let maxAge: TimeInterval = 20 * 60

    private init() {}

    var isFresh: Bool {
        guard let snapshot else { return false }
        return Date.now.timeIntervalSince(snapshot.fetchedAt) < maxAge
    }

    /// Fetches new weather unless the cached one is fresh. Never throws.
    func refresh(force: Bool = false) async {
        guard force || !isFresh else { return }
        if let inFlight { return await inFlight.value }
        guard let coordinate = LocationService.shared.coordinateForWeather else { return }
        let task = Task { [weak self] in
            do {
                let snapshot = try await Self.fetch(coordinate)
                self?.snapshot = snapshot
                self?.lastError = nil
            } catch {
                self?.lastError = error.localizedDescription
            }
        }
        inFlight = task
        await task.value
        inFlight = nil
    }

    /// Waits at most `timeout` for fresh weather (used at conversation start).
    func refreshIfStale(timeout: TimeInterval) async {
        guard !isFresh else { return }
        await withTaskGroup(of: Void.self) { group in
            group.addTask { await self.refresh() }
            group.addTask { try? await Task.sleep(for: .seconds(timeout)) }
            await group.next()
            group.cancelAll()
        }
    }

    // MARK: - Open-Meteo

    private nonisolated static func fetch(_ c: CLLocationCoordinate2D) async throws -> WeatherSnapshot {
        var components = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        components.queryItems = [
            URLQueryItem(name: "latitude", value: String(format: "%.2f", c.latitude)),
            URLQueryItem(name: "longitude", value: String(format: "%.2f", c.longitude)),
            URLQueryItem(name: "current", value: "temperature_2m,apparent_temperature,relative_humidity_2m,precipitation,weather_code,wind_speed_10m,is_day"),
            URLQueryItem(name: "hourly", value: "temperature_2m,precipitation_probability,weather_code"),
            URLQueryItem(name: "daily", value: "weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max,sunrise,sunset"),
            URLQueryItem(name: "timezone", value: "auto"),
            URLQueryItem(name: "forecast_days", value: "3"),
            URLQueryItem(name: "forecast_hours", value: "12"),
        ]
        var request = URLRequest(url: components.url!)
        request.timeoutInterval = 8
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw URLError(.badServerResponse)
        }
        let decoded = try JSONDecoder().decode(OpenMeteoResponse.self, from: data)
        return WeatherSnapshot(response: decoded, fetchedAt: .now)
    }
}

/// What Gemini gets: plain English lines, so it can say them in any language.
struct WeatherSnapshot {
    let currentLine: String
    let shortLine: String     // for the Settings screen
    let next12Hours: String
    let days: [String]
    let fetchedAt: Date

    fileprivate init(response r: OpenMeteoResponse, fetchedAt: Date) {
        self.fetchedAt = fetchedAt
        let now = r.current
        let condition = WeatherSnapshot.describe(now.weather_code)
        currentLine = "\(Int(now.temperature_2m.rounded()))°C (feels like \(Int(now.apparent_temperature.rounded()))°C), \(condition), humidity \(now.relative_humidity_2m)%, wind \(Int(now.wind_speed_10m.rounded())) km/h"
            + (now.precipitation > 0 ? ", precipitation \(now.precipitation) mm" : "")
        shortLine = "\(Int(now.temperature_2m.rounded()))°C, \(condition)"

        var hours: [String] = []
        for (i, time) in r.hourly.time.enumerated() where i % 3 == 0 {
            let hour = String(time.suffix(5))
            let temp = Int(r.hourly.temperature_2m[i].rounded())
            let rain = r.hourly.precipitation_probability[i].map { ", rain \($0)%" } ?? ""
            hours.append("\(hour) \(temp)°C \(WeatherSnapshot.describe(r.hourly.weather_code[i]))\(rain)")
        }
        next12Hours = hours.joined(separator: "; ")

        let names = ["Today", "Tomorrow", "Day after tomorrow"]
        days = r.daily.time.indices.prefix(3).map { i in
            let rain = r.daily.precipitation_probability_max[i].map { ", rain chance \($0)%" } ?? ""
            return "\(names[i]): \(WeatherSnapshot.describe(r.daily.weather_code[i])), \(Int(r.daily.temperature_2m_min[i].rounded()))–\(Int(r.daily.temperature_2m_max[i].rounded()))°C\(rain), sunrise \(r.daily.sunrise[i].suffix(5)), sunset \(r.daily.sunset[i].suffix(5))"
        }
    }

    /// WMO weather interpretation codes used by Open-Meteo.
    static func describe(_ code: Int) -> String {
        switch code {
        case 0: return "clear sky"
        case 1: return "mainly clear"
        case 2: return "partly cloudy"
        case 3: return "overcast"
        case 45, 48: return "fog"
        case 51, 53, 55: return "drizzle"
        case 56, 57: return "freezing drizzle"
        case 61: return "light rain"
        case 63: return "rain"
        case 65: return "heavy rain"
        case 66, 67: return "freezing rain"
        case 71: return "light snow"
        case 73: return "snow"
        case 75: return "heavy snow"
        case 77: return "snow grains"
        case 80, 81: return "rain showers"
        case 82: return "violent rain showers"
        case 85, 86: return "snow showers"
        case 95: return "thunderstorm"
        case 96, 99: return "thunderstorm with hail"
        default: return "unknown conditions"
        }
    }
}

private struct OpenMeteoResponse: Decodable {
    struct Current: Decodable {
        let temperature_2m: Double
        let apparent_temperature: Double
        let relative_humidity_2m: Int
        let precipitation: Double
        let weather_code: Int
        let wind_speed_10m: Double
    }
    struct Hourly: Decodable {
        let time: [String]
        let temperature_2m: [Double]
        let precipitation_probability: [Int?]
        let weather_code: [Int]
    }
    struct Daily: Decodable {
        let time: [String]
        let weather_code: [Int]
        let temperature_2m_max: [Double]
        let temperature_2m_min: [Double]
        let precipitation_probability_max: [Int?]
        let sunrise: [String]
        let sunset: [String]
    }
    let current: Current
    let hourly: Hourly
    let daily: Daily
}
