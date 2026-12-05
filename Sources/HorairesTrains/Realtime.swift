import Foundation

/// Temps réel SNCF (GTFS-RT), en open data sans clé via transport.data.gouv.fr.
enum RealtimeLoader {
    static let tripUpdatesURL = URL(string: "https://proxy.transport.data.gouv.fr/resource/sncf-gtfs-rt-trip-updates")!
    static let alertsURL = URL(string: "https://proxy.transport.data.gouv.fr/resource/sncf-gtfs-rt-service-alerts")!
    /// Les alertes changent peu : relues toutes les 5 minutes seulement.
    static let alertsInterval: TimeInterval = 300

    /// Session sans cache disque ni cookies : les flux changent à chaque minute.
    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.urlCache = nil
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.timeoutIntervalForRequest = 30
        c.httpMaximumConnectionsPerHost = 2
        return URLSession(configuration: c)
    }()

    /// Met à jour `rt`. L'analyse est sautée quand l'horodatage du flux n'a pas changé.
    /// Renvoie vrai si quelque chose a changé.
    static func update(_ rt: inout Realtime, alertKeys: Set<String>) async throws -> Bool {
        let wantAlerts = rt.alertsFetched.map { Date().timeIntervalSince($0) >= alertsInterval } ?? true
        async let tu = fetch(tripUpdatesURL)
        async let al: Data? = wantAlerts ? (try? await fetch(alertsURL)) : nil
        let tuData = try await tu
        var changed = false

        let ts = tuData.withUnsafeBytes { PB.headerTimestamp(PB.buf($0)) }
        if ts == 0 || ts != rt.tripsTimestamp {
            let (trips, added) = Perf.measure("analyse trip updates") { tuData.withUnsafeBytes { parseTripUpdates(PB.buf($0)) } }
            rt.trips = trips; rt.added = added; rt.tripsTimestamp = ts
            changed = true
        }
        if let alData = await al {
            rt.alertsFetched = Date()
            let ats = alData.withUnsafeBytes { PB.headerTimestamp(PB.buf($0)) }
            if ats == 0 || ats != rt.alertsTimestamp {
                let keys = alertKeys.union(rt.added.map { alertKey($0.tripID) })
                rt.alerts = Perf.measure("analyse alertes") { alData.withUnsafeBytes { parseAlerts(PB.buf($0), keys: keys) } }
                rt.alertsTimestamp = ats
                changed = true
            }
        }
        rt.fetched = Date()
        return changed
    }

    private static func fetch(_ url: URL) async throws -> Data {
        let (data, resp) = try await session.data(from: url)
        if let code = (resp as? HTTPURLResponse)?.statusCode, code != 200 {
            throw NSError(domain: "HorairesTrains", code: code,
                          userInfo: [NSLocalizedDescriptionKey: "Temps réel SNCF indisponible (HTTP \(code))."])
        }
        return data
    }

    /// Préfixe commun aux identifiants de trains du temps réel et des alertes : « OCESN8631F ».
    static func alertKey(_ tripID: String) -> String {
        var out = ""
        var sawDigit = false
        for ch in tripID {
            out.append(ch)
            if ch.isNumber { sawDigit = true } else if sawDigit { break }
        }
        return out
    }

    // MARK: - FeedMessage → TripUpdate (seuls les trains qui desservent nos gares sont gardés)

    static func parseTripUpdates(_ p: UnsafeBufferPointer<UInt8>) -> ([String: RTTrip], [RTTrip]) {
        var trips: [String: RTTrip] = [:], added: [RTTrip] = []
        var stops: [RTStop] = []
        stops.reserveCapacity(64)
        var feed = PB.Iterator(p, 0..<p.count)
        while let (f, v) = feed.next() {
            guard f == 2, case .bytes(let entity) = v else { continue }
            var ent = PB.Iterator(p, entity)
            while let (g, w) = ent.next() {
                guard g == 3, case .bytes(let tu) = w else { continue }
                var idRange = 0..<0, startDate = 0, rel = 0
                var relevant = false
                stops.removeAll(keepingCapacity: true)
                var it = PB.Iterator(p, tu)
                while let (h, x) = it.next() {
                    switch (h, x) {
                    case (1, .bytes(let td)):
                        var d = PB.Iterator(p, td)
                        while let (k, y) = d.next() {
                            switch (k, y) {
                            case (1, .bytes(let r)): idRange = r
                            case (3, .bytes(let r)): startDate = PB.int(p, r)
                            case (4, .varint(let r)): rel = Int(r)
                            default: break
                            }
                        }
                    case (2, .bytes(let stu)):
                        var uic: Int32 = 0, arr: Date?, dep: Date?, skipped = false
                        var s = PB.Iterator(p, stu)
                        while let (k, y) = s.next() {
                            switch (k, y) {
                            case (2, .bytes(let ev)): arr = PB.eventTime(p, ev)
                            case (3, .bytes(let ev)): dep = PB.eventTime(p, ev)
                            case (4, .bytes(let r)): uic = CSV.trailingNumber(p, r.lowerBound, r.upperBound)
                            case (5, .varint(let r)): skipped = r == 1
                            default: break
                            }
                        }
                        if Station.uics.contains(uic) { relevant = true }
                        stops.append(RTStop(uic: uic, arr: arr, dep: dep, skipped: skipped))
                    default: break
                    }
                }
                guard relevant, !idRange.isEmpty else { continue }
                let trip = RTTrip(tripID: PB.string(p, idRange), day: Paris.dayNumber(startDate),
                                  relationship: rel, stops: stops)
                if rel == 1 { added.append(trip) } else { trips[trip.tripID] = trip }
            }
        }
        return (trips, added)
    }

    // MARK: - FeedMessage → Alert (seules les alertes de nos trains sont décodées)

    static func parseAlerts(_ p: UnsafeBufferPointer<UInt8>, keys: Set<String>) -> [String: [RTAlert]] {
        var out: [String: [RTAlert]] = [:]
        var feed = PB.Iterator(p, 0..<p.count)
        while let (f, v) = feed.next() {
            guard f == 2, case .bytes(let entity) = v else { continue }
            var ent = PB.Iterator(p, entity)
            while let (g, w) = ent.next() {
                guard g == 5, case .bytes(let alert) = w else { continue }
                // Premier passage : à qui s'adresse l'alerte ?
                var mine: [String] = []
                var a = PB.Iterator(p, alert)
                while let (h, x) = a.next() {
                    guard h == 5, case .bytes(let sel) = x else { continue }
                    var e = PB.Iterator(p, sel)
                    while let (k, y) = e.next() {
                        guard k == 4, case .bytes(let td) = y else { continue }
                        var t = PB.Iterator(p, td)
                        while let (kk, z) = t.next() {
                            if kk == 1, case .bytes(let r) = z {
                                let key = alertKey(PB.string(p, r))
                                if keys.contains(key) { mine.append(key) }
                            }
                        }
                    }
                }
                guard !mine.isEmpty else { continue }
                // Second passage : périodes et textes.
                var periods: [(start: Date?, end: Date?)] = []
                var header: [String: String] = [:], desc: [String: String] = [:]
                a = PB.Iterator(p, alert)
                while let (h, x) = a.next() {
                    guard case .bytes(let b) = x else { continue }
                    switch h {
                    case 1:
                        var s: Date?, e: Date?
                        var it = PB.Iterator(p, b)
                        while let (k, y) = it.next() {
                            if case .varint(let t) = y, t > 0 {
                                let d = Date(timeIntervalSince1970: TimeInterval(t))
                                if k == 1 { s = d } else if k == 2 { e = d }
                            }
                        }
                        periods.append((s, e))
                    case 10: header = PB.translations(p, b)
                    case 11: desc = PB.translations(p, b)
                    default: break
                    }
                }
                let h = pick(header), d = pick(desc).map(cleanHTML)
                let text: String?
                if let h { text = (d == nil || d!.isEmpty || d == h) ? h : "\(h) — \(d!)" } else { text = d }
                guard let text, !text.isEmpty else { continue }
                let parsed = RTAlert(text: text, periods: periods)
                for k in Set(mine) { out[k, default: []].append(parsed) }
            }
        }
        return out
    }

    private static func pick(_ t: [String: String]) -> String? {
        t["fr"] ?? t["FR"] ?? t[""] ?? t.values.first
    }
}

func cleanHTML(_ s: String) -> String {
    s.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
        .replacingOccurrences(of: "&nbsp;", with: " ")
        .replacingOccurrences(of: "&amp;", with: "&")
        .replacingOccurrences(of: "&#39;", with: "'")
        .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        .trimmingCharacters(in: .whitespaces)
}

// MARK: - Lecteur protobuf minimal (format filaire), sans copie

enum PB {
    enum Value {
        case varint(UInt64)
        case bytes(Range<Int>)
        case fixed
    }

    static func buf(_ raw: UnsafeRawBufferPointer) -> UnsafeBufferPointer<UInt8> { raw.bindMemory(to: UInt8.self) }

    struct Iterator {
        let p: UnsafeBufferPointer<UInt8>
        var i: Int
        let end: Int

        init(_ p: UnsafeBufferPointer<UInt8>, _ r: Range<Int>) { self.p = p; i = r.lowerBound; end = r.upperBound }

        private mutating func varint() -> UInt64? {
            var r: UInt64 = 0, s: UInt64 = 0
            while i < end {
                let c = p[i]; i += 1
                r |= UInt64(c & 0x7f) << s
                if c < 0x80 { return r }
                s += 7
                if s > 63 { return nil }
            }
            return nil
        }

        mutating func next() -> (Int, Value)? {
            guard i < end, let key = varint() else { return nil }
            let field = Int(key >> 3)
            switch key & 7 {
            case 0:
                guard let v = varint() else { return nil }
                return (field, .varint(v))
            case 2:
                guard let l = varint(), Int(l) <= end - i else { return nil }
                let r = i..<(i + Int(l))
                i += Int(l)
                return (field, .bytes(r))
            case 1:
                guard end - i >= 8 else { return nil }
                i += 8; return (field, .fixed)
            case 5:
                guard end - i >= 4 else { return nil }
                i += 4; return (field, .fixed)
            default:
                return nil
            }
        }
    }

    static func string(_ p: UnsafeBufferPointer<UInt8>, _ r: Range<Int>) -> String {
        String(decoding: UnsafeBufferPointer(rebasing: p[r]), as: UTF8.self)
    }

    static func int(_ p: UnsafeBufferPointer<UInt8>, _ r: Range<Int>) -> Int {
        var v = 0
        for i in r { let c = p[i]; if c >= 48 && c <= 57 { v = v * 10 + Int(c - 48) } }
        return v
    }

    /// FeedMessage.header.timestamp, lu sans parcourir le reste du flux.
    static func headerTimestamp(_ p: UnsafeBufferPointer<UInt8>) -> UInt64 {
        var feed = Iterator(p, 0..<p.count)
        while let (f, v) = feed.next() {
            guard f == 1, case .bytes(let h) = v else { continue }
            var it = Iterator(p, h)
            while let (k, w) = it.next() { if k == 3, case .varint(let t) = w { return t } }
            return 0
        }
        return 0
    }

    /// StopTimeEvent : champ 2 = heure absolue (secondes Unix).
    static func eventTime(_ p: UnsafeBufferPointer<UInt8>, _ r: Range<Int>) -> Date? {
        var it = Iterator(p, r)
        while let (k, v) = it.next() {
            if k == 2, case .varint(let x) = v, x > 0 { return Date(timeIntervalSince1970: TimeInterval(Int64(bitPattern: x))) }
        }
        return nil
    }

    /// TranslatedString → [langue: texte].
    static func translations(_ p: UnsafeBufferPointer<UInt8>, _ r: Range<Int>) -> [String: String] {
        var out: [String: String] = [:]
        var it = Iterator(p, r)
        while let (k, v) = it.next() {
            guard k == 1, case .bytes(let tr) = v else { continue }
            var text = "", lang = ""
            var t = Iterator(p, tr)
            while let (kk, w) = t.next() {
                if case .bytes(let s) = w { if kk == 1 { text = string(p, s) } else if kk == 2 { lang = string(p, s) } }
            }
            out[lang] = text
        }
        return out
    }
}
