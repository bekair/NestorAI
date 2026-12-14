import CoreLocation
import Foundation
import Observation

/// Knows roughly where the user is ("Çankaya, Ankara, Türkiye") so Gemini can answer
/// "here" questions (weather, nearby places). Asks for permission once, at first launch;
/// only the city-level place name is ever shared, and only if the user allows it.
@Observable
@MainActor
final class LocationService: NSObject, CLLocationManagerDelegate {
    static let shared = LocationService()

    private(set) var authorization: CLAuthorizationStatus
    private(set) var place: String?
    private(set) var placeUpdatedAt: Date?
    /// Last fix rounded to ~1 km, kept for weather lookups while locked.
    private(set) var approximateCoordinate: CLLocationCoordinate2D?

    @ObservationIgnored private let manager = CLLocationManager()
    @ObservationIgnored private let geocoder = CLGeocoder()
    @ObservationIgnored private var lastGeocode: CLLocation?

    private static let placeKey = "cachedPlace"
    private static let placeDateKey = "cachedPlaceDate"
    private static let latKey = "cachedLatitude"
    private static let lonKey = "cachedLongitude"

    private override init() {
        authorization = manager.authorizationStatus
        place = UserDefaults.standard.string(forKey: Self.placeKey)
        placeUpdatedAt = UserDefaults.standard.object(forKey: Self.placeDateKey) as? Date
        if let lat = UserDefaults.standard.object(forKey: Self.latKey) as? Double,
           let lon = UserDefaults.standard.object(forKey: Self.lonKey) as? Double {
            approximateCoordinate = CLLocationCoordinate2D(latitude: lat, longitude: lon)
        }
        super.init()
        manager.delegate = self
        // A city is enough; coarse accuracy is faster and saves battery.
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
    }

    var isAuthorized: Bool {
        authorization == .authorizedWhenInUse || authorization == .authorizedAlways
    }

    /// Whether the user lets Nestor tell Gemini their city (Settings toggle, default on).
    static var sharingEnabled: Bool {
        UserDefaults.standard.object(forKey: StorageKeys.shareLocation) as? Bool ?? true
    }

    /// The place to give Gemini, or nil when unknown or sharing is off.
    var placeForAssistant: String? {
        Self.sharingEnabled && isAuthorized ? place : nil
    }

    /// Rounded coordinate for weather, or nil when unknown or sharing is off.
    var coordinateForWeather: CLLocationCoordinate2D? {
        Self.sharingEnabled && isAuthorized ? approximateCoordinate : nil
    }

    /// Called on first launch: shows the iOS prompt once (iOS never shows it twice).
    /// Afterwards, refreshes the place.
    func requestPermissionIfNeeded() {
        if authorization == .notDetermined {
            manager.requestWhenInUseAuthorization()
        } else {
            refresh()
        }
    }

    /// Asks for a fresh fix. Works in the foreground; in the background iOS may ignore it,
    /// in which case the cached place is used.
    func refresh() {
        guard isAuthorized, Self.sharingEnabled else { return }
        manager.requestLocation()
    }

    // MARK: - CLLocationManagerDelegate

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor in
            self.authorization = status
            self.refresh()
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else { return }
        Task { @MainActor in
            self.storeApproximate(location)
            self.geocode(location)
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // Keep the cached place.
    }

    // MARK: - Private

    private func storeApproximate(_ location: CLLocation) {
        // Two decimals ≈ 1 km: precise enough for weather, never an exact address.
        let lat = (location.coordinate.latitude * 100).rounded() / 100
        let lon = (location.coordinate.longitude * 100).rounded() / 100
        let changed = approximateCoordinate.map { $0.latitude != lat || $0.longitude != lon } ?? true
        approximateCoordinate = CLLocationCoordinate2D(latitude: lat, longitude: lon)
        UserDefaults.standard.set(lat, forKey: Self.latKey)
        UserDefaults.standard.set(lon, forKey: Self.lonKey)
        if changed { Task { await WeatherProvider.shared.refresh(force: true) } }
    }

    private func geocode(_ location: CLLocation) {
        // Same neighbourhood as last time: nothing to do.
        if let last = lastGeocode, last.distance(from: location) < 1_000, place != nil { return }
        lastGeocode = location
        let locale = Locale(identifier: AssistantLanguage.current.prefersTurkish ? "tr_TR" : "en_US")
        geocoder.reverseGeocodeLocation(location, preferredLocale: locale) { [weak self] placemarks, _ in
            guard let mark = placemarks?.first else { return }
            let parts = [mark.subLocality ?? mark.subAdministrativeArea, mark.locality ?? mark.administrativeArea, mark.country]
                .compactMap { $0 }
            var unique: [String] = []
            for part in parts where !unique.contains(part) { unique.append(part) }
            guard !unique.isEmpty else { return }
            let name = unique.joined(separator: ", ")
            Task { @MainActor in
                guard let self else { return }
                self.place = name
                self.placeUpdatedAt = .now
                UserDefaults.standard.set(name, forKey: Self.placeKey)
                UserDefaults.standard.set(Date.now, forKey: Self.placeDateKey)
            }
        }
    }
}
