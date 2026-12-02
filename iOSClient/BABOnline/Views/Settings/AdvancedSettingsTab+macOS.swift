#if os(macOS) && DEBUG
import SwiftUI

/// Advanced (DEBUG builds only): the server override, the `-serverURL` launch argument's value
/// kept in the app's defaults for the next launch (ServerConfig: only an http(s) localhost or
/// 127.0.0.1 origin is taken; a `-serverURL` argument wins over it).
struct AdvancedSettingsTab: View {
    @State private var draft = ServerOverride.stored ?? ""
    @State private var saved = ServerOverride.stored

    private var valid: String? { ServerConfig.validLocalOrigin(draft.trimmingCharacters(in: .whitespaces)) }

    var body: some View {
        Form {
            Section {
                LabeledContent("Server now", value: ServerConfig.baseURL)
                    .accessibilityIdentifier("settings.serverNow")
                TextField("Server URL", text: $draft, prompt: Text("http://localhost:38000"))
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("settings.serverURL")
                if !draft.isEmpty, valid == nil {
                    Text("Only http://localhost:<port> or http://127.0.0.1:<port>.")
                        .font(.callout)
                        .foregroundStyle(Theme.error)
                }
                HStack {
                    Button("Use at Next Launch") {
                        guard let url = valid else { return }
                        ServerOverride.stored = url
                        saved = url
                    }
                    .disabled(valid == nil || valid == saved)
                    Button("Reset") {
                        ServerOverride.stored = nil
                        saved = nil
                        draft = ""
                    }
                    .disabled(saved == nil)
                }
            } header: {
                Text("Server")
            } footer: {
                Text("Debug builds only. Quit and open the app again to connect there. A -serverURL launch argument wins over this.")
            }
        }
        .formStyle(.grouped)
    }
}

/// The `serverURL` value in the app's own defaults (not the arguments domain a launch's
/// `-serverURL` lands in).
enum ServerOverride {
    static let key = "serverURL"

    static var stored: String? {
        get {
            guard let id = Bundle.main.bundleIdentifier else { return nil }
            return UserDefaults.standard.persistentDomain(forName: id)?[key] as? String
        }
        set {
            if let newValue { UserDefaults.standard.set(newValue, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
        }
    }
}
#endif
