import Foundation

/// This device's WidgetKit push token, sent with each read (POST /api/widget/games `push`).
struct GamesPushDevice: Equatable, Sendable {
    let token: String

    init?(token: Data?) {
        guard let token, !token.isEmpty else { return nil }
        self.token = token.map { String(format: "%02x", $0) }.joined()
    }

    static var platform: String {
        #if os(macOS)
        return "macos"
        #else
        return "ios"
        #endif
    }
    /// As the app's own registration (GamePushSettings): the builds Xcode runs use APNs' sandbox.
    static var environment: String {
        #if DEBUG
        return "sandbox"
        #else
        return "production"
        #endif
    }

    var body: [String: Any] { ["token": token, "platform": Self.platform, "environment": Self.environment] }
}

/// The widget's one request: POST /api/widget/games (docs/claude/ios-widget.md, Reading the
/// list). Nothing here logs: the request carries the session token.
enum GamesFetch {
    static let path = "/api/widget/games"
    static let timeout: TimeInterval = 10
    /// More than any real list: a bigger answer is not ours.
    static let maxBytes = 512 * 1024

    enum Answer: Equatable, Sendable {
        case list(Data)
        /// 401: the session ended on the server.
        case signedOut
        case failed
    }

    static func request(_ session: GamesWidgetSession, push: GamesPushDevice?) -> URLRequest? {
        guard let origin = session.origin, let url = URL(string: path, relativeTo: origin)?.absoluteURL else { return nil }
        var body: [String: Any] = ["username": session.username]
        if let push { body["push"] = push.body }
        guard let data = try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys]) else { return nil }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.setValue("Bearer \(session.sessionToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = data
        return request
    }

    static func answer(status: Int, data: Data) -> Answer {
        switch status {
        case 200: return data.count <= maxBytes && GamesList.from(data) != nil ? .list(data) : .failed
        case 401: return .signedOut
        default: return .failed
        }
    }

    static func run(_ session: GamesWidgetSession, push: GamesPushDevice?) async -> Answer {
        guard let request = request(session, push: push) else { return .failed }
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForResource = timeout
        config.urlCache = nil
        config.httpShouldSetCookies = false
        let urlSession = URLSession(configuration: config, delegate: NoRedirects(), delegateQueue: nil)
        defer { urlSession.finishTasksAndInvalidate() }
        guard let (data, response) = try? await urlSession.data(for: request),
              let status = (response as? HTTPURLResponse)?.statusCode else { return .failed }
        return answer(status: status, data: data)
    }

    /// The token goes to the game server only: a redirect is a failed read.
    private final class NoRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }
}
