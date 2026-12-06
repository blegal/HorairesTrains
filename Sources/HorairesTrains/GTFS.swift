import Foundation

/// Horaires théoriques SNCF (TGV, Intercités, TER) en GTFS, publiés chaque jour en open data, sans clé.
/// Tous les trains sont gardés (onglet Gare : n'importe quelle gare), dans un cache binaire compact.
enum GTFSLoader {
    static let url = URL(string: "https://eu.ftp.opendatasoft.com/sncf/plandata/Export_OpenData_SNCF_GTFS_NewTripId.zip")!

    static var cacheDir: URL {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("HorairesTrains", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private static var cacheURL: URL { cacheDir.appendingPathComponent("horaires.bin") }

    static func cached() -> StaticTimetable? {
        guard let data = try? Data(contentsOf: cacheURL, options: .alwaysMapped) else { return nil }
        return Perf.measure("lecture du cache binaire") { TimetableCodec.decode(data) }
    }

    /// Met à jour l'horaire s'il ne date pas d'aujourd'hui. Le téléchargement est conditionnel (ETag) :
    /// si l'archive n'a pas changé, rien n'est retéléchargé ni réanalysé.
    /// En cas d'échec, l'horaire déjà connu est gardé.
    static func update(_ current: StaticTimetable?, force: Bool = false) async throws -> StaticTimetable {
        if !force, let current, Paris.calendar.isDateInToday(current.downloaded) { return current }
        do {
            var req = URLRequest(url: url)
            req.timeoutInterval = 120
            if !force, let etag = current?.etag, !etag.isEmpty { req.setValue(etag, forHTTPHeaderField: "If-None-Match") }
            let (tmp, resp) = try await URLSession.shared.download(for: req)
            let http = resp as? HTTPURLResponse
            if http?.statusCode == 304, var same = current {
                try? FileManager.default.removeItem(at: tmp)
                same.downloaded = Date()
                save(same)
                return same
            }
            guard http?.statusCode == 200 else {
                throw NSError(domain: "HorairesTrains", code: http?.statusCode ?? 0,
                              userInfo: [NSLocalizedDescriptionKey: "Téléchargement des horaires SNCF impossible (HTTP \(http?.statusCode ?? 0))."])
            }
            let etag = http?.value(forHTTPHeaderField: "ETag") ?? ""
            let tt = try await Task.detached(priority: .utility) { try extractAndParse(tmp, etag: etag) }.value
            save(tt)
            return tt
        } catch {
            if let current { return current }
            throw error
        }
    }

    private static func save(_ tt: StaticTimetable) {
        try? TimetableCodec.encode(tt).write(to: cacheURL, options: .atomic)
    }

    /// Décompresse l'archive dans un dossier temporaire, l'analyse puis efface tout (≈ 110 Mo sur disque).
    private static func extractAndParse(_ zip: URL, etag: String) throws -> StaticTimetable {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("HorairesTrains-\(UUID().uuidString)")
        defer {
            try? FileManager.default.removeItem(at: dir)
            try? FileManager.default.removeItem(at: zip)
        }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        p.arguments = ["-o", "-q", zip.path, "stops.txt", "trips.txt", "stop_times.txt", "calendar_dates.txt", "-d", dir.path]
        try p.run()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else {
            throw NSError(domain: "HorairesTrains", code: Int(p.terminationStatus),
                          userInfo: [NSLocalizedDescriptionKey: "Archive des horaires SNCF illisible."])
        }
        return try Perf.measure("analyse du GTFS") { try autoreleasepool { try parse(dir, etag: etag) } }
    }

    // MARK: - Analyse (octet par octet, fichiers projetés en mémoire)

    static func parse(_ dir: URL, etag: String) throws -> StaticTimetable {
        // 1. stop_times.txt (≈ 90 Mo, trains contigus) : tous les trains.
        var tripHashes: [UInt64] = [], alertKeys: [String] = []
        var tripHash: [UInt64: Int] = [:]
        var tripMode: [UInt8] = []
        var modes: [String] = []
        var stopStart: [Int32] = [0]
        var stopUIC: [Int32] = [], stopArr: [Int32] = [], stopDep: [Int32] = []

        try CSV.scan(dir.appendingPathComponent("stop_times.txt"),
                     ["trip_id", "arrival_time", "departure_time", "stop_id"]) { rows in
            // `rows` reçoit tous les arrêts d'un train à la fois (grâce à la contiguïté).
            guard !rows.rows.isEmpty else { return }
            let mode = rows.modeName(0)
            var mi = modes.firstIndex(of: mode)
            if mi == nil { modes.append(mode); mi = modes.count - 1 }
            tripHash[rows.tripHash] = tripHashes.count
            tripHashes.append(rows.tripHash)
            alertKeys.append(RealtimeLoader.alertKey(rows.tripID))
            tripMode.append(UInt8(mi!))
            for r in rows { stopUIC.append(r.uic); stopArr.append(r.arr); stopDep.append(r.dep) }
            stopStart.append(Int32(stopUIC.count))
        }

        // 2. trips.txt : numéro du train et calendrier (identifiants comparés par empreinte, sans chaîne).
        var numbers = [String](repeating: "", count: tripHashes.count)
        var tripService = [UInt64](repeating: 0, count: tripHashes.count)
        try CSV.lines(dir.appendingPathComponent("trips.txt"), ["trip_id", "service_id", "trip_headsign"]) { f in
            guard let t = tripHash[f.hash(0)] else { return }
            tripService[t] = f.hash(1)
            numbers[t] = f.string(2)
        }

        // 3. calendar_dates.txt : jours de circulation, en bits.
        var serviceDays: [UInt64: [Int32]] = [:]
        for s in tripService { serviceDays[s] = [] }
        var minDay = Int32.max, maxDay = Int32.min
        try CSV.lines(dir.appendingPathComponent("calendar_dates.txt"), ["service_id", "date", "exception_type"]) { f in
            let s = f.hash(0)
            guard serviceDays[s] != nil, f.int(2) == 1 else { return }
            let d = Paris.dayNumber(f.int(1))
            serviceDays[s]!.append(d)
            minDay = min(minDay, d); maxDay = max(maxDay, d)
        }
        if minDay > maxDay { minDay = Paris.dayNumber(Date()); maxDay = minDay }
        let words = Int32((Int(maxDay - minDay) + 64) / 64)
        var dayBits = [UInt64](repeating: 0, count: tripHashes.count * Int(words))
        for t in 0..<tripHashes.count {
            for d in serviceDays[tripService[t]] ?? [] {
                let off = Int(d - minDay)
                dayBits[t * Int(words) + (off >> 6)] |= 1 << UInt64(off & 63)
            }
        }

        // 4. stops.txt : noms des gares desservies (« StopArea:OCE87471003 »).
        let used = Set(stopUIC)
        var names: [Int32: String] = [:]
        try CSV.lines(dir.appendingPathComponent("stops.txt"), ["stop_id", "stop_name"]) { f in
            guard f.hasPrefix(0, "StopArea:OCE") else { return }
            let uic = f.trailingNumber(0)
            if used.contains(uic) { names[uic] = f.string(1) }
        }
        for s in Station.allCases { names[s.uic] = s.name }

        return StaticTimetable(downloaded: Date(), etag: etag, firstDay: minDay, words: words, names: names,
                               modes: modes, tripHashes: tripHashes, alertKeys: alertKeys, numbers: numbers, tripMode: tripMode,
                               stopStart: stopStart, stopUIC: stopUIC, stopArr: stopArr, stopDep: stopDep,
                               dayBits: dayBits)
    }
}

// MARK: - Lecture CSV sans allocation

/// Champs d'une ligne : intervalles d'octets dans le fichier projeté en mémoire.
struct CSVFields {
    let p: UnsafeBufferPointer<UInt8>
    var s: [Int]
    var e: [Int]

    func string(_ k: Int) -> String { String(decoding: UnsafeBufferPointer(rebasing: p[s[k]..<e[k]]), as: UTF8.self) }

    /// Empreinte FNV-1a 64 bits du champ.
    func hash(_ k: Int) -> UInt64 { CSV.fnv(p, s[k], e[k]) }

    func int(_ k: Int) -> Int {
        var v = 0
        for i in s[k]..<e[k] { let c = p[i]; if c >= 48 && c <= 57 { v = v * 10 + Int(c - 48) } }
        return v
    }

    func hasPrefix(_ k: Int, _ prefix: StaticString) -> Bool {
        let n = prefix.utf8CodeUnitCount
        return e[k] - s[k] >= n && memcmp(p.baseAddress! + s[k], prefix.utf8Start, n) == 0
    }

    /// Nombre formé par les chiffres de fin du champ (code UIC).
    func trailingNumber(_ k: Int) -> Int32 { CSV.trailingNumber(p, s[k], e[k]) }
}

/// Tous les arrêts d'un même train dans stop_times.txt.
struct TripRows: Sequence {
    struct Row { let uic: Int32; let arr: Int32; let dep: Int32; let stopStart: Int; let stopEnd: Int }
    let p: UnsafeBufferPointer<UInt8>
    var idStart: Int, idEnd: Int
    var rows: [Row]

    var tripID: String { String(decoding: UnsafeBufferPointer(rebasing: p[idStart..<idEnd]), as: UTF8.self) }
    var tripHash: UInt64 { CSV.fnv(p, idStart, idEnd) }

    func makeIterator() -> IndexingIterator<[Row]> { rows.makeIterator() }

    /// « StopPoint:OCETGV INOUI-87471003 » → « TGV INOUI » ; « OCETrain TER » → « TER ».
    func modeName(_ k: Int) -> String {
        let r = rows[k]
        var mode = String(decoding: UnsafeBufferPointer(rebasing: p[r.stopStart..<r.stopEnd]), as: UTF8.self)
        if let dash = mode.lastIndex(of: "-") { mode = String(mode[..<dash]) }
        if let oce = mode.range(of: "OCE") { mode = String(mode[oce.upperBound...]) }
        if mode.hasPrefix("Train ") { mode.removeFirst(6) }
        return mode
    }
}

enum CSV {
    static func fnv(_ p: UnsafeBufferPointer<UInt8>, _ s: Int, _ e: Int) -> UInt64 {
        var h: UInt64 = 0xcbf29ce484222325
        for i in s..<e { h = (h ^ UInt64(p[i])) &* 0x100000001b3 }
        return h
    }

    static func trailingNumber(_ p: UnsafeBufferPointer<UInt8>, _ s: Int, _ e: Int) -> Int32 {
        var k = e
        while k > s && p[k - 1] >= 48 && p[k - 1] <= 57 { k -= 1 }
        var v: Int32 = 0
        for i in k..<e { v = v &* 10 &+ Int32(p[i] - 48) }
        return v
    }

    /// Appelle `row` pour chaque ligne avec les colonnes demandées, dans l'ordre de `wanted`.
    /// `atEnd` est appelé avant que le fichier ne soit libéré.
    static func lines(_ url: URL, _ wanted: [String], atEnd: () -> Void = {}, _ row: (CSVFields) -> Void) throws {
        let data = try Data(contentsOf: url, options: .alwaysMapped)
        data.withUnsafeBytes { raw in
            let p = raw.bindMemory(to: UInt8.self)
            let n = p.count
            var i = 0
            var header: [String] = []
            var start = 0
            while i < n && p[i] != 10 {
                if p[i] == 44 { header.append(String(decoding: UnsafeBufferPointer(rebasing: p[start..<i]), as: UTF8.self)); start = i + 1 }
                i += 1
            }
            var last = i
            if last > start && p[last - 1] == 13 { last -= 1 }
            header.append(String(decoding: UnsafeBufferPointer(rebasing: p[start..<last]), as: UTF8.self))
            header = header.map { $0.replacingOccurrences(of: "\u{FEFF}", with: "") }
            let cols = wanted.map { header.firstIndex(of: $0) ?? -1 }
            guard !cols.contains(-1) else { return }
            // Colonne du fichier → position dans `wanted`.
            let maxCol = cols.max()!
            var slot = [Int](repeating: -1, count: maxCol + 1)
            for (w, c) in cols.enumerated() { slot[c] = w }

            var f = CSVFields(p: p, s: [Int](repeating: 0, count: wanted.count), e: [Int](repeating: 0, count: wanted.count))
            i += 1
            while i < n {
                var col = 0, fieldStart = i, j = i
                var quoted = false
                while j < n {
                    let c = p[j]
                    if c == 34 { quoted.toggle() }
                    else if !quoted && (c == 44 || c == 10) {
                        if col <= maxCol, slot[col] >= 0 {
                            var a = fieldStart, b = j
                            if b > a && p[b - 1] == 13 { b -= 1 }
                            if b - a >= 2 && p[a] == 34 && p[b - 1] == 34 { a += 1; b -= 1 }
                            f.s[slot[col]] = a; f.e[slot[col]] = b
                        }
                        if c == 10 { break }
                        col += 1; fieldStart = j + 1
                    }
                    j += 1
                }
                if j >= n, col <= maxCol, slot[col] >= 0 {
                    var b = n
                    if b > fieldStart && p[b - 1] == 13 { b -= 1 }
                    f.s[slot[col]] = fieldStart; f.e[slot[col]] = b
                }
                if col >= maxCol { row(f) }
                i = j + 1
            }
            atEnd()
        }
    }

    /// stop_times.txt : regroupe les lignes consécutives d'un même train et les passe ensemble à `trip`.
    static func scan(_ url: URL, _ wanted: [String], _ trip: (TripRows) -> Void) throws {
        var cur: TripRows?
        try lines(url, wanted, atEnd: { if let c = cur, !c.rows.isEmpty { trip(c) } }) { f in
            if cur == nil { cur = TripRows(p: f.p, idStart: f.s[0], idEnd: f.s[0], rows: []); cur!.rows.reserveCapacity(64) }
            let len = f.e[0] - f.s[0]
            let same = cur!.idEnd - cur!.idStart == len
                && memcmp(f.p.baseAddress! + cur!.idStart, f.p.baseAddress! + f.s[0], len) == 0
            if !same {
                if !cur!.rows.isEmpty { trip(cur!) }
                cur!.idStart = f.s[0]; cur!.idEnd = f.e[0]
                cur!.rows.removeAll(keepingCapacity: true)
            }
            cur!.rows.append(TripRows.Row(uic: f.trailingNumber(3), arr: Int32(time(f, 1)), dep: Int32(time(f, 2)),
                                          stopStart: f.s[3], stopEnd: f.e[3]))
        }
    }

    /// « HH:MM:SS » (heures pouvant dépasser 24) → secondes.
    private static func time(_ f: CSVFields, _ k: Int) -> Int {
        var parts = (0, 0, 0), idx = 0
        for i in f.s[k]..<f.e[k] {
            let c = f.p[i]
            if c == 58 { idx += 1 } else if c >= 48 && c <= 57 {
                switch idx {
                case 0: parts.0 = parts.0 * 10 + Int(c - 48)
                case 1: parts.1 = parts.1 * 10 + Int(c - 48)
                default: parts.2 = parts.2 * 10 + Int(c - 48)
                }
            }
        }
        return parts.0 * 3600 + parts.1 * 60 + parts.2
    }
}

// MARK: - Cache binaire

enum TimetableCodec {
    private static let magic: UInt32 = 0x48545434   // « HTT4 » : tous les trains (onglet Gare), identifiants remplacés par leur empreinte ; l'ancien cache est ignoré

    static func encode(_ t: StaticTimetable) -> Data {
        var w = BinWriter()
        w.put(magic)
        w.put(t.downloaded.timeIntervalSince1970)
        w.put(t.etag)
        w.put(t.firstDay); w.put(t.words)
        w.put(UInt32(t.names.count))
        for (k, v) in t.names { w.put(k); w.put(v) }
        w.put(t.modes); w.putArray(t.tripHashes); w.put(t.alertKeys); w.put(t.numbers)
        w.putArray(t.tripMode); w.putArray(t.stopStart)
        w.putArray(t.stopUIC); w.putArray(t.stopArr); w.putArray(t.stopDep)
        w.putArray(t.dayBits)
        return w.data
    }

    static func decode(_ data: Data) -> StaticTimetable? {
        var r = BinReader(data: data)
        guard r.get(UInt32.self) == magic else { return nil }
        guard let ts = r.get(Double.self), let etag = r.getString(),
              let firstDay = r.get(Int32.self), let words = r.get(Int32.self),
              let nNames = r.get(UInt32.self) else { return nil }
        var names: [Int32: String] = [:]
        names.reserveCapacity(Int(nNames))
        for _ in 0..<nNames {
            guard let k = r.get(Int32.self), let v = r.getString() else { return nil }
            names[k] = v
        }
        guard let modes = r.getStrings(), let ids = r.getArray(UInt64.self), let keys = r.getStrings(), let numbers = r.getStrings(),
              let tripMode = r.getArray(UInt8.self), let stopStart = r.getArray(Int32.self),
              let stopUIC = r.getArray(Int32.self), let stopArr = r.getArray(Int32.self),
              let stopDep = r.getArray(Int32.self), let dayBits = r.getArray(UInt64.self),
              stopStart.count == ids.count + 1, numbers.count == ids.count, keys.count == ids.count, tripMode.count == ids.count,
              dayBits.count == ids.count * Int(words), stopArr.count == stopUIC.count, stopDep.count == stopUIC.count
        else { return nil }
        return StaticTimetable(downloaded: Date(timeIntervalSince1970: ts), etag: etag, firstDay: firstDay, words: words,
                               names: names, modes: modes, tripHashes: ids, alertKeys: keys, numbers: numbers, tripMode: tripMode,
                               stopStart: stopStart, stopUIC: stopUIC, stopArr: stopArr, stopDep: stopDep, dayBits: dayBits)
    }
}

struct BinWriter {
    var data = Data()

    mutating func put<T: FixedWidthInteger>(_ v: T) { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }
    mutating func put(_ v: Double) { put(v.bitPattern) }
    mutating func put(_ s: String) { let u = Array(s.utf8); put(UInt32(u.count)); data.append(contentsOf: u) }
    mutating func put(_ a: [String]) { put(UInt32(a.count)); for s in a { put(s) } }
    mutating func putArray<T: FixedWidthInteger>(_ a: [T]) {
        put(UInt32(a.count))
        a.withUnsafeBytes { data.append(contentsOf: $0) }   // petit-boutiste sur Apple Silicon et Intel
    }
}

struct BinReader {
    let data: Data
    var pos = 0

    mutating func get<T: FixedWidthInteger>(_: T.Type) -> T? {
        let n = MemoryLayout<T>.size
        guard pos + n <= data.count else { return nil }
        var v = T.zero
        withUnsafeMutableBytes(of: &v) { data.copyBytes(to: $0, from: (data.startIndex + pos)..<(data.startIndex + pos + n)) }
        pos += n
        return T(littleEndian: v)
    }

    mutating func get(_: Double.Type) -> Double? { get(UInt64.self).map(Double.init(bitPattern:)) }

    mutating func getString() -> String? {
        guard let n = get(UInt32.self).map(Int.init), pos + n <= data.count else { return nil }
        let s = String(decoding: data[(data.startIndex + pos)..<(data.startIndex + pos + n)], as: UTF8.self)
        pos += n
        return s
    }

    mutating func getStrings() -> [String]? {
        guard let n = get(UInt32.self) else { return nil }
        var out: [String] = []
        out.reserveCapacity(Int(n))
        for _ in 0..<n { guard let s = getString() else { return nil }; out.append(s) }
        return out
    }

    mutating func getArray<T: FixedWidthInteger>(_: T.Type) -> [T]? {
        guard let n = get(UInt32.self).map(Int.init) else { return nil }
        let bytes = n * MemoryLayout<T>.size
        guard pos + bytes <= data.count else { return nil }
        let a = [T](unsafeUninitializedCapacity: n) { buf, count in
            data.copyBytes(to: UnsafeMutableRawBufferPointer(buf), from: (data.startIndex + pos)..<(data.startIndex + pos + bytes))
            count = n
        }
        pos += bytes
        return a
    }
}
