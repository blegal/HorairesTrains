import SwiftUI

/// Couleurs inspirées des tableaux d'affichage des gares SNCF :
/// départs en jaune sur bleu nuit, arrivées en blanc sur vert.
enum Theme {
    static let departBG = Color(red: 0.035, green: 0.110, blue: 0.290)
    static let departBGAlt = Color(red: 0.060, green: 0.150, blue: 0.360)
    static let departHeader = Color(red: 0.020, green: 0.075, blue: 0.200)
    static let arriveeBG = Color(red: 0.040, green: 0.380, blue: 0.220)
    static let arriveeBGAlt = Color(red: 0.060, green: 0.430, blue: 0.255)
    static let arriveeHeader = Color(red: 0.025, green: 0.290, blue: 0.165)
    static let topBar = Color(red: 0.012, green: 0.045, blue: 0.125)
    static let yellow = Color(red: 1.0, green: 0.835, blue: 0.0)
    static let orange = Color(red: 1.0, green: 0.545, blue: 0.0)
    static let red = Color(red: 0.86, green: 0.12, blue: 0.16)
    static let separator = Color.white.opacity(0.12)

    static func background(_ kind: BoardKind) -> Color { kind == .departures ? departBG : arriveeBG }
    static func backgroundAlt(_ kind: BoardKind) -> Color { kind == .departures ? departBGAlt : arriveeBGAlt }
    static func header(_ kind: BoardKind) -> Color { kind == .departures ? departHeader : arriveeHeader }
    static func timeColor(_ kind: BoardKind) -> Color { kind == .departures ? yellow : .white }
}

enum Fmt {
    private static func formatter(_ pattern: String) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "fr_FR")
        f.timeZone = Paris.tz
        f.dateFormat = pattern
        return f
    }

    static let hour = formatter("HH:mm")
    static let hourSec = formatter("HH:mm:ss")
    static let longDay = formatter("EEEE d MMMM yyyy")

    static func h(_ d: Date?) -> String { d.map { hour.string(from: $0) } ?? "—" }

    /// « Vendredi 4 décembre 2026 » : majuscule au jour seulement.
    static func day(_ d: Date) -> String {
        let s = longDay.string(from: d)
        return s.prefix(1).uppercased() + s.dropFirst()
    }
}

// MARK: - Éléments graphiques communs

struct Badge: View {
    let text: String
    let color: Color
    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .bold))
            .foregroundStyle(.white)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(color, in: RoundedRectangle(cornerRadius: 3))
            .fixedSize()
    }
}

/// Heure affichée façon tableau de gare, avec retard ou suppression.
struct TimeCell: View {
    let time: TimePoint
    let color: Color
    var cancelled = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(Fmt.h(time.base))
                .font(.system(size: 21, weight: .bold).monospacedDigit())
                .foregroundStyle(cancelled ? color.opacity(0.5) : color)
                .strikethrough(cancelled, color: Theme.red)
            if cancelled {
                Badge(text: "Supprimé", color: Theme.red)
            } else if time.delayMinutes > 0 {
                HStack(spacing: 4) {
                    Badge(text: "+\(time.delayMinutes) min", color: Theme.orange)
                    Text(Fmt.h(time.real))
                        .font(.system(size: 11, weight: .semibold).monospacedDigit())
                        .foregroundStyle(Theme.orange)
                }
                .fixedSize()
            }
        }
    }
}

struct BoardButtonStyle: ButtonStyle {
    var active = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(active ? .black : .white)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(active ? Theme.yellow : Color.white.opacity(configuration.isPressed ? 0.28 : 0.14),
                        in: RoundedRectangle(cornerRadius: 6))
    }
}

/// Horloge heures-minutes, mise à jour au début de chaque minute, arrêtée quand la fenêtre n'est pas visible.
struct Clock: View {
    var running = true

    var body: some View {
        if running {
            TimelineView(.everyMinute) { ctx in face(ctx.date) }
        } else {
            face(Date())
        }
    }

    private func face(_ d: Date) -> some View {
        Text(Fmt.hour.string(from: d))
            .font(.system(size: 24, weight: .bold).monospacedDigit())
            .foregroundStyle(Theme.yellow)
            .padding(.horizontal, 10)
            .padding(.vertical, 3)
            .background(Color.black.opacity(0.4), in: RoundedRectangle(cornerRadius: 6))
    }
}
