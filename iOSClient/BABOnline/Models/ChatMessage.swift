import Foundation

struct ChatMessage: Identifiable, Equatable {
    let id: UUID
    let username: String
    let message: String
    let timestamp: Date
    var type: MessageType
    var position: Int?
    /// A row only this device shows (never sent or stored): my /help answer's "Help: ... (only
    /// you see this)" (TableReducer+Assist), drawn dim in the suggestion's gold.
    var isPrivate = false
    /// A set hand's fault line "Fault: <name> (bid N, took M)": the server's stored log line
    /// that carries `fault` (live gameLogEntry or the snapshot log), drawn in red.
    var isFault = false
    /// The /help room notice "<name> used /help.": the server's stored log line that carries
    /// `help` (live gameLogEntry or the snapshot log), drawn in the suggestion's gold so the
    /// table sees it (owner 2026-11-23: the dim line was hard to see).
    var isHelp = false
    /// The tutorial's room lines ("<name> turned on the tutorial.", the auto-start's "<name> is
    /// playing with the tutorial.", "... turned off ...", "This game now counts as bot-assisted
    /// for <name>."): the server's stored log lines that carry `tutorial` (live or the snapshot
    /// log), drawn like the /help notice, in its gold (owner 2026-12-07; the avatar cap's green until then) (owner 2026-11-23: "a tutorial
    /// note in the log for parity"). Only the live tag moves the cap (SeatBadges.swift).
    var isTutorial = false
    /// A bot's table talk: the server names every bot "🤖 …" (one that covers a player's seat
    /// too), which no player's name can be. Shown, but never unread (owner 2026-12-23).
    var isFromBot: Bool { username.hasPrefix("\u{1F916}") }

    enum MessageType: String, Equatable {
        case player
        case system
        case spectator
    }

    /// `timestamp`: when the server sent the line (its `timestamp` / `at`); a live
    /// game line has none and is stamped when it arrives.
    init(username: String, message: String, type: MessageType = .player, position: Int? = nil, timestamp: Date = Date()) {
        self.id = UUID()
        self.username = username
        self.message = message
        self.timestamp = timestamp
        self.type = type
        self.position = position
    }

    static func from(_ dict: [String: Any]) -> ChatMessage? {
        let username = dict["username"] as? String ?? "System"
        let message = dict["message"] as? String ?? ""
        let typeStr = dict["type"] as? String ?? "player"
        var type = MessageType(rawValue: typeStr) ?? .player
        // Tournament messages use isSpectator boolean instead of type string
        if dict["isSpectator"] as? Bool == true {
            type = .spectator
        }
        let position = dict["position"] as? Int
        let sent = serverDate(dict["timestamp"]) ?? serverDate(dict["at"]) ?? Date()
        return ChatMessage(username: username, message: message, type: type, position: position, timestamp: sent)
    }

    /// A spectator's chat line as the snapshot log stores it: type 'chat', position null (the
    /// server stores a null position for exactly the lines it sends with isSpectator: a pure
    /// spectator's and a watching owner's; a player's and a bot's carry their seat), message
    /// "<name>: <text>" (chatHandlers.chatMessage). The name ends at the first ": " (usernames
    /// have no colon, server usernameRules ALLOWED). nil for any other shape.
    static func storedSpectatorLine(_ message: String) -> (name: String, text: String)? {
        guard let sep = message.range(of: ": ") else { return nil }
        let name = String(message[..<sep.lowerBound])
        guard !name.isEmpty, !name.contains(":") else { return nil }
        return (name, String(message[sep.upperBound...]))
    }

    /// A server time: epoch milliseconds (Date.now(), as every chat line and the
    /// snapshot log's `at` send it) as a number or numeric string; an ISO 8601
    /// string; a value that small is taken as seconds. nil for anything else.
    static func serverDate(_ value: Any?) -> Date? {
        let number: Double?
        switch value {
        case let n as NSNumber where CFGetTypeID(n) != CFBooleanGetTypeID(): number = n.doubleValue
        case let i as Int: number = Double(i)
        case let d as Double: number = d
        case let s as String:
            if let d = Double(s) { number = d } else {
                let iso = ISO8601DateFormatter()
                iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
                if let date = iso.date(from: s) { return date }
                iso.formatOptions = [.withInternetDateTime]
                return iso.date(from: s)
            }
        default: number = nil
        }
        guard let n = number, n.isFinite, n > 0 else { return nil }
        return Date(timeIntervalSince1970: n > 1e11 ? n / 1000 : n)
    }
}
