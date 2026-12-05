import Foundation

/// Horaire théorique prêt à l'emploi : tableaux compacts plus index calculés une fois au chargement.
final class Timetable {
    let tt: StaticTimetable
    /// UIC → (train, arrêt) des trains qui desservent la gare.
    let byStation: [Int32: [(trip: Int32, stop: Int32)]]
    /// Préfixe d'alerte de chaque train (« OCESN8631F »).
    let alertKeys: [String]
    let alertKeySet: Set<String>

    init(_ tt: StaticTimetable) {
        self.tt = tt
        byStation = tt.stationIndex()
        alertKeys = tt.tripIDs.map(RealtimeLoader.alertKey)
        alertKeySet = Set(alertKeys)
    }
}

/// Construction des lignes d'un panneau à partir de l'horaire théorique et du temps réel.
enum Board {
    static func rows(_ panel: Panel, day: Date, from: Date?, onlyRoute: Bool,
                     table: Timetable, rt: Realtime) -> [BoardRow] {
        let tt = table.tt
        let cal = Paris.calendar
        let dayStart = cal.startOfDay(for: day)
        let dayEnd = cal.date(byAdding: .day, value: 1, to: dayStart)!
        let me = panel.station.uic, other = panel.other.uic
        let dep = panel.kind == .departures
        let entries = table.byStation[me] ?? []
        var out: [BoardRow] = []

        // Trains du jour et trains partis la veille qui passent après minuit.
        for offset in [-1, 0] {
            let serviceDay = cal.date(byAdding: .day, value: offset, to: dayStart)!
            let dayNum = Paris.dayNumber(serviceDay)
            let origin = Paris.serviceOrigin(serviceDay)

            for (t32, s32) in entries {
                let t = Int(t32), k = Int(s32)
                let first = Int(tt.stopStart[t]), last = Int(tt.stopStart[t + 1]) - 1
                if dep ? k == last : k == first { continue }
                guard tt.runs(t, day: dayNum) else { continue }
                let base = origin.addingTimeInterval(TimeInterval(dep ? tt.stopDep[k] : tt.stopArr[k]))
                guard base >= dayStart, base < dayEnd else { continue }

                let onRoute = dep ? tt.stopUIC[(k + 1)...last].contains(other) : tt.stopUIC[first..<k].contains(other)
                if onlyRoute && !onRoute { continue }

                let id = tt.tripIDs[t]
                var cancelled = false
                var real: Date?
                if let live = rt.trips[id], live.day == dayNum {
                    cancelled = live.relationship == 3
                    // Heure temps réel de l'arrêt, sinon dernier retard connu en amont.
                    var lastDelay: TimeInterval = 0
                    var j = 0
                    for idx in first...k {
                        let uic = tt.stopUIC[idx]
                        // Les arrêts du temps réel sont dans le même ordre que ceux de l'horaire.
                        var m = j
                        while m < live.stops.count && live.stops[m].uic != uic { m += 1 }
                        guard m < live.stops.count else { continue }
                        j = m + 1
                        let u = live.stops[m]
                        if let a = u.arr { lastDelay = a.timeIntervalSince(origin) - TimeInterval(tt.stopArr[idx]) }
                        if let d = u.dep, idx < k || dep { lastDelay = d.timeIntervalSince(origin) - TimeInterval(tt.stopDep[idx]) }
                        if idx == k && u.skipped { cancelled = true }
                    }
                    real = base.addingTimeInterval(lastDelay)
                }

                let endUIC = dep ? tt.stopUIC[last] : tt.stopUIC[first]
                out.append(BoardRow(
                    id: "\(id)|\(dayNum)",
                    time: TimePoint(base: base, real: real),
                    mode: tt.modes[Int(tt.tripMode[t])],
                    number: tt.numbers[t],
                    endpoint: tt.names[endUIC] ?? String(endUIC),
                    onRoute: onRoute,
                    cancelled: cancelled,
                    added: false,
                    info: rt.alerts[table.alertKeys[t]]?.first { $0.isActive(at: base) }?.text
                ))
            }
        }

        // Trains ajoutés en temps réel (absents de l'horaire théorique).
        let days = Set([-1, 0].map { Paris.dayNumber(cal.date(byAdding: .day, value: $0, to: dayStart)!) })
        for trip in rt.added where days.contains(trip.day) {
            guard let k = trip.stops.firstIndex(where: { $0.uic == me }) else { continue }
            if dep ? k == trip.stops.count - 1 : k == 0 { continue }
            let s = trip.stops[k]
            guard let t = dep ? (s.dep ?? s.arr) : (s.arr ?? s.dep), t >= dayStart, t < dayEnd else { continue }
            let onRoute = dep ? trip.stops[(k + 1)...].contains { $0.uic == other }
                              : trip.stops[..<k].contains { $0.uic == other }
            if onlyRoute && !onRoute { continue }
            let endUIC = dep ? trip.stops.last!.uic : trip.stops.first!.uic
            let key = RealtimeLoader.alertKey(trip.tripID)
            out.append(BoardRow(
                id: "\(trip.tripID)|\(trip.day)",
                time: TimePoint(base: t, real: t),
                mode: "Train",
                number: String(key.filter(\.isNumber)),
                endpoint: tt.names[endUIC] ?? String(endUIC),
                onRoute: onRoute,
                cancelled: s.skipped,
                added: true,
                info: rt.alerts[key]?.first { $0.isActive(at: t) }?.text
            ))
        }

        if let from { out.removeAll { $0.time.shown < from } }
        out.sort { ($0.time.base, $0.train) < ($1.time.base, $1.train) }
        return out
    }
}
