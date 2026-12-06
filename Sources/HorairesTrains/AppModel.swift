import Foundation
import SwiftUI
import AppKit

@MainActor
final class AppModel: ObservableObject {
    @Published var direction: Direction {
        didSet { UserDefaults.standard.set(direction.rawValue, forKey: "direction"); recompute() }
    }
    /// Onglet affiché : « Mon trajet », « Tous les trains » (quatre panneaux du trajet) ou « Gare »
    /// (départs et arrivées d'une gare choisie). Mémorisé.
    @Published var tab: Tab {
        didSet { UserDefaults.standard.set(tab.rawValue, forKey: "tab"); recompute() }
    }
    /// Gare de l'onglet Gare (code UIC) et son nom. Mémorisés.
    @Published private(set) var stationUIC: Int32
    @Published private(set) var stationName: String
    @Published var day: Date = Paris.calendar.startOfDay(for: .now) { didSet { recompute() } }
    /// Numéros de train séparés par des virgules ; vide : tous les trains. Mémorisé.
    @Published var trainFilter: String {
        didSet {
            UserDefaults.standard.set(trainFilter, forKey: "trainFilter")
            let n = Self.parseNumbers(trainFilter)
            if n != filterNumbers { filterNumbers = n; recompute() }
        }
    }
    private(set) var filterNumbers: Set<String> = []
    /// Sons quand un train du filtre prend du retard ou arrive à une gare de descente. Mémorisé.
    @Published var soundAlerts: Bool { didSet { UserDefaults.standard.set(soundAlerts, forKey: "soundAlerts") } }
    /// Dernière alerte, affichée dans la barre d'état.
    @Published private(set) var lastAlert: String?
    private var watcher = AlertWatcher()

    @Published private(set) var rows: [String: [BoardRow]] = [:]
    @Published private(set) var loadingMessage: String?
    @Published private(set) var error: String?
    @Published private(set) var timetableDate: Date?
    @Published private(set) var realtimeFetched: Date?
    @Published private(set) var realtimeError: String?
    /// Fenêtre visible à l'écran : sinon, ni rafraîchissement réseau ni horloge.
    @Published private(set) var visible = true

    private var table: Timetable?
    private var realtime = Realtime()
    private var started = false
    private var refreshing = false
    private var lastRefresh: Date?
    private var wake: CheckedContinuation<Void, Never>?
    private var wakeID = 0

    static let interval: TimeInterval = 60

    init() {
        let saved = UserDefaults.standard.string(forKey: "direction").flatMap(Direction.init(rawValue:))
        direction = saved ?? .aller
        let f = UserDefaults.standard.string(forKey: "trainFilter") ?? ""
        trainFilter = f
        filterNumbers = Self.parseNumbers(f)
        soundAlerts = UserDefaults.standard.object(forKey: "soundAlerts") as? Bool ?? true
        tab = UserDefaults.standard.string(forKey: "tab").flatMap(Tab.init(rawValue:)) ?? .route
        let uic = Int32(UserDefaults.standard.integer(forKey: "stationUIC"))
        stationUIC = uic != 0 ? uic : Station.rennes.uic
        stationName = UserDefaults.standard.string(forKey: "stationName") ?? Station.rennes.name
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeOcclusionStateNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.visibilityChanged() }
        }
    }

    var panels: [Panel] { stationTab ? Panel.station(uic: stationUIC, name: stationName) : Panel.panels(direction) }

    /// Gares en gras dans la fiche d'un train : celles du trajet, ou la gare de l'onglet Gare.
    var routeUICs: Set<Int32> { stationTab ? [stationUIC] : Set(direction.stations.map(\.uic)) }

    var stationTab: Bool { tab == .station }

    /// Onglet « Mon trajet » : seuls les trains du trajet, et ceux du filtre s'il y en a un.
    var routeMode: Bool { tab == .route }

    /// Gares desservies, pour le choix de la gare de l'onglet Gare.
    var stations: [(uic: Int32, name: String)] { table?.stations ?? [] }

    func selectStation(uic: Int32, name: String) {
        UserDefaults.standard.set(Int(uic), forKey: "stationUIC")
        UserDefaults.standard.set(name, forKey: "stationName")
        stationUIC = uic
        stationName = name
        if stationTab { recompute() } else { tab = .station }
    }

    var isToday: Bool { Paris.calendar.isDateInToday(day) }

    // MARK: - Boucle de rafraîchissement

    /// Horaire théorique une fois par jour, temps réel chaque minute tant que la fenêtre est visible.
    func run() async {
        guard !started else { return }
        started = true
        if let cached = GTFSLoader.cached() { install(cached) }
        while !Task.isCancelled {
            // Fenêtre cachée : seul le temps réel des trains du filtre reste suivi, tant qu'il en reste à venir aujourd'hui.
            if visible || (soundAlerts && watcher.pending) { await refresh() }
            await sleepUntilNextTick()
        }
    }

    /// Attend la prochaine minute, ou le retour de la fenêtre à l'écran.
    private func sleepUntilNextTick() async {
        wakeID &+= 1
        let id = wakeID
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            wake = c
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(Self.interval), tolerance: .seconds(5))
                if self?.wakeID == id { self?.resume() }
            }
        }
    }

    private func resume() {
        wake?.resume()
        wake = nil
    }

    private func visibilityChanged() {
        visible = NSApp.occlusionState.contains(.visible)
        // De retour à l'écran avec des données de plus d'une minute : rafraîchir tout de suite.
        if visible, Date().timeIntervalSince(lastRefresh ?? .distantPast) >= Self.interval { resume() }
    }

    func refresh(forceStatic: Bool = false) async {
        guard !refreshing else { return }
        refreshing = true
        defer { refreshing = false; lastRefresh = Date() }

        if forceStatic || table == nil || !Paris.calendar.isDateInToday(table!.tt.downloaded) {
            if table == nil { loadingMessage = "Téléchargement des horaires SNCF (6 Mo)…" }
            do {
                let current = table?.tt
                let tt = try await Perf.measure("horaire théorique") { try await GTFSLoader.update(current, force: forceStatic) }
                if tt.etag != current?.etag || table == nil { install(tt) } else { timetableDate = tt.downloaded }
                error = nil
            } catch {
                self.error = "Horaires SNCF indisponibles : \(error.localizedDescription)"
            }
            loadingMessage = nil
        }

        var rt = realtime
        do {
            let changed = try await Perf.measure("temps réel (téléchargement + analyse)") {
                try await RealtimeLoader.update(&rt, alertKeys: table?.alertKeySet ?? [])
            }
            realtime = rt
            realtimeFetched = rt.fetched
            realtimeError = nil
            if changed { recompute() } else { recomputeIfMinuteChanged() }
            checkAlerts()
        } catch {
            realtimeError = "Temps réel indisponible"
            recomputeIfMinuteChanged()
        }
    }

    private func install(_ tt: StaticTimetable) {
        table = Timetable(tt)
        timetableDate = tt.downloaded
        recompute()
    }

    // MARK: - Panneaux

    private var lastComputeMinute = 0

    /// Même sans nouveau temps réel, les trains passés sortent des panneaux au fil des minutes.
    private func recomputeIfMinuteChanged() {
        if isToday, Int(Date().timeIntervalSince1970 / 60) != lastComputeMinute { recompute() }
    }

    func recompute() {
        guard let table else { return }
        lastComputeMinute = Int(Date().timeIntervalSince1970 / 60)
        let from: Date? = isToday ? Date().addingTimeInterval(-5 * 60) : nil
        var r: [String: [BoardRow]] = [:]
        Perf.measure("panneaux") {
            for p in panels {
                var list = Board.rows(p, day: day, from: from, onlyRoute: routeMode, table: table, rt: realtime)
                // Le filtre s'applique à « Mon trajet » ; « Tous les trains » et l'onglet Gare servent à choisir les trains à filtrer.
                if routeMode && !filterNumbers.isEmpty { list.removeAll { !filterNumbers.contains($0.number) } }
                r[p.id] = list
            }
        }
        // Ne publier que si le contenu change : SwiftUI ne redessine alors rien.
        if r != rows { rows = r }
    }

    // MARK: - Alertes

    private func checkAlerts() {
        guard let table else { return }
        let now = Date()
        let events = watcher.update(filter: filterNumbers, table: table, rt: realtime, now: now)
        guard !events.isEmpty else { return }
        var delays: [String] = [], arrivals: [String] = []
        for e in events {
            switch e {
            case .delay(let t): delays.append(t)
            case .arrival(let t): arrivals.append(t)
            }
        }
        lastAlert = "\(Fmt.hour.string(from: now)) · " + (delays + arrivals).joined(separator: " · ")
        guard soundAlerts else { return }
        if !delays.isEmpty { Chime.play(.delay) }
        if !arrivals.isEmpty {
            if delays.isEmpty { Chime.play(.arrival) }
            else { Task { try? await Task.sleep(for: .seconds(2)); Chime.play(.arrival) } }
        }
    }

    /// « 8642, 855830 » → {"8642", "855830"} ; virgules, points-virgules et espaces acceptés.
    static func parseNumbers(_ s: String) -> Set<String> {
        Set(s.split(whereSeparator: { $0 == "," || $0 == ";" || $0.isWhitespace }).map(String.init))
    }

    /// Ajoute le numéro au filtre, ou l'en retire s'il y est déjà (clic droit en mode « Tous les trains »).
    func toggleFilter(_ number: String) {
        guard !number.isEmpty else { return }
        var list = trainFilter.split(whereSeparator: { $0 == "," || $0 == ";" || $0.isWhitespace }).map(String.init)
        if let i = list.firstIndex(of: number) { list.remove(at: i) } else { list.append(number) }
        trainFilter = list.joined(separator: ", ")
    }

    /// Fiche d'un train, à jour du dernier temps réel reçu.
    func detail(_ row: BoardRow) -> TrainDetail? {
        guard let table else { return nil }
        return Board.detail(row.ref, table: table, rt: realtime)
    }

    // MARK: - Navigation dans les jours

    func shiftDay(_ n: Int) {
        day = Paris.calendar.date(byAdding: .day, value: n, to: day) ?? day
    }

    func goToday() { day = Paris.calendar.startOfDay(for: .now) }

    func goFriday() {
        let cal = Paris.calendar
        let today = cal.startOfDay(for: .now)
        day = Paris.isFriday(today) ? today
            : cal.nextDate(after: today, matching: DateComponents(weekday: 6), matchingPolicy: .nextTime) ?? today
    }
}
