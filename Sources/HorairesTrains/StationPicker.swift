import SwiftUI

/// Choix de la gare de l'onglet Gare : un bouton qui ouvre une recherche parmi les gares desservies.
struct StationPicker: View {
    @EnvironmentObject var model: AppModel
    @State private var open = false

    var body: some View {
        Button { open = true } label: {
            Label("Changer de gare", systemImage: "magnifyingglass")
        }
        .buttonStyle(BoardButtonStyle())
        .fixedSize()
        .help("Choisir la gare dont afficher les départs et les arrivées")
        .popover(isPresented: $open, arrowEdge: .bottom) {
            StationSearch { uic, name in
                model.selectStation(uic: uic, name: name)
                open = false
            }
        }
    }
}

struct StationSearch: View {
    let choose: (Int32, String) -> Void
    @EnvironmentObject var model: AppModel
    @State private var query = ""
    @FocusState private var focused: Bool

    /// Minuscules, sans accents, tirets et apostrophes changés en espaces :
    /// « saint brieuc », « SAINT-BRIEUC » et « brieuc » trouvent tous « Saint-Brieuc ».
    static func fold(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "fr_FR"))
            .replacingOccurrences(of: "-", with: " ")
            .replacingOccurrences(of: "'", with: " ")
            .replacingOccurrences(of: "’", with: " ")
    }

    /// Gares dont le nom commence par la recherche, puis celles qui la contiennent ; 50 au plus.
    private var matches: [(uic: Int32, name: String)] {
        let q = Self.fold(query.trimmingCharacters(in: .whitespaces))
        guard !q.isEmpty else { return [] }
        var starts: [(uic: Int32, name: String)] = [], contains: [(uic: Int32, name: String)] = []
        for s in model.stations {
            let n = Self.fold(s.name)
            if n.hasPrefix(q) { starts.append(s) } else if n.contains(q) { contains.append(s) }
            if starts.count >= 50 { break }
        }
        return Array((starts + contains).prefix(50))
    }

    var body: some View {
        let list = matches
        VStack(alignment: .leading, spacing: 8) {
            TextField("Nom de la gare", text: $query)
                .textFieldStyle(.roundedBorder)
                .focused($focused)
                .onSubmit { if let s = list.first { choose(s.uic, s.name) } }
            if list.isEmpty {
                Text(query.isEmpty ? "Tapez le début du nom (Entrée choisit la première gare)."
                                   : "Aucune gare desservie ne correspond.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(list, id: \.uic) { s in
                            StationLine(name: s.name, current: s.uic == model.stationUIC) { choose(s.uic, s.name) }
                        }
                    }
                }
                .frame(height: min(CGFloat(list.count) * 26, 320))
            }
        }
        .padding(12)
        .frame(width: 320)
        .onAppear { focused = true }
    }
}

private struct StationLine: View {
    let name: String
    let current: Bool
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack {
                Text(name).font(.system(size: 13, weight: current ? .bold : .regular))
                Spacer()
                if current { Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)) }
            }
            .padding(.horizontal, 8)
            .frame(height: 26)
            .contentShape(Rectangle())
            .background(hover ? Color.accentColor.opacity(0.25) : .clear, in: RoundedRectangle(cornerRadius: 5))
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}
