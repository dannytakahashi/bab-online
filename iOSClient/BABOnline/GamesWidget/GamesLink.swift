import Foundation

/// Where a tap on the games widget goes. The URLs exist only between the widget and the app:
/// WidgetKit hands them to the containing app (`widgetURL`, `Link`), and the scheme is registered
/// nowhere, so no page and no other iOS app can open one. On the Mac a program already running
/// there can hand any app a URL: a link never does more than a tapped notification does. Compiled
/// into both.
enum GamesLink: Equatable, Sendable {
    /// Join that lobby (the app's NewGameTaps path); `host`: someone in it, to find its game when
    /// it has started since.
    case lobby(id: String, host: String?)
    /// These only open the app.
    case game(id: String)
    case tournament(id: String)
    case app

    static let scheme = "bab-widget"

    /// An id as the server makes them (a UUID; anything short and plain is accepted).
    static func isID(_ text: String) -> Bool {
        !text.isEmpty && text.count <= 100 && text.unicodeScalars.allSatisfy {
            ("a"..."z").contains($0) || ("A"..."Z").contains($0) || ("0"..."9").contains($0) || "-_.:".unicodeScalars.contains($0)
        }
    }

    var url: URL {
        var c = URLComponents()
        c.scheme = Self.scheme
        func item(_ name: String, _ value: String) -> URLQueryItem { URLQueryItem(name: name, value: value) }
        switch self {
        case let .lobby(id, host):
            c.host = "lobby"
            c.queryItems = [item("id", id)] + (host.map { [item("host", $0)] } ?? [])
        case .game(let id):
            c.host = "game"
            c.queryItems = [item("id", id)]
        case .tournament(let id):
            c.host = "tournament"
            c.queryItems = [item("id", id)]
        case .app:
            c.host = "open"
        }
        return c.url!
    }

    /// `url` when it is exactly one of the widget's; anything else is nil.
    init?(_ url: URL) {
        guard let c = URLComponents(url: url, resolvingAgainstBaseURL: false), c.scheme == Self.scheme,
              c.user == nil, c.password == nil, c.port == nil, c.path.isEmpty, c.fragment == nil else { return nil }
        let items = c.queryItems ?? []
        var values: [String: String] = [:]
        for item in items {
            guard let value = item.value, values.updateValue(value, forKey: item.name) == nil else { return nil }
        }
        if c.host == "open" {
            guard c.query == nil else { return nil }
            self = .app
            return
        }
        guard let id = values.removeValue(forKey: "id"), Self.isID(id) else { return nil }
        let host = values.removeValue(forKey: "host")
        guard values.isEmpty else { return nil }
        switch c.host {
        case "lobby":
            if let host, host.isEmpty || host.count > 40 { return nil }
            self = .lobby(id: id, host: host)
        case "game" where host == nil: self = .game(id: id)
        case "tournament" where host == nil: self = .tournament(id: id)
        default: return nil
        }
    }
}
