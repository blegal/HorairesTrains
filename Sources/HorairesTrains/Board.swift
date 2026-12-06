import Foundation

/// Horaire théorique prêt à l'emploi : tableaux compacts plus index calculés une fois au chargement.
final class Timetable {
    let tt: StaticTimetable
    /// UIC → (train, arrêt) des trains qui desservent la gare : nos gares d'emblée, les autres à la demande.
    private var byStation: [Int32: [(trip: Int32, stop: Int32)]]
    /// Gares desservies, par ordre alphabétique (choix de la gare de l'onglet Gare).
    let stations: [(uic: Int32, name: String)]
    /// Préfixe d'alerte de chaque train (« OCESN8631F »).
    var alertKeys: [String] { tt.alertKeys }
    let alertKeySet: Set<String>
    /// Numéro de train → trains de l'horaire (un même numéro circule plusieurs jours, parfois sur plusieurs trajets).
    let byNumber: [String: [Int32]]

    init(_ tt: StaticTimetable) {
        self.tt = tt
        byStation = tt.stationIndex(Station.uics)
        stations = Set(tt.stopUIC).compactMap { u in tt.names[u].map { (u, $0) } }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        byNumber = Dictionary(grouping: (0..<Int32(tt.tripCount)), by: { tt.numbers[Int($0)] })
        alertKeySet = Set(tt.alertKeys)
    }

    /// Trains qui desservent la gare (index calculé au premier appel, ≈ 1 ms, puis gardé).
    func entries(_ uic: Int32) -> [(trip: Int32, stop: Int32)] {
        if let e = byStation[uic] { return e }
        let e = tt.stationIndex([uic])[uic] ?? []
        byStation[uic] = e
        return e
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
        let me = panel.uic, other = panel.other
        let dep = panel.kind == .departures
        let entries = table.entries(me)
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

                let onRoute = other.map { o in dep ? tt.stopUIC[(k + 1)...last].contains(o) : tt.stopUIC[first..<k].contains(o) } ?? false
                if onlyRoute && !onRoute { continue }

                let id = tt.tripHashes[t]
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
                    ref: .scheduled(trip: t32, day: dayNum),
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
            let onRoute = other.map { o in dep ? trip.stops[(k + 1)...].contains { $0.uic == o }
                                               : trip.stops[..<k].contains { $0.uic == o } } ?? false
            if onlyRoute && !onRoute { continue }
            let endUIC = dep ? trip.stops.last!.uic : trip.stops.first!.uic
            let key = RealtimeLoader.alertKey(trip.tripID)
            out.append(BoardRow(
                id: "\(trip.tripID)|\(trip.day)",
                ref: .added(tripID: trip.tripID, day: trip.day),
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

    /// Fiche complète d'un train, calculée seulement quand on clique dessus.
    static func detail(_ ref: TrainRef, table: Timetable, rt: Realtime) -> TrainDetail? {
        let tt = table.tt
        switch ref {
        case let .scheduled(t32, dayNum):
            let t = Int(t32)
            guard t < tt.tripCount else { return nil }
            let first = Int(tt.stopStart[t]), last = Int(tt.stopStart[t + 1]) - 1
            let serviceDay = Date(timeIntervalSince1970: TimeInterval(dayNum) * 86400 + 43200)
            let origin = Paris.serviceOrigin(serviceDay)
            let live = rt.trips[tt.tripHashes[t]].flatMap { $0.day == dayNum ? $0 : nil }
            var stops: [TrainDetail.Stop] = []
            var lastDelay: TimeInterval = 0
            var j = 0
            for idx in first...last {
                let uic = tt.stopUIC[idx]
                let baseArr = origin.addingTimeInterval(TimeInterval(tt.stopArr[idx]))
                let baseDep = origin.addingTimeInterval(TimeInterval(tt.stopDep[idx]))
                var realArr: Date?, realDep: Date?, skipped = false
                if let live {
                    // Arrêts du temps réel dans le même ordre que ceux de l'horaire ; sinon, dernier retard connu.
                    var m = j
                    while m < live.stops.count && live.stops[m].uic != uic { m += 1 }
                    if m < live.stops.count {
                        j = m + 1
                        let u = live.stops[m]
                        skipped = u.skipped
                        if let a = u.arr { lastDelay = a.timeIntervalSince(baseArr) }
                        realArr = u.arr ?? baseArr.addingTimeInterval(lastDelay)
                        if let d = u.dep { lastDelay = d.timeIntervalSince(baseDep) }
                        realDep = u.dep ?? baseDep.addingTimeInterval(lastDelay)
                    } else {
                        realArr = baseArr.addingTimeInterval(lastDelay)
                        realDep = baseDep.addingTimeInterval(lastDelay)
                    }
                }
                stops.append(TrainDetail.Stop(
                    id: idx, uic: uic, name: tt.names[uic] ?? "Gare \(uic)",
                    arr: idx == first ? nil : TimePoint(base: baseArr, real: realArr),
                    dep: idx == last ? nil : TimePoint(base: baseDep, real: realDep),
                    skipped: skipped))
            }
            return TrainDetail(mode: tt.modes[Int(tt.tripMode[t])], number: tt.numbers[t], day: serviceDay,
                               stops: stops, cancelled: live?.relationship == 3, added: false,
                               info: rt.alerts[table.alertKeys[t]]?.first { $0.isActive(at: Date()) }?.text)

        case let .added(tripID, dayNum):
            guard let trip = rt.added.first(where: { $0.tripID == tripID && $0.day == dayNum }) else { return nil }
            let n = trip.stops.count
            let stops = trip.stops.enumerated().map { i, s in
                TrainDetail.Stop(id: i, uic: s.uic, name: tt.names[s.uic] ?? "Gare \(s.uic)",
                                 arr: i == 0 ? nil : (s.arr ?? s.dep).map { TimePoint(base: $0, real: $0) },
                                 dep: i == n - 1 ? nil : (s.dep ?? s.arr).map { TimePoint(base: $0, real: $0) },
                                 skipped: s.skipped)
            }
            let key = RealtimeLoader.alertKey(tripID)
            return TrainDetail(mode: "Train", number: String(key.filter(\.isNumber)),
                               day: Date(timeIntervalSince1970: TimeInterval(dayNum) * 86400 + 43200),
                               stops: stops, cancelled: false, added: true,
                               info: rt.alerts[key]?.first { $0.isActive(at: Date()) }?.text)
        }
    }
}
