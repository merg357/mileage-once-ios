import Foundation
import CoreLocation
import UserNotifications

/// TripTracker — iOS counterpart of the Android TrackingService for
/// Mileage Once (armed GPS trip tracking). The segmentation contract is
/// mirrored exactly from TrackingService.java:
///  - a trip starts after 2 consecutive fixes at >= 2.0 m/s (effective
///    speed = max of provider-reported and position-derived; GPS-jump
///    segments excluded from the derived speed),
///  - a trip ends after 90 s below the move speed (also closed by disarm
///    or a 600 s GPS-loss timeout),
///  - fixes with accuracy worse than 60 m are rejected, segments implying
///    > 70 m/s are GPS jumps (position adopted, distance not counted),
///  - trips shorter than 0.15 mi are discarded and counted,
///  - completed trips are queued as pending trips for the page to import
///    and acknowledge, state is mirrored to UserDefaults on every fix.
/// Tracking runs ONLY while the user has armed it. iOS has no Android-style
/// foreground service: while armed the tracker requests continuous
/// updates with background location updates enabled and posts a local
/// notification when arming starts, so the armed state is visible.
final class TripTracker: NSObject, CLLocationManagerDelegate {
    private static let metersPerMile = 1609.344
    private static let minTripMiles = 0.15
    private static let maxAccuracyM = 60.0
    private static let moveSpeedMS = 2.0
    private static let maxPlausibleMS = 70.0
    private static let stopAfterMS: Int64 = 90_000
    private static let gpsLossEndMS: Int64 = 600_000

    /// Called on the main queue whenever any JS-visible state changes.
    var onChange: (() -> Void)?

    private let manager = CLLocationManager()
    private let defaults = UserDefaults.standard
    private var tickTimer: Timer?

    // live state (mirrored to UserDefaults, keys prefixed mo.track.)
    private var armed = false
    private var inTrip = false
    private var tripStart: Int64 = 0
    private var firstMoveTime: Int64 = 0
    private var accumMeters = 0.0
    private var lastLat = 0.0, lastLon = 0.0
    private var lastFixTime: Int64 = 0
    private var lastMovingTime: Int64 = 0
    private var moveVotes = 0
    private var fixes = 0
    private var rejected = 0
    private var discarded = 0
    private var lastSpeedMph = -1.0
    private var tripStartLat = 0.0, tripStartLon = 0.0
    private var recent: [[Double]] = [] // {lat, lon, timeMs}
    private(set) var notifGranted = true

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.distanceFilter = 3
        manager.activityType = .automotiveNavigation
        manager.allowsBackgroundLocationUpdates = true
        manager.pausesLocationUpdatesAutomatically = false
        manager.showsBackgroundLocationIndicator = true
        restore()
        refreshNotifCache()
        // Sticky-restart equivalent: a relaunch while still armed resumes
        // updates (the Android service resumes via START_STICKY + prefs).
        if armed && hasPermission() {
            manager.startUpdatingLocation()
            scheduleTick()
        }
    }

    // ---------------- permissions ----------------

    func hasPermission() -> Bool {
        let s = manager.authorizationStatus
        return s == .authorizedWhenInUse || s == .authorizedAlways
    }

    func requestLocationPermission() {
        if manager.authorizationStatus == .notDetermined {
            manager.requestWhenInUseAuthorization()
        }
    }

    func requestNotificationPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { [weak self] _, _ in
            self?.refreshNotifCache()
            DispatchQueue.main.async { self?.onChange?() }
        }
    }

    private func refreshNotifCache() {
        UNUserNotificationCenter.current().getNotificationSettings { [weak self] st in
            self?.notifGranted = (st.authorizationStatus == .authorized
                || st.authorizationStatus == .provisional
                || st.authorizationStatus == .ephemeral)
        }
    }

    // ---------------- arm / disarm ----------------

    @discardableResult
    func startTracking() -> String {
        guard hasPermission() else { return "no-permission" }
        armed = true
        persist()
        manager.startUpdatingLocation()
        scheduleTick()
        postArmedNotification()
        onChange?()
        return "ok"
    }

    @discardableResult
    func stopTracking() -> String {
        if inTrip { endTrip(endTime: lastFixTime > 0 ? lastFixTime : TripTracker.nowMS()) }
        armed = false
        persist()
        manager.stopUpdatingLocation()
        tickTimer?.invalidate(); tickTimer = nil
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ["mo.armed"])
        onChange?()
        return "ok"
    }

    private func postArmedNotification() {
        refreshNotifCache()
        let content = UNMutableNotificationContent()
        content.title = "Mileage Once tracking"
        content.body = "Armed — watching for your next drive"
        let req = UNNotificationRequest(identifier: "mo.armed", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(req, withCompletionHandler: nil)
    }

    private func scheduleTick() {
        tickTimer?.invalidate()
        tickTimer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
            guard let self, self.armed, self.inTrip else { return }
            let now = TripTracker.nowMS()
            if self.lastMovingTime > 0 && now - self.lastMovingTime > TripTracker.stopAfterMS && now - self.lastFixTime > 5000 {
                self.endTrip(endTime: self.lastMovingTime)
                self.persist(); self.onChange?()
            } else if self.lastFixTime > 0 && now - self.lastFixTime > TripTracker.gpsLossEndMS {
                self.endTrip(endTime: self.lastFixTime)
                self.persist(); self.onChange?()
            }
        }
    }

    // ---------------- location fixes ----------------

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        onChange?()
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        for loc in locations {
            if loc.horizontalAccuracy >= 0 { noteShot(loc) }
            process(loc)
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}

    private func process(_ loc: CLLocation) {
        guard armed else { return }
        let t = loc.timestamp.timeIntervalSince1970 > 0
            ? Int64(loc.timestamp.timeIntervalSince1970 * 1000) : TripTracker.nowMS()
        if loc.horizontalAccuracy < 0 || loc.horizontalAccuracy > TripTracker.maxAccuracyM {
            rejected += 1
            return
        }
        let lat = loc.coordinate.latitude, lon = loc.coordinate.longitude
        var segDist = 0.0
        var jump = false
        if lastFixTime > 0 {
            segDist = TripTracker.haversine(lastLat, lastLon, lat, lon)
            let dt = Double(t - lastFixTime) / 1000.0
            if dt > 0 && segDist / dt > TripTracker.maxPlausibleMS { jump = true }
        }
        var derived = 0.0
        if !jump && lastFixTime > 0 && t > lastFixTime {
            derived = segDist / (Double(t - lastFixTime) / 1000.0)
        }
        let speed = loc.speed >= 0 ? max(loc.speed, derived) : derived
        lastSpeedMph = speed * 2.23694

        fixes += 1
        if speed >= TripTracker.moveSpeedMS {
            if moveVotes == 0 { firstMoveTime = t }
            moveVotes += 1
            lastMovingTime = t
        } else {
            moveVotes = 0
        }

        recent.append([lat, lon, Double(t)])
        while recent.count > 24 { recent.removeFirst() }

        if !inTrip && moveVotes >= 2 {
            inTrip = true
            tripStart = firstMoveTime > 0 ? firstMoveTime : t
            tripStartLat = lat; tripStartLon = lon
            accumMeters = 0
            for i in 1..<recent.count {
                let a = recent[i - 1], b = recent[i]
                if a[2] >= Double(firstMoveTime) - 30000 {
                    accumMeters += TripTracker.haversine(a[0], a[1], b[0], b[1])
                }
            }
            if let first = recent.first { tripStartLat = first[0]; tripStartLon = first[1] }
        } else if inTrip && !jump && lastFixTime > 0 {
            accumMeters += segDist
        }

        lastLat = lat; lastLon = lon; lastFixTime = t

        if inTrip && lastMovingTime > 0 && t - lastMovingTime > TripTracker.stopAfterMS {
            endTrip(endTime: lastMovingTime)
        }
        persist()
        onChange?()
    }

    private func endTrip(endTime: Int64) {
        let miles = accumMeters / TripTracker.metersPerMile
        if miles >= TripTracker.minTripMiles {
            let o: [String: Any] = [
                "id": "n\(tripStart)",
                "start": tripStart,
                "end": max(endTime, tripStart),
                "miles": (miles * 100).rounded() / 100,
                "startLat": (tripStartLat * 10000).rounded() / 10000,
                "startLon": (tripStartLon * 10000).rounded() / 10000,
                "endLat": (lastLat * 10000).rounded() / 10000,
                "endLon": (lastLon * 10000).rounded() / 10000
            ]
            appendPending(o)
        } else {
            discarded += 1
        }
        inTrip = false
        accumMeters = 0
        tripStart = 0
        moveVotes = 0
    }

    // ---------------- one-shot location (favorite places) ----------------

    func requestOneShot() {
        guard hasPermission() else { return }
        manager.requestLocation()
    }

    func getLastLocationJSON() -> String {
        if let raw = defaults.string(forKey: "mo.locshot"),
           let data = raw.data(using: .utf8),
           let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let t = o["t"] as? NSNumber,
           TripTracker.nowMS() - t.int64Value < 15 * 60 * 1000 {
            return raw
        }
        if !hasPermission() { return "{\"error\":\"permission\"}" }
        guard let best = manager.location else { return "{\"error\":\"none\"}" }
        let o: [String: Any] = [
            "lat": best.coordinate.latitude,
            "lon": best.coordinate.longitude,
            "t": Int64(best.timestamp.timeIntervalSince1970 * 1000)
        ]
        return TripTracker.jsonString(o) ?? "{\"error\":\"none\"}"
    }

    // CLLocationManagerDelegate one-shot + continuous both arrive via
    // didUpdateLocations; store the freshest fix as the one-shot shot.
    fileprivate func noteShot(_ loc: CLLocation) {
        let o: [String: Any] = [
            "lat": loc.coordinate.latitude,
            "lon": loc.coordinate.longitude,
            "t": TripTracker.nowMS()
        ]
        if let s = TripTracker.jsonString(o) {
            defaults.set(s, forKey: "mo.locshot")
        }
    }

    // ---------------- work-week planner reminder ----------------

    func setWorkReminder(json: String) {
        defaults.set(json, forKey: "mo.workreminder")
        guard let data = json.data(using: .utf8),
              let p = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        scheduleReminder(p)
    }

    func clearWorkReminder() {
        defaults.removeObject(forKey: "mo.workreminder")
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ["mo.workreminder"])
    }

    private func isWorkDay(_ p: [String: Any], _ date: Date) -> Bool {
        let mode = p["mode"] as? String ?? "none"
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone.current
        if mode == "fixed" {
            guard let wd = p["weekdays"] as? [Any], wd.count == 7 else { return false }
            let weekday = cal.component(.weekday, from: date) // Sun=1..Sat=7
            let idx = (weekday + 5) % 7 // Mon=0..Sun=6, as Android
            return (wd[idx] as? Bool) ?? false
        }
        if mode == "cycle" {
            let len = (p["cycleLen"] as? NSNumber)?.intValue ?? 0
            guard len >= 2, let pat = p["cyclePattern"] as? [Any], pat.count >= len else { return false }
            let start = (p["cycleStartEpochDay"] as? NSNumber)?.int64Value ?? 0
            let off = Int(((epochDay(of: date) - start) % Int64(len) + Int64(len)) % Int64(len))
            return (pat[off] as? Bool) ?? false
        }
        return false
    }

    private func epochDay(of date: Date) -> Int64 {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        var local = Calendar(identifier: .gregorian)
        local.timeZone = TimeZone.current
        let c = local.dateComponents([.year, .month, .day], from: date)
        guard let d = utc.date(from: c) else { return 0 }
        return Int64(floor(d.timeIntervalSince1970 / 86400))
    }

    private func scheduleReminder(_ p: [String: Any]) {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: ["mo.workreminder"])
        let hour = max(0, min(23, (p["hour"] as? NSNumber)?.intValue ?? 7))
        let minute = max(0, min(59, (p["minute"] as? NSNumber)?.intValue ?? 0))
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone.current
        let now = Date()
        for i in 0..<370 {
            guard let d = cal.date(byAdding: .day, value: i, to: cal.startOfDay(for: now)) else { continue }
            guard isWorkDay(p, d) else { continue }
            var comps = cal.dateComponents([.year, .month, .day], from: d)
            comps.hour = hour; comps.minute = minute; comps.second = 0
            guard let when = cal.date(from: comps), when > now else { continue }
            let content = UNMutableNotificationContent()
            content.title = "Work day today"
            content.body = "Your commute is planned for today — open Mileage Once and tap Log commute."
            content.sound = .default
            let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
            center.add(UNNotificationRequest(identifier: "mo.workreminder", content: content, trigger: trigger), withCompletionHandler: nil)
            return
        }
    }

    // ---------------- state / pending trips ----------------

    func stateJSON() -> String {
        var o: [String: Any] = [
            "armed": armed,
            "inTrip": inTrip,
            "tripMiles": inTrip ? (accumMeters / TripTracker.metersPerMile * 10).rounded() / 10 : 0,
            "fixes": fixes,
            "rejected": rejected,
            "discarded": discarded
        ]
        if lastSpeedMph < 0 { o["speedMph"] = NSNull() }
        else { o["speedMph"] = (lastSpeedMph * 10).rounded() / 10 }
        return TripTracker.jsonString(o) ?? "{\"armed\":false,\"inTrip\":false,\"tripMiles\":0,\"speedMph\":null,\"fixes\":0,\"discarded\":0}"
    }

    private func readPending() -> [[String: Any]] {
        guard let raw = defaults.string(forKey: "mo.pendingTrips"),
              let data = raw.data(using: .utf8),
              let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [] }
        return arr
    }

    private func writePending(_ arr: [[String: Any]]) {
        if let s = TripTracker.jsonString(arr) { defaults.set(s, forKey: "mo.pendingTrips") }
    }

    private func appendPending(_ trip: [String: Any]) {
        var arr = readPending()
        arr.append(trip)
        writePending(arr)
    }

    func pendingJSON() -> String {
        return defaults.string(forKey: "mo.pendingTrips") ?? "[]"
    }

    func ackTrip(id: String) {
        writePending(readPending().filter { ($0["id"] as? String) != id })
    }

    // ---------------- persistence ----------------

    private func persist() {
        defaults.set(armed, forKey: "mo.track.armed")
        defaults.set(inTrip, forKey: "mo.track.inTrip")
        defaults.set(tripStart, forKey: "mo.track.tripStart")
        defaults.set(accumMeters, forKey: "mo.track.accumMeters")
        defaults.set(lastLat, forKey: "mo.track.lastLat")
        defaults.set(lastLon, forKey: "mo.track.lastLon")
        defaults.set(lastFixTime, forKey: "mo.track.lastFixTime")
        defaults.set(lastMovingTime, forKey: "mo.track.lastMovingTime")
        defaults.set(fixes, forKey: "mo.track.fixes")
        defaults.set(rejected, forKey: "mo.track.rejected")
        defaults.set(discarded, forKey: "mo.track.discarded")
        defaults.set(lastSpeedMph, forKey: "mo.track.lastSpeedMph")
        defaults.set(tripStartLat, forKey: "mo.track.tripStartLat")
        defaults.set(tripStartLon, forKey: "mo.track.tripStartLon")
    }

    private func restore() {
        armed = defaults.bool(forKey: "mo.track.armed")
        inTrip = defaults.bool(forKey: "mo.track.inTrip")
        tripStart = Int64(defaults.integer(forKey: "mo.track.tripStart"))
        accumMeters = defaults.double(forKey: "mo.track.accumMeters")
        lastLat = defaults.double(forKey: "mo.track.lastLat")
        lastLon = defaults.double(forKey: "mo.track.lastLon")
        lastFixTime = Int64(defaults.integer(forKey: "mo.track.lastFixTime"))
        lastMovingTime = Int64(defaults.integer(forKey: "mo.track.lastMovingTime"))
        fixes = defaults.integer(forKey: "mo.track.fixes")
        rejected = defaults.integer(forKey: "mo.track.rejected")
        discarded = defaults.integer(forKey: "mo.track.discarded")
        lastSpeedMph = defaults.object(forKey: "mo.track.lastSpeedMph") == nil ? -1 : defaults.double(forKey: "mo.track.lastSpeedMph")
        tripStartLat = defaults.double(forKey: "mo.track.tripStartLat")
        tripStartLon = defaults.double(forKey: "mo.track.tripStartLon")
    }

    // ---------------- helpers ----------------

    static func nowMS() -> Int64 { Int64(Date().timeIntervalSince1970 * 1000) }

    static func jsonString(_ obj: Any) -> String? {
        guard let data = try? JSONSerialization.data(withJSONObject: obj) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func haversine(_ lat1: Double, _ lon1: Double, _ lat2: Double, _ lon2: Double) -> Double {
        let r = 6371000.0
        let dLat = (lat2 - lat1) * .pi / 180
        let dLon = (lon2 - lon1) * .pi / 180
        let a = sin(dLat / 2) * sin(dLat / 2)
            + cos(lat1 * .pi / 180) * cos(lat2 * .pi / 180) * sin(dLon / 2) * sin(dLon / 2)
        return 2 * r * asin(min(1, sqrt(a)))
    }
}
