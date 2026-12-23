import CoreLocation
import Darwin
import Foundation

enum WeatherKind: String, CaseIterable {
    case clear = "Clear", cloudy = "Cloudy", fog = "Fog", rain = "Rain", snow = "Snow", storm = "Storm"
}

/// What the city is reacting to, each 0...1.
struct Mood {
    var smog = 0.0              // memory: swap use and pressure
    var busy = 0.0              // CPU load
    var weather = WeatherKind.clear
    var intensity = 0.0         // how hard it's raining/snowing (1 for cloudy/fog)
}

/// Memory and CPU readings, sampled every few seconds. Cheap sysctl/mach calls only.
final class Vitals {
    private(set) var swapUsedGB = 0.0
    private(set) var pressure = 1           // 1 normal, 2 warning, 4 critical
    private(set) var cpu = 0.0              // whole machine, 0...1
    private var lastTicks: (busy: UInt64, total: UInt64)?

    func sample() {
        var swap = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        if sysctlbyname("vm.swapusage", &swap, &size, nil, 0) == 0 {
            swapUsedGB = Double(swap.xsu_used) / 1_073_741_824
        }
        var level: Int32 = 1
        size = MemoryLayout<Int32>.size
        if sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0) == 0 { pressure = Int(level) }

        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
        let ok = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        if ok == KERN_SUCCESS {
            let t = info.cpu_ticks
            let busy = UInt64(t.0) + UInt64(t.1) + UInt64(t.3)        // user, system, nice
            let total = busy + UInt64(t.2)                             // + idle
            if let last = lastTicks, total > last.total {
                cpu = Double(busy - last.busy) / Double(total - last.total)
            }
            lastTicks = (busy, total)
        }
    }

    /// Smog: none under 1.5 GB of swap, thick by 6.5 GB; memory pressure forces it up.
    var smog: Double {
        var s = min(1, max(0, (swapUsedGB - 1.5) / 5))
        if pressure >= 2 { s = max(s, 0.65) }
        if pressure >= 4 { s = 1 }
        return s
    }

    /// Busy: 60% of the whole machine already reads as a city at full tilt.
    var busy: Double { min(1, cpu / 0.6) }

    var smogLabel: String {
        let words = smog < 0.05 ? "clear air" : smog < 0.35 ? "light haze" : smog < 0.7 ? "smoggy" : "heavy smog"
        let p = pressure >= 4 ? ", pressure critical" : pressure >= 2 ? ", pressure warning" : ""
        return String(format: "Memory: swap %.1f GB%@ → %@", swapUsedGB, p, words)
    }

    var busyLabel: String {
        String(format: "CPU: %.0f%% → %@", cpu * 100, busy < 0.2 ? "quiet city" : busy < 0.6 ? "busy city" : "rush hour")
    }
}

/// Current weather at the Mac's rough location, from Open-Meteo (free, no account).
/// Only coordinates rounded to 0.1° (about 10 km) leave the machine.
final class WeatherService: NSObject, CLLocationManagerDelegate {
    private(set) var kind = WeatherKind.clear
    private(set) var intensity = 0.0
    private(set) var status = "Weather: waiting for location"
    var onChange: (() -> Void)?

    private let manager = CLLocationManager()
    private var timer: Timer?
    private let defaults = UserDefaults.standard

    func start() {
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyThreeKilometers
        if defaults.object(forKey: "lat") != nil { fetch() }
        locate()
        timer = Timer.scheduledTimer(withTimeInterval: 15 * 60, repeats: true) { [weak self] _ in
            self?.locate()
            self?.fetch()
        }
    }

    private func locate() {
        switch manager.authorizationStatus {
        case .notDetermined: manager.requestWhenInUseAuthorization()
        case .authorized, .authorizedAlways: manager.requestLocation()
        default: if defaults.object(forKey: "lat") == nil { status = "Weather: Location Services is off for Skyline" }
        }
    }

    func locationManagerDidChangeAuthorization(_ m: CLLocationManager) {
        if m.authorizationStatus == .authorized || m.authorizationStatus == .authorizedAlways { m.requestLocation() }
        else if m.authorizationStatus == .denied || m.authorizationStatus == .restricted {
            status = "Weather: Location Services is off for Skyline"
        }
    }

    func locationManager(_ m: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let c = locations.last?.coordinate else { return }
        let lat = (c.latitude * 10).rounded() / 10, lon = (c.longitude * 10).rounded() / 10
        let moved = defaults.double(forKey: "lat") != lat || defaults.double(forKey: "lon") != lon || defaults.object(forKey: "lat") == nil
        defaults.set(lat, forKey: "lat")
        defaults.set(lon, forKey: "lon")
        if moved { fetch() }
    }

    func locationManager(_ m: CLLocationManager, didFailWithError error: Error) {
        if defaults.object(forKey: "lat") == nil { status = "Weather: couldn't get a location" }
    }

    private func fetch() {
        guard defaults.object(forKey: "lat") != nil else { return }
        let lat = defaults.double(forKey: "lat"), lon = defaults.double(forKey: "lon")
        guard let url = URL(string: "https://api.open-meteo.com/v1/forecast?latitude=\(lat)&longitude=\(lon)&current=weather_code") else { return }
        URLSession.shared.dataTask(with: url) { [weak self] data, _, _ in
            guard let self, let data,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let current = json["current"] as? [String: Any],
                  let code = current["weather_code"] as? Int else { return }
            let (k, i) = WeatherService.decode(code)
            DispatchQueue.main.async {
                self.kind = k
                self.intensity = i
                let time = DateFormatter.localizedString(from: Date(), dateStyle: .none, timeStyle: .short)
                self.status = "Weather: \(k.rawValue.lowercased()) outside (checked \(time))"
                self.onChange?()
            }
        }.resume()
    }

    /// WMO weather codes, as Open-Meteo reports them.
    static func decode(_ code: Int) -> (WeatherKind, Double) {
        switch code {
        case 0, 1: return (.clear, 0)
        case 2, 3: return (.cloudy, 1)
        case 45, 48: return (.fog, 1)
        case 51, 56: return (.rain, 0.25)
        case 53, 55, 57: return (.rain, 0.35)
        case 61, 80: return (.rain, 0.5)
        case 63, 66, 81: return (.rain, 0.75)
        case 65, 67, 82: return (.rain, 1)
        case 71, 77: return (.snow, 0.4)
        case 73, 85: return (.snow, 0.7)
        case 75, 86: return (.snow, 1)
        case 95: return (.storm, 0.8)
        case 96, 99: return (.storm, 1)
        default: return (.cloudy, 1)
        }
    }
}
