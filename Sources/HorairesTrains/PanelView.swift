import SwiftUI
import AppKit

/// Un panneau façon tableau de gare : départs (bleu) ou arrivées (vert) d'une gare.
struct PanelView: View {
    let panel: Panel
    let rows: [BoardRow]
    @EnvironmentObject var model: AppModel

    private var kind: BoardKind { panel.kind }
    /// Le filtre ne change la liste qu'en « Mon trajet » : en « Tous les trains », un clic droit ne fait pas remonter la liste.
    private var listKey: String {
        let filter = model.onlyRoute ? model.filterNumbers.sorted().joined(separator: ",") : ""
        return "\(model.onlyRoute)|\(filter)|\(model.direction.rawValue)|\(model.day.timeIntervalSince1970)"
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            columns
            if rows.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "moon.zzz").font(.system(size: 26))
                    Text(model.onlyRoute && !model.filterNumbers.isEmpty ? "Aucun des trains filtrés"
                         : model.isToday ? "Plus de train aujourd'hui" : "Aucun train ce jour-là")
                        .font(.system(size: 14, weight: .medium))
                }
                .foregroundStyle(.white.opacity(0.7))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(rows.enumerated()), id: \.element.id) { i, row in
                            PanelRow(row: row, kind: kind, highlight: !model.onlyRoute && row.onRoute, here: panel.station.uic)
                                .background(i.isMultiple(of: 2) ? Theme.background(kind) : Theme.backgroundAlt(kind))
                        }
                    }
                }
                // Nouvelle liste (mode, filtre, sens ou jour changés) : nouveau défilement, en haut.
                // Sinon la position de l'ancienne liste, plus longue, est gardée et les lignes restent hors de vue.
                .id(listKey)
            }
        }
        .background(Theme.background(kind))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: kind == .departures ? "train.side.front.car" : "train.side.rear.car")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(Theme.timeColor(kind))
                .frame(width: 38, height: 38)
                .background(Color.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 7))
            VStack(alignment: .leading, spacing: 0) {
                Text(panel.title)
                    .font(.system(size: 19, weight: .heavy))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(model.onlyRoute ? panel.subtitle : "tous les trains · \(panel.subtitle) en surbrillance")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.7))
                    .lineLimit(1)
            }
            Spacer()
            Text("\(rows.count) train\(rows.count > 1 ? "s" : "")")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white.opacity(0.6))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(Theme.header(kind))
    }

    private var columns: some View {
        HStack(spacing: 10) {
            title("Heure", 118)
            title("Train", 128)
            title(kind == .departures ? "Destination" : "Provenance", nil)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 5)
        .background(Theme.header(kind).opacity(0.55))
    }

    private func title(_ t: String, _ w: CGFloat?) -> some View {
        Text(t.uppercased())
            .font(.system(size: 10, weight: .bold))
            .tracking(0.6)
            .foregroundStyle(.white.opacity(0.6))
            .frame(width: w, alignment: .leading)
            .frame(maxWidth: w == nil ? .infinity : nil, alignment: .leading)
    }
}

struct PanelRow: View {
    let row: BoardRow
    let kind: BoardKind
    let highlight: Bool
    /// Gare du panneau, mise en évidence dans la fiche du train.
    let here: Int32
    @EnvironmentObject var model: AppModel
    @State private var detail: TrainDetail?
    @State private var hover = false

    private var past: Bool { row.time.shown < Date() }
    /// Mode « Tous les trains » : le clic droit ajoute ou retire le train du filtre.
    private var selecting: Bool { !model.onlyRoute }
    private var inFilter: Bool { model.filterNumbers.contains(row.number) }

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            TimeCell(time: row.time, color: Theme.timeColor(kind), cancelled: row.cancelled)
                .frame(width: 118, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(row.mode)
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.white.opacity(0.7))
                    .lineLimit(1)
                HStack(spacing: 4) {
                    Text(row.number)
                        .font(.system(size: 14, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.95))
                    if selecting && inFilter {
                        Image(systemName: "line.3.horizontal.decrease.circle.fill")
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.yellow)
                            .help("Dans le filtre")
                    }
                }
            }
            .frame(width: 128, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(row.endpoint)
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    if row.added { Badge(text: "Ajouté", color: Theme.orange) }
                }
                if let info = row.info {
                    Text(info)
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.75))
                        .lineLimit(1)
                        .help(info)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .overlay(alignment: .leading) {
            if highlight { Rectangle().fill(Theme.yellow).frame(width: 4) }
        }
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.separator).frame(height: 1) }
        .opacity(past ? 0.5 : 1)
        .background(hover ? Color.white.opacity(0.08) : .clear)
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .onTapGesture { detail = model.detail(row) }
        .overlay { if selecting { RightClickCatcher { model.toggleFilter(row.number) } } }
        .help(selecting ? (inFilter ? "Clic : arrêts du train · clic droit : retirer du filtre"
                                    : "Clic : arrêts du train · clic droit : ajouter au filtre")
                        : "Cliquer pour voir les arrêts du train")
        .popover(isPresented: Binding(get: { detail != nil }, set: { if !$0 { detail = nil } }),
                 arrowEdge: .trailing) {
            if let detail {
                TrainDetailView(detail: detail, here: here, route: Set(model.direction.stations.map(\.uic)))
            }
        }
    }
}

/// Capte le seul clic droit : les autres clics et le survol passent à travers vers la ligne.
struct RightClickCatcher: NSViewRepresentable {
    let action: () -> Void

    func makeNSView(context: Context) -> CatcherView { CatcherView(action: action) }
    func updateNSView(_ v: CatcherView, context: Context) { v.action = action }

    final class CatcherView: NSView {
        var action: () -> Void
        init(action: @escaping () -> Void) { self.action = action; super.init(frame: .zero) }
        required init?(coder: NSCoder) { fatalError() }

        override func hitTest(_ point: NSPoint) -> NSView? {
            switch NSApp.currentEvent?.type {
            case .rightMouseDown, .rightMouseUp: return super.hitTest(point)
            default: return nil
            }
        }
        override func rightMouseDown(with event: NSEvent) { action() }
        override func menu(for event: NSEvent) -> NSMenu? { nil }
    }
}
