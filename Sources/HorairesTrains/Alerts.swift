import Foundation
import AppKit

/// Surveillance des trains du filtre : retard qui apparaît ou augmente, train supprimé,
/// arrivée à une gare de descente (gare d'un panneau « Arrivées », aller ou retour).
struct AlertWatcher {
    enum Event {
        case delay(String)
        case arrival(String)
    }

    /// « trajet|jour » → dernier retard connu en minutes (Int.max : supprimé).
    private var delays: [String: Int] = [:]
    /// « trajet|jour|gare » des arrivées déjà annoncées.
    private var announced: Set<String> = []
    /// Reste-t-il aujourd'hui un arrêt à venir dans nos gares pour un train du filtre ?
    private(set) var pending = false

    /// Gares de descente et gare précédente du trajet, dans les deux sens.
    static let alighting: [(station: Int32, from: Int32)] = Direction.allCases.flatMap { d in
        Panel.panels(d).compactMap { p in p.kind == .arrivals ? p.other.map { (p.uic, $0) } : nil }
    }

    /// Arrivée annoncée si son heure (temps réel si connu) est passée depuis moins de 5 minutes.
    static let arrivalWindow: TimeInterval = 5 * 60

    mutating func update(filter: Set<String>, table: Timetable, rt: Realtime, now: Date) -> [Event] {
        pending = false
        guard !filter.isEmpty else { delays = [:]; announced = []; return [] }
        let today = Paris.dayNumber(now)
        var events: [Event] = []
        var seen = Set<String>()

        for number in filter.sorted() {
            for t in table.byNumber[number] ?? [] where table.tt.runs(Int(t), day: today) {
                guard let d = Board.detail(.scheduled(trip: t, day: today), table: table, rt: rt) else { continue }
                let key = "\(table.tt.tripHashes[Int(t)])|\(today)"

                // Arrivées aux gares de descente.
                for (station, from) in Self.alighting {
                    guard let k = d.stops.firstIndex(where: { $0.uic == station }),
                          d.stops[..<k].contains(where: { $0.uic == from }),
                          let arr = d.stops[k].arr, !d.stops[k].skipped, !d.cancelled else { continue }
                    let akey = "\(key)|\(station)"
                    if arr.shown > now {
                        pending = true
                    } else if !announced.contains(akey) {
                        announced.insert(akey)
                        if now.timeIntervalSince(arr.shown) < Self.arrivalWindow {
                            events.append(.arrival("\(d.train) arrive à \(d.stops[k].name)"))
                        }
                    }
                }

                // Retard sur les arrêts encore à venir dans nos gares.
                let upcoming = d.stops.filter {
                    Station.uics.contains($0.uic) && (($0.dep ?? $0.arr)?.shown ?? .distantPast) > now
                }
                guard !upcoming.isEmpty else { continue }
                pending = true
                seen.insert(key)
                // Sans temps réel pour ce train, on garde le dernier état connu (le flux en perd parfois un).
                let live = d.cancelled || upcoming.contains { $0.arr?.real != nil || $0.dep?.real != nil }
                guard live else { continue }
                let delay = d.cancelled || upcoming.allSatisfy(\.skipped) ? Int.max
                    : upcoming.map { max($0.arr?.delayMinutes ?? 0, $0.dep?.delayMinutes ?? 0) }.max() ?? 0
                if let old = delays[key], delay > old {
                    let text = delay == Int.max ? "\(d.train) supprimé"
                        : old == 0 ? "\(d.train) en retard de \(delay) min"
                        : "\(d.train) : retard porté à \(delay) min (\(old) min avant)"
                    events.append(.delay(text))
                }
                // Premier relevé : état de référence, sans alerte (pas de son à chaque lancement).
                delays[key] = delay
            }
        }
        delays = delays.filter { seen.contains($0.key) }
        announced = announced.filter { $0.contains("|\(today)|") }
        return events
    }
}

/// Sons d'alerte. Par ordre de priorité : le fichier choisi par l'utilisateur, copié dans
/// ~/Library/Application Support/HorairesTrains/ (retard.(aiff|wav|mp3|m4a|caf), arrivee.(…)) ;
/// le son livré dans l'app (Resources/Sounds/retard.mp3, arrivee.mp3) ; à défaut (swift run), un son synthétisé.
enum Chime {
    enum Kind: String {
        case delay = "retard"
        case arrival = "arrivee"
    }

    /// Gardé en vie pendant la lecture.
    private static var playing: [NSSound] = []

    static var customDir: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("HorairesTrains", isDirectory: true)
    }

    static let extensions = ["aiff", "aif", "wav", "mp3", "m4a", "caf"]

    static func customFile(_ kind: Kind) -> URL? {
        extensions
            .map { customDir.appendingPathComponent("\(kind.rawValue).\($0)") }
            .first { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// Nom du fichier choisi par l'utilisateur, nil pour le son intégré.
    static func customName(_ kind: Kind) -> String? {
        guard let f = customFile(kind) else { return nil }
        return UserDefaults.standard.string(forKey: "soundName.\(kind.rawValue)") ?? f.lastPathComponent
    }

    /// Copie le fichier choisi dans le dossier de l'app (le son reste disponible si l'original est déplacé).
    static func setCustom(_ kind: Kind, from source: URL) throws {
        let ext = source.pathExtension.lowercased()
        guard extensions.contains(ext), NSSound(contentsOf: source, byReference: true) != nil else {
            throw NSError(domain: "HorairesTrains", code: 1, userInfo: [NSLocalizedDescriptionKey:
                "Format non reconnu : choisissez un fichier \(extensions.joined(separator: ", "))."])
        }
        try FileManager.default.createDirectory(at: customDir, withIntermediateDirectories: true)
        let dest = customDir.appendingPathComponent("\(kind.rawValue).\(ext)")
        let tmp = customDir.appendingPathComponent(".\(kind.rawValue)-\(UUID().uuidString).\(ext)")
        try FileManager.default.copyItem(at: source, to: tmp)
        resetCustom(kind)
        try FileManager.default.moveItem(at: tmp, to: dest)
        UserDefaults.standard.set(source.lastPathComponent, forKey: "soundName.\(kind.rawValue)")
    }

    /// Revient au son intégré.
    static func resetCustom(_ kind: Kind) {
        for ext in extensions {
            try? FileManager.default.removeItem(at: customDir.appendingPathComponent("\(kind.rawValue).\(ext)"))
        }
        UserDefaults.standard.removeObject(forKey: "soundName.\(kind.rawValue)")
    }

    /// Son livré dans l'app, absent quand elle tourne hors de son paquet (swift run).
    static func bundledFile(_ kind: Kind) -> URL? {
        Bundle.main.url(forResource: kind.rawValue, withExtension: "mp3", subdirectory: "Sounds")
    }

    static func play(_ kind: Kind) {
        let sound = (customFile(kind) ?? bundledFile(kind)).flatMap { NSSound(contentsOf: $0, byReference: true) }
            ?? NSSound(data: wav(kind))
        guard let sound else { return }
        playing.removeAll { !$0.isPlaying }
        playing.append(sound)
        sound.play()
    }

    /// Sons de secours, synthétisés. Retard : alerte, trois paires de bips aigu-grave. Arrivée : deux notes de cloche descendantes, douces (sol, do).
    static func wav(_ kind: Kind) -> Data {
        switch kind {
        case .delay:
            let pairs = (0..<3).flatMap { i -> [(freq: Double, start: Double, length: Double)] in
                let t = Double(i) * 0.42
                return [(988, t, 0.16), (740, t + 0.18, 0.16)]
            }
            return encode(beeps(pairs, length: 1.35, gain: 0.5))
        case .arrival:
            return synth([(783.99, 0.0), (523.25, 0.45)], length: 2.0, decay: 2.6, gain: 0.30)
        }
    }

    private static let rate = 44_100.0

    /// Bips d'alarme : son riche en harmoniques impaires (proche d'un carré adouci), attaque et relâche courtes.
    private static func beeps(_ tones: [(freq: Double, start: Double, length: Double)], length: Double, gain: Double) -> [Float] {
        var samples = [Float](repeating: 0, count: Int(length * rate))
        for (f, start, dur) in tones {
            let s0 = Int(start * rate), n = Int(dur * rate)
            for k in 0..<n where s0 + k < samples.count {
                let t = Double(k) / rate
                let env = min(1, t / 0.005) * min(1, (dur - t) / 0.02)
                let v = sin(2 * .pi * f * t) + 0.33 * sin(2 * .pi * 3 * f * t) + 0.2 * sin(2 * .pi * 5 * f * t)
                samples[s0 + k] += Float(env * v * gain)
            }
        }
        return samples
    }

    /// Notes de cloche (fondamentale et deux partiels qui s'éteignent plus vite), en WAV 16 bits mono.
    private static func synth(_ notes: [(freq: Double, start: Double)], length: Double, decay: Double, gain: Double) -> Data {
        let n = Int(length * rate)
        var samples = [Float](repeating: 0, count: n)
        for (f, start) in notes {
            let s0 = Int(start * rate)
            for i in s0..<n {
                let t = Double(i - s0) / rate
                let attack = min(1, t / 0.004)
                let v = attack * (exp(-decay * t) * sin(2 * .pi * f * t)
                                  + 0.35 * exp(-decay * 1.8 * t) * sin(2 * .pi * 2.0 * f * t)
                                  + 0.12 * exp(-decay * 3.0 * t) * sin(2 * .pi * 3.01 * f * t))
                samples[i] += Float(v * gain)
            }
        }
        return encode(samples)
    }

    /// WAV 16 bits mono.
    private static func encode(_ samples: [Float]) -> Data {
        let n = samples.count
        var data = Data()
        func put<T: FixedWidthInteger>(_ v: T) { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }
        data.append(contentsOf: Array("RIFF".utf8)); put(UInt32(36 + n * 2))
        data.append(contentsOf: Array("WAVEfmt ".utf8)); put(UInt32(16)); put(UInt16(1)); put(UInt16(1))
        put(UInt32(rate)); put(UInt32(rate) * 2); put(UInt16(2)); put(UInt16(16))
        data.append(contentsOf: Array("data".utf8)); put(UInt32(n * 2))
        for x in samples { put(Int16(max(-1, min(1, x)) * 32_000)) }
        return data
    }
}
