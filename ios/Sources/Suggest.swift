import CoreLocation
import Foundation

struct Place: Equatable {
    var city: String
    var country: String
    var label: String { city.isEmpty ? country : city }
}

struct Picks {
    var why: String
    var tracks: [Track]
}

enum Suggest {
    /// Songs from the radios of the artists you play most; recent plays count extra.
    static func forYou(_ history: [Played]) async throws -> Picks {
        var score: [String: Int] = [:]
        for (i, p) in history.enumerated() where !p.artist.isEmpty { score[p.artist, default: 0] += i < 10 ? 3 : 1 }
        let top = score.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.prefix(3).map(\.key)
        var radios: [[Track]] = []
        for name in top {
            var id = history.first { $0.artist == name && $0.artistId != 0 }?.artistId ?? 0
            if id == 0 { id = await Catalog.shared.findArtist(name)?.id ?? 0 }
            if id != 0 { radios.append((try? await Catalog.shared.artistRadio(id)) ?? []) }
        }
        let heard = Set(history.map { $0.title.lowercased() })
        var mixed: [Track] = []
        for i in 0..<25 { for r in radios { if let t = r[safe: i] { mixed.append(t) } } }
        let picks = mixed.unique(\.id).filter { !heard.contains($0.title.lowercased()) }
        if picks.isEmpty { throw AppError("No suggestions right now. Check your connection.") }
        return Picks(why: "Because you play " + top.joined(separator: ", "), tracks: Array(picks.prefix(12)))
    }

    /// Songs for a place: playlists named after the city first, then the country.
    static func around(_ p: Place) async throws -> Picks {
        for q in [p.city, "Top \(p.country)", p.country] where !q.isEmpty {
            let found = try await Catalog.shared.search(q).playlists
            for pl in found.prefix(3) {
                if let full = try? await Catalog.shared.playlist(pl.id), full.tracks.count >= 5 {
                    return Picks(why: "Around \(p.label)", tracks: Array(full.tracks.prefix(30)))
                }
            }
        }
        throw AppError("Nothing found for \(p.label) yet.")
    }
}

/// Where you are, as a city name: only after you turn it on, and only while the app is open. The
/// coordinates go to Apple's own city lookup; the music search only ever gets the city or country.
@MainActor
final class Whereabouts: NSObject, ObservableObject, CLLocationManagerDelegate {
    static let shared = Whereabouts()
    @Published private(set) var on = UserDefaults.standard.bool(forKey: "location.on")
    @Published private(set) var place: Place?
    @Published private(set) var denied = false
    private let manager = CLLocationManager()

    private override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
        manager.distanceFilter = 500
    }

    func turn(_ value: Bool) {
        on = value
        UserDefaults.standard.set(value, forKey: "location.on")
        if value { start() } else {
            manager.stopUpdatingLocation()
            place = nil
        }
    }

    func start() {
        guard on else { return }
        switch manager.authorizationStatus {
        case .notDetermined: manager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse, .authorizedAlways:
            denied = false
            manager.startUpdatingLocation()
        default: denied = true
        }
    }

    func stop() { manager.stopUpdatingLocation() }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in self.start() }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let here = locations.last else { return }
        Task { @MainActor in
            let marks = try? await CLGeocoder().reverseGeocodeLocation(here, preferredLocale: Locale(identifier: "en_US"))
            guard self.on, let m = marks?.first, let country = m.country else { return }
            let found = Place(city: m.locality ?? "", country: country)
            if found != self.place { self.place = found }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}
}
