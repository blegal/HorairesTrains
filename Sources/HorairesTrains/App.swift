import SwiftUI
import AppKit

@main
struct HorairesTrainsApp: App {
    @StateObject private var model = AppModel()

    init() {
        // Utile quand l'exécutable est lancé hors du paquet .app.
        NSApplication.shared.setActivationPolicy(.regular)
    }

    var body: some Scene {
        WindowGroup("Horaires des trains") {
            ContentView()
                .environmentObject(model)
                .frame(minWidth: 1000, minHeight: 620)
                .task { await model.run() }
        }
        .defaultSize(width: 1240, height: 820)
        .commands {
            CommandGroup(after: .toolbar) {
                Button("Actualiser") { Task { await model.refresh() } }.keyboardShortcut("r")
                Button("Retélécharger les horaires théoriques") { Task { await model.refresh(forceStatic: true) } }
                    .keyboardShortcut("r", modifiers: [.command, .shift])
            }
        }
    }
}

struct ContentView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            TopBar()
            if let msg = model.loadingMessage, model.timetableDate == nil {
                centered(Image(systemName: "arrow.down.circle"), msg)
            } else if let err = model.error, model.timetableDate == nil {
                centered(Image(systemName: "exclamationmark.triangle"), err)
            } else {
                let p = model.panels
                Grid(horizontalSpacing: 2, verticalSpacing: 2) {
                    GridRow {
                        PanelView(panel: p[0], rows: model.rows[p[0].id] ?? [])
                        PanelView(panel: p[1], rows: model.rows[p[1].id] ?? [])
                    }
                    GridRow {
                        PanelView(panel: p[2], rows: model.rows[p[2].id] ?? [])
                        PanelView(panel: p[3], rows: model.rows[p[3].id] ?? [])
                    }
                }
                .background(Color.black)
            }
            StatusBar()
        }
        .background(Theme.topBar)
    }

    private func centered(_ icon: Image, _ text: String) -> some View {
        VStack(spacing: 14) {
            icon.font(.system(size: 36))
            Text(text).font(.system(size: 15, weight: .medium)).multilineTextAlignment(.center)
            if model.error != nil {
                Button("Réessayer") { Task { await model.refresh() } }.buttonStyle(BoardButtonStyle(active: true))
            }
        }
        .foregroundStyle(.white.opacity(0.85))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.departBG)
    }
}

// MARK: - Bandeau supérieur

struct TopBar: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(model.direction.stations.map(\.name).joined(separator: " → "))
                    .font(.system(size: 22, weight: .heavy))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(Fmt.day(model.day) + (model.isToday ? " · aujourd'hui" : ""))
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white.opacity(0.75))
            }
            .layoutPriority(1)

            Spacer(minLength: 8)

            HStack(spacing: 4) {
                ForEach(Direction.allCases) { d in
                    Button(d == .aller ? "Aller" : "Retour") { model.direction = d }
                        .buttonStyle(BoardButtonStyle(active: model.direction == d))
                        .help(d.label)
                }
            }

            HStack(spacing: 4) {
                Button { model.shiftDay(-1) } label: { Image(systemName: "chevron.left") }.help("Jour précédent")
                Button("Aujourd'hui") { model.goToday() }
                Button("Vendredi") { model.goFriday() }.help("Ce vendredi ou le suivant")
                Button { model.shiftDay(1) } label: { Image(systemName: "chevron.right") }.help("Jour suivant")
            }
            .buttonStyle(BoardButtonStyle())

            Button(model.onlyRoute ? "Mon trajet" : "Tous les trains") { model.onlyRoute.toggle() }
                .buttonStyle(BoardButtonStyle(active: !model.onlyRoute))
                .help("Mon trajet : seulement les trains qui desservent aussi l'autre gare du panneau")

            Button { Task { await model.refresh() } } label: { Image(systemName: "arrow.clockwise") }
                .buttonStyle(BoardButtonStyle())
                .help("Actualiser (⌘R)")

            Clock(running: model.visible)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Theme.topBar)
    }
}

struct StatusBar: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        HStack(spacing: 6) {
            if let d = model.timetableDate {
                Text("Horaires théoriques du \(Fmt.day(d).lowercased())")
            }
            if let err = model.realtimeError {
                Text("·")
                Text(err).foregroundStyle(Theme.orange)
            } else if let t = model.realtimeFetched {
                Text("· temps réel à \(Fmt.hourSec.string(from: t))")
            }
            Spacer()
            Text("Données : SNCF, open data (transport.data.gouv.fr)")
        }
        .font(.system(size: 11))
        .foregroundStyle(.white.opacity(0.6))
        .padding(.horizontal, 16)
        .padding(.vertical, 5)
        .background(Theme.topBar)
    }
}
