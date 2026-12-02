import CoreLocation
import Observation

/// Finds where the Mac is, or a city by name, as a `SavedLocation` with its time zone and country.
@MainActor
@Observable
final class LocationService: NSObject, CLLocationManagerDelegate {
    enum Failure: LocalizedError {
        case denied, unavailable, notFound

        var errorDescription: String? {
            switch self {
            case .denied: "Location access is off. Turn it on in System Settings, or search for your city."
            case .unavailable: "Couldn't find where this Mac is. Search for your city instead."
            case .notFound: "No place by that name."
            }
        }
    }

    private(set) var isLocating = false

    @ObservationIgnored private let manager = CLLocationManager()
    @ObservationIgnored private let geocoder = CLGeocoder()
    @ObservationIgnored private var pending: CheckedContinuation<CLLocation, Error>?

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
    }

    /// The Mac's own location, asking for permission the first time.
    func current() async throws -> SavedLocation {
        isLocating = true
        defer { isLocating = false }
        let found = try await withCheckedThrowingContinuation { continuation in
            pending?.resume(throwing: Failure.unavailable)
            pending = continuation
            switch manager.authorizationStatus {
            case .notDetermined: manager.requestWhenInUseAuthorization()
            case .denied, .restricted: finish(.failure(Failure.denied))
            default: manager.requestLocation()
            }
        }
        let placemark = try? await geocoder.reverseGeocodeLocation(found).first
        return SavedLocation(placemark: placemark, location: found, isCurrent: true)
    }

    /// Places matching what was typed, e.g. "Amsterdam" or "Rabat, Morocco".
    func search(_ query: String) async throws -> [SavedLocation] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return [] }
        geocoder.cancelGeocode()
        let placemarks = (try? await geocoder.geocodeAddressString(query)) ?? []
        let results = placemarks.compactMap { placemark in
            placemark.location.map { SavedLocation(placemark: placemark, location: $0, isCurrent: false) }
        }
        if results.isEmpty { throw Failure.notFound }
        return results
    }

    private func finish(_ result: Result<CLLocation, Error>) {
        pending?.resume(with: result)
        pending = nil
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        MainActor.assumeIsolated {
            guard pending != nil else { return }
            switch manager.authorizationStatus {
            case .notDetermined: break
            case .denied, .restricted: finish(.failure(Failure.denied))
            default: manager.requestLocation()
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        MainActor.assumeIsolated {
            if let location = locations.last { finish(.success(location)) }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        MainActor.assumeIsolated {
            let denied = (error as? CLError)?.code == .denied
            finish(.failure(denied ? Failure.denied : Failure.unavailable))
        }
    }
}

extension SavedLocation {
    init(placemark: CLPlacemark?, location: CLLocation, isCurrent: Bool) {
        let name = [placemark?.locality ?? placemark?.name, placemark?.country]
            .compactMap { $0 }
            .reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
            .joined(separator: ", ")
        self.init(name: name.isEmpty ? String(format: "%.2f, %.2f", location.coordinate.latitude, location.coordinate.longitude) : name,
                  latitude: location.coordinate.latitude, longitude: location.coordinate.longitude,
                  timeZoneID: placemark?.timeZone?.identifier, countryCode: placemark?.isoCountryCode, isCurrent: isCurrent)
    }
}
