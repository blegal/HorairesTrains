import Foundation

// MARK: - Gares et panneaux

enum Station: String, CaseIterable, Identifiable, Hashable {
    case laval, rennes, guingamp, plouaret

    var id: String { rawValue }

    /// Code UIC de la gare (fin des identifiants d'arrêt GTFS SNCF).
    var uic: Int32 {
        switch self {
        case .laval: return 87478404
        case .rennes: return 87471003
        case .guingamp: return 87473207
        case .plouaret: return 87473181
        }
    }

    var name: String {
        switch self {
        case .laval: return "Laval"
        case .rennes: return "Rennes"
        case .guingamp: return "Guingamp"
        case .plouaret: return "Plouaret-Trégor"
        }
    }

    static let uics: Set<Int32> = Set(allCases.map(\.uic))
}

enum BoardKind: String, Hashable {
    case departures, arrivals
    var label: String { self == .departures ? "Départs" : "Arrivées" }
}

enum Direction: String, CaseIterable, Identifiable {
    case aller, retour
    var id: String { rawValue }
    var stations: [Station] { self == .aller ? [.laval, .rennes, .plouaret] : [.plouaret, .guingamp, .laval] }
    var label: String { self == .aller ? "Laval → Plouaret" : "Plouaret → Laval" }
}

/// Un des quatre panneaux : départs d'une gare vers la suivante, ou arrivées depuis la précédente.
struct Panel: Identifiable, Hashable {
    let station: Station
    let kind: BoardKind
    /// Gare que le train doit desservir après (départs) ou avant (arrivées) pour être « sur le trajet ».
    let other: Station

    var id: String { "\(station.rawValue)-\(kind.rawValue)" }

    var title: String { "\(kind.label) · \(station.name)" }
    var subtitle: String { kind == .departures ? "vers \(other.name)" : "en provenance de \(other.name)" }

    /// Les quatre panneaux d'un trajet A → B → C : départ A, arrivée B, départ B, arrivée C.
    static func panels(_ d: Direction) -> [Panel] {
        let s = d.stations
        return [
            Panel(station: s[0], kind: .departures, other: s[1]),
            Panel(station: s[1], kind: .arrivals, other: s[0]),
            Panel(station: s[1], kind: .departures, other: s[2]),
            Panel(station: s[2], kind: .arrivals, other: s[1]),
        ]
    }
}

// MARK: - Lignes affichées

struct TimePoint: Hashable {
    let base: Date
    /// Heure temps réel, nil si le train n'a pas d'information temps réel.
    let real: Date?

    var shown: Date { real ?? base }

    var delayMinutes: Int {
        guard let r = real else { return 0 }
        return Int((r.timeIntervalSince(base) / 60).rounded())
    }
}

/// Train d'une ligne de panneau : un train de l'horaire théorique ou un train ajouté en temps réel.
enum TrainRef: Hashable {
    case scheduled(trip: Int32, day: Int32)
    case added(tripID: String, day: Int32)
}

struct BoardRow: Identifiable, Hashable {
    let id: String
    let ref: TrainRef
    let time: TimePoint
    let mode: String
    let number: String
    /// Destination (départs) ou provenance (arrivées).
    let endpoint: String
    /// Le train passe aussi par l'autre gare du panneau.
    let onRoute: Bool
    let cancelled: Bool
    let added: Bool
    let info: String?

    var train: String { number.isEmpty ? mode : "\(mode) \(number)" }
}

/// Fiche d'un train : tous ses arrêts, avec le temps réel quand il existe.
struct TrainDetail {
    struct Stop: Identifiable {
        let id: Int
        let uic: Int32
        let name: String
        let arr: TimePoint?
        let dep: TimePoint?
        let skipped: Bool
    }

    let mode: String
    let number: String
    let day: Date
    let stops: [Stop]
    let cancelled: Bool
    let added: Bool
    let info: String?

    var train: String { number.isEmpty ? mode : "\(mode) \(number)" }
    var origin: String { stops.first?.name ?? "—" }
    var destination: String { stops.last?.name ?? "—" }
}

// MARK: - Horaire théorique (extrait compact du GTFS SNCF)

/// Trains qui desservent nos gares, en tableaux plats :
/// les arrêts du train t sont aux indices stopStart[t] ..< stopStart[t + 1].
struct StaticTimetable {
    var downloaded: Date
    var etag: String
    /// Premier jour couvert par les bits de circulation (numéro de jour, voir Paris.dayNumber).
    var firstDay: Int32
    /// Nombre de mots de 64 bits par train dans dayBits.
    var words: Int32
    var names: [Int32: String]       // UIC → nom de gare
    var modes: [String]
    var tripIDs: [String]
    var numbers: [String]
    var tripMode: [UInt8]
    var stopStart: [Int32]           // trains + 1 entrées
    var stopUIC: [Int32]
    var stopArr: [Int32]             // secondes depuis l'origine du jour de circulation
    var stopDep: [Int32]
    var dayBits: [UInt64]            // trains × words

    var tripCount: Int { tripIDs.count }

    func runs(_ trip: Int, day: Int32) -> Bool {
        let off = Int(day - firstDay)
        guard off >= 0, off < Int(words) * 64 else { return false }
        return dayBits[trip * Int(words) + (off >> 6)] & (1 << UInt64(off & 63)) != 0
    }

    /// Pour chaque gare suivie : (train, indice absolu de l'arrêt) des trains qui la desservent.
    func stationIndex() -> [Int32: [(trip: Int32, stop: Int32)]] {
        var idx: [Int32: [(trip: Int32, stop: Int32)]] = [:]
        for t in 0..<tripCount {
            for s in Int(stopStart[t])..<Int(stopStart[t + 1]) where Station.uics.contains(stopUIC[s]) {
                idx[stopUIC[s], default: []].append((Int32(t), Int32(s)))
            }
        }
        return idx
    }
}

// MARK: - Temps réel (GTFS-RT), réduit aux trains qui desservent nos gares

struct RTStop {
    let uic: Int32
    let arr: Date?
    let dep: Date?
    let skipped: Bool
}

struct RTTrip {
    let tripID: String
    let day: Int32            // numéro du jour de départ
    let relationship: Int     // 0 prévu, 1 ajouté, 3 supprimé
    let stops: [RTStop]
}

struct RTAlert {
    let text: String
    let periods: [(start: Date?, end: Date?)]

    func isActive(at d: Date) -> Bool {
        periods.isEmpty || periods.contains { ($0.start ?? .distantPast) <= d && d <= ($0.end ?? .distantFuture) }
    }
}

struct Realtime {
    var trips: [String: RTTrip] = [:]     // trains prévus, par identifiant
    var added: [RTTrip] = []
    var tripsTimestamp: UInt64 = 0
    var alerts: [String: [RTAlert]] = [:] // clé : préfixe « OCESN1234F »
    var alertsTimestamp: UInt64 = 0
    var alertsFetched: Date?
    var fetched: Date?
}

// MARK: - Dates (heure de Paris)

enum Paris {
    static let tz = TimeZone(identifier: "Europe/Paris")!

    static let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = tz
        c.locale = Locale(identifier: "fr_FR")
        return c
    }()

    static func ymd(_ d: Date) -> Int {
        let c = calendar.dateComponents([.year, .month, .day], from: d)
        return c.year! * 10000 + c.month! * 100 + c.day!
    }

    /// Numéro de jour (jours depuis le 1er janvier 1970) d'une date yyyymmdd, en arithmétique entière.
    static func dayNumber(_ ymd: Int) -> Int32 {
        var y = ymd / 10000
        let m = (ymd / 100) % 100, d = ymd % 100
        if m <= 2 { y -= 1 }
        let era = (y >= 0 ? y : y - 399) / 400
        let yoe = y - era * 400
        let doy = (153 * ((m + 9) % 12) + 2) / 5 + d - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        return Int32(era * 146097 + doe - 719468)
    }

    static func dayNumber(_ d: Date) -> Int32 { dayNumber(ymd(d)) }

    /// Origine des heures GTFS d'un jour de circulation : midi moins 12 h (égal à minuit hors changement d'heure).
    static func serviceOrigin(_ d: Date) -> Date {
        calendar.date(bySettingHour: 12, minute: 0, second: 0, of: d)!.addingTimeInterval(-12 * 3600)
    }

    static func isFriday(_ d: Date) -> Bool { calendar.component(.weekday, from: d) == 6 }
}
