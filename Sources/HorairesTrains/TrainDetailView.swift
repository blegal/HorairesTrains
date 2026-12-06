import SwiftUI

/// Fiche d'un train, ouverte d'un clic sur sa ligne : origine, terminus et tous ses arrêts.
struct TrainDetailView: View {
    let detail: TrainDetail
    /// Gare du panneau d'où la fiche a été ouverte.
    let here: Int32
    /// Gares du trajet affiché, en gras.
    let route: Set<Int32>

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            HStack(spacing: 10) {
                Text("ARRIVÉE").frame(width: 62, alignment: .leading)
                Text("DÉPART").frame(width: 62, alignment: .leading)
                Text("GARE").padding(.leading, 24)
                Spacer()
            }
            .font(.system(size: 10, weight: .bold))
            .tracking(0.6)
            .foregroundStyle(.white.opacity(0.6))
            .padding(.horizontal, 14)
            .padding(.vertical, 5)
            .background(Theme.departHeader.opacity(0.55))
            if detail.stops.count <= 14 {
                stopsList
            } else {
                ScrollViewReader { proxy in
                    ScrollView { stopsList }
                        .onAppear {
                            if let s = detail.stops.first(where: { $0.uic == here }) { proxy.scrollTo(s.id, anchor: .center) }
                        }
                }
                .frame(height: 460)
            }
        }
        .frame(width: 400)
        .background(Theme.departBG)
        .environment(\.colorScheme, .dark)
    }

    private var stopsList: some View {
        VStack(spacing: 0) {
            ForEach(Array(detail.stops.enumerated()), id: \.element.id) { i, s in
                stopRow(s, first: i == 0, last: i == detail.stops.count - 1).id(s.id)
            }
        }
        .padding(.vertical, 6)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(detail.train)
                    .font(.system(size: 18, weight: .heavy))
                    .foregroundStyle(Theme.yellow)
                if detail.cancelled { Badge(text: "Supprimé", color: Theme.red) }
                if detail.added { Badge(text: "Ajouté", color: Theme.orange) }
                Spacer()
                Text("\(detail.stops.count) arrêts")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.6))
            }
            Text("\(detail.origin) → \(detail.destination)")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(.white)
            Text(Fmt.day(detail.day))
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.65))
            if let info = detail.info {
                Text(info)
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.orange)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 2)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.departHeader)
    }

    private func stopRow(_ s: TrainDetail.Stop, first: Bool, last: Bool) -> some View {
        let isHere = s.uic == here
        let onRoute = route.contains(s.uic)
        return HStack(alignment: .center, spacing: 10) {
            timeColumn(s.arr, skipped: s.skipped).frame(width: 62, alignment: .leading)
            timeColumn(s.dep, skipped: s.skipped).frame(width: 62, alignment: .leading)
            // Ligne du parcours : trait vertical et pastille par arrêt.
            ZStack {
                Rectangle().fill(Color.white.opacity(0.35)).frame(width: 2)
                    .padding(.top, first ? 14 : 0).padding(.bottom, last ? 14 : 0)
                Circle()
                    .fill(isHere ? Theme.yellow : onRoute || first || last ? Color.white : Theme.departBG)
                    .overlay(Circle().stroke(Color.white.opacity(0.8), lineWidth: 1.5))
                    .frame(width: isHere ? 12 : 9, height: isHere ? 12 : 9)
            }
            .frame(width: 14)
            HStack(spacing: 6) {
                Text(s.name)
                    .font(.system(size: 13, weight: onRoute || first || last ? .bold : .regular))
                    .foregroundStyle(isHere ? Theme.yellow : .white.opacity(s.skipped ? 0.5 : 0.95))
                    .strikethrough(s.skipped, color: Theme.red)
                    .lineLimit(1)
                if s.skipped { Badge(text: "Non desservi", color: Theme.red) }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .frame(height: 30)
        .background(isHere ? Color.white.opacity(0.07) : .clear)
    }

    /// Heure théorique, et heure réelle en orange quand le train est en retard.
    @ViewBuilder
    private func timeColumn(_ t: TimePoint?, skipped: Bool) -> some View {
        if let t {
            VStack(alignment: .leading, spacing: 0) {
                Text(Fmt.h(t.base))
                    .font(.system(size: 13, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.white.opacity(skipped ? 0.5 : 0.95))
                if t.delayMinutes > 0 {
                    Text("\(Fmt.h(t.real)) +\(t.delayMinutes)")
                        .font(.system(size: 10, weight: .semibold).monospacedDigit())
                        .foregroundStyle(Theme.orange)
                }
            }
        } else {
            Text("").font(.system(size: 13))
        }
    }
}
