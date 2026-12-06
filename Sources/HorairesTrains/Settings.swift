import SwiftUI
import Security
import UniformTypeIdentifiers

/// Clé de l'API SNCF (api.sncf.com), rangée dans le trousseau de session, jamais dans les préférences.
enum APIKeyStore {
    private static let service = "local.HorairesTrains"
    private static let account = "api.sncf.com"

    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    static func read() -> String? {
        var q = query
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    @discardableResult
    static func save(_ key: String) -> Bool {
        let data = Data(key.utf8)
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var q = query
            q[kSecValueData as String] = data
            q[kSecAttrLabel as String] = "Horaires Trains – clé API SNCF"
            return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
        }
        return status == errSecSuccess
    }

    static func delete() { SecItemDelete(query as CFDictionary) }
}

/// Accès à l'API SNCF (Navitia) : authentification HTTP Basic, la clé servant de nom d'utilisateur.
enum SNCFAPI {
    static let base = URL(string: "https://api.sncf.com/v1/coverage/sncf/")!
    /// Page de demande d'une clé (gratuite).
    static let signupURL = URL(string: "https://numerique.sncf.com/startup/api/token-developpeur/")!

    static func request(_ path: String, key: String) -> URLRequest {
        var r = URLRequest(url: path.isEmpty ? URL(string: "https://api.sncf.com/v1/coverage/sncf")! : base.appendingPathComponent(path))
        r.timeoutInterval = 20
        r.setValue("Basic " + Data("\(key):".utf8).base64EncodedString(), forHTTPHeaderField: "Authorization")
        return r
    }

    /// Vérifie la clé sur la description de la couverture SNCF : aucune dépendance aux identifiants de gare,
    /// qui ont changé lors du passage de l'API aux données NeTEx/SIRI (24 novembre 2026).
    static func test(_ key: String) async -> (ok: Bool, message: String) {
        do {
            let (_, resp) = try await URLSession.shared.data(for: request("", key: key))
            switch (resp as? HTTPURLResponse)?.statusCode ?? 0 {
            case 200: return (true, "Clé valide")
            case 401, 403: return (false, "Clé refusée par l'API SNCF")
            case 429: return (false, "Quota de l'API atteint, réessayez plus tard")
            case let code: return (false, "Réponse inattendue de l'API (HTTP \(code))")
            }
        } catch {
            return (false, "API SNCF injoignable : \(error.localizedDescription)")
        }
    }
}

/// Fenêtre Réglages (⌘,) : clé de l'API SNCF et sons d'alerte.
struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    @State private var key = APIKeyStore.read() ?? ""
    @State private var saved = APIKeyStore.read() ?? ""
    @State private var status: (ok: Bool, message: String)?
    @State private var testing = false

    var body: some View {
        Form {
            Section {
                SecureField("Clé", text: $key, prompt: Text("Collez votre clé ici"))
                    .textContentType(.password)
                    .onSubmit(save)
                HStack {
                    Button("Enregistrer et tester", action: save)
                        .disabled(key.trimmingCharacters(in: .whitespaces).isEmpty || testing)
                        .keyboardShortcut(.defaultAction)
                    Button("Supprimer la clé", role: .destructive) {
                        APIKeyStore.delete()
                        key = ""; saved = ""; status = nil
                    }
                    .disabled(saved.isEmpty)
                    Button { NSWorkspace.shared.open(SNCFAPI.signupURL) } label: {
                        Label("Obtenir une clé", systemImage: "arrow.up.right.square")
                    }
                    .help("Ouvre la page de demande de clé sur le site de la SNCF")
                    Spacer()
                    if testing { ProgressView().controlSize(.small) }
                    if let status {
                        Label(status.message, systemImage: status.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(status.ok ? .green : .orange)
                    } else if !saved.isEmpty {
                        Label("Clé enregistrée", systemImage: "key.fill").foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("Clé de l'API SNCF")
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Facultative : les horaires et le temps réel viennent des données ouvertes, sans clé. "
                         + "La clé, gratuite, ouvre l'API SNCF (api.sncf.com). Elle est rangée dans le trousseau macOS. "
                         + "« Obtenir une clé » ouvre la page de demande sur le site de la SNCF.")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            Section {
                Toggle("Sons activés", isOn: $model.soundAlerts)
                SoundRow(kind: .delay, title: "Retard", detail: "retard qui apparaît ou augmente, train supprimé")
                SoundRow(kind: .arrival, title: "Arrivée", detail: "arrivée à la gare de descente")
            } header: {
                Text("Sons pour les trains filtrés")
            } footer: {
                Text("Le fichier choisi est copié dans ~/Library/Application Support/HorairesTrains/ "
                     + "(formats : mp3, m4a, wav, aiff, caf).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .formStyle(.grouped)
        .frame(width: 560)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func save() {
        let k = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !k.isEmpty else { return }
        key = k
        guard APIKeyStore.save(k) else { status = (false, "Enregistrement dans le trousseau impossible"); return }
        saved = k
        testing = true
        status = nil
        Task {
            status = await SNCFAPI.test(k)
            testing = false
        }
    }
}

/// Un son d'alerte : nom du son utilisé, écoute, choix d'un fichier, retour au son intégré.
struct SoundRow: View {
    let kind: Chime.Kind
    let title: String
    let detail: String
    @State private var name: String?
    @State private var error: String?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail).font(.caption).foregroundStyle(.secondary)
                Text(name.map { "Fichier : \($0)" } ?? "Son intégré")
                    .font(.caption)
                    .foregroundStyle(name == nil ? Color.secondary : Color.accentColor)
                if let error { Text(error).font(.caption).foregroundStyle(.orange) }
            }
            Spacer()
            Button { Chime.play(kind) } label: { Label("Écouter", systemImage: "play.fill") }
            Button("Changer…", action: choose)
            Button("Son d'origine") {
                Chime.resetCustom(kind)
                refresh()
            }
            .disabled(name == nil)
        }
        .onAppear(perform: refresh)
    }

    private func refresh() {
        name = Chime.customName(kind)
        error = nil
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.title = "Son pour « \(title) »"
        panel.prompt = "Choisir"
        panel.allowedContentTypes = [.audio]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try Chime.setCustom(kind, from: url)
            refresh()
            Chime.play(kind)
        } catch {
            self.error = error.localizedDescription
        }
    }
}
