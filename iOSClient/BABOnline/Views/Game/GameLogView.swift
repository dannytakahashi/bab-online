import SwiftUI

/// Slash command definition
struct SlashCommand: Equatable {
    let command: String
    let description: String
}

/// The game log drawer (iPhone portrait, iPad): the log panel floating at the
/// trailing edge, closed with its button.
struct GameLogView: View {
    @Binding var isShowing: Bool
    /// The chat field has the keyboard (GameLogPanel.chatFocus).
    var chatFocus: Binding<Bool>? = nil

    var body: some View {
        GeometryReader { geo in
            HStack {
                Spacer()

                GameLogPanel(style: .drawer, onClose: { withAnimation { isShowing = false } }, chatFocus: chatFocus)
                    .frame(width: min(320, geo.size.width * 0.8))
                    .background(Theme.surface.opacity(0.95))
                    .cornerRadius(Theme.Radius.md)
                    .elevation(Theme.Elevation.e3)
                    .padding(.trailing, Theme.Space.s2)
                    .padding(.vertical, 60)
            }
        }
    }
}

/// Game log + chat: the drawer's content, or a side panel docked beside the
/// table (the Duo's inner display in landscape or book pose, item 27-4, and the
/// Mac table's inspector: GameInspector+macOS.swift). One stream: chat lines and
/// the game's own rows together, the chat field with its slash commands below.
struct GameLogPanel: View {
    enum Style { case drawer, docked }

    @EnvironmentObject var gameState: GameState
    var style: Style = .drawer
    var onClose: (() -> Void)?
    /// iOS: whether the chat field has the keyboard, both ways: the panel sets it as the field
    /// gains or loses focus, and the table sets it false to put the keyboard away (a tap on the
    /// felt, `FeltKeyboardDismiss`). nil (the Mac's inspector): nobody outside asks.
    var chatFocus: Binding<Bool>? = nil
    /// Docked beside the table under a status bar (the iPad's column layout): the header is one
    /// band with the score bar, from the window's top to the score bar's bottom, its title in the
    /// band's middle. `bar`: the score bar's height, `inset`: the status bar's. nil: its own height.
    var headerBand: (bar: CGFloat, inset: CGFloat)? = nil
    #if os(iOS)
    @FocusState private var fieldFocused: Bool
    #endif
    @State private var chatMessage = ""
    @State private var showAutocomplete = false
    /// "Unknown command: /x" over the command list, until the field changes (ChatCommand).
    @State private var commandHint: String?
    @State private var reportTarget: String?
    #if os(macOS)
    /// The Mac's results (GameEndPlacement `.tablePane`): no chat field, this note in its place
    /// (`GameEndKeys.chatClosedNote`) and a "Game over" line ending the log; nil, open as
    /// everywhere else.
    var chatClosed: String? = nil
    #endif

    /// The chat field takes lines (always on iOS).
    private var chatOpen: Bool {
        #if os(macOS)
        return chatClosed == nil
        #else
        return true
        #endif
    }

    /// The chat field and Send, or on the Mac's results no field at all: a read-only
    /// conversation's note in its place, as Messages shows one (`ChatClosedNote`).
    @ViewBuilder private var chatInputArea: some View {
        #if os(macOS)
        if let chatClosed { ChatClosedNote(text: chatClosed) } else { chatInput }
        #else
        chatInput
        #endif
    }

    private var availableCommands: [SlashCommand] {
        Self.commands(pureSpectator: gameState.isSpectator && !gameState.isLazy, leave: gameState.leaveOutcome,
                      // Get Your Bid has no /help and no tutorial (the web's list drops both)
                      help: gameState.isGyb ? nil : gameState.helpDescription,
                      tutorial: gameState.isGyb ? nil : gameState.tutorialDescription)
    }

    /// The command list: a pure spectator (not lazy) only has /leave, which exits spectating;
    /// at a seat /leave says what it will do (LeaveOutcome) and /help how many free uses are
    /// spent (`help`: AssistRules.helpDescription; nil leaves it out), and /tutorial whether it
    /// turns the tutorial on or off (`tutorial`: TutorialRules.commandDescription; nil leaves it out).
    static func commands(pureSpectator: Bool, leave: LeaveOutcome, help: String? = nil, tutorial: String? = nil) -> [SlashCommand] {
        if pureSpectator {
            return [SlashCommand(command: "/leave", description: "Exit spectating")]
        }
        var list = [
            SlashCommand(command: "/lazy", description: "Bot plays for you"),
            SlashCommand(command: "/active", description: "Take back control"),
            SlashCommand(command: "/leave", description: leave.commandHelp),
        ]
        if let help { list.append(SlashCommand(command: AssistRules.command, description: help)) }
        if let tutorial { list.append(SlashCommand(command: TutorialRules.command, description: tutorial)) }
        return list
    }

    private var filteredCommands: [SlashCommand] {
        guard chatMessage.hasPrefix("/") else { return [] }
        let query = chatMessage.lowercased()
        return availableCommands.filter { $0.command.hasPrefix(query) }
    }

    var body: some View {
                VStack(spacing: 0) {
                    // Header
                    HStack {
                        Text("Game Log")
                            .font(.headline)
                            .foregroundColor(Theme.textPrimary)
                        Spacer()
                        SoundToggleButton()
                        if style == .drawer {
                            Button(action: { onClose?() }) {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundColor(Theme.textDim)
                            }
                            .accessibilityLabel("Close game log")
                        }
                    }
                    .padding(headerBand == nil ? .all : .horizontal, Theme.Space.s3)
                    .frame(height: headerBand?.bar)
                    .offset(y: -(headerBand?.inset ?? 0) / 2)

                    Divider().background(Theme.inputBorder, ignoresSafeAreaEdges: [])  // not into the vertical bar

                    // Messages
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: Theme.Space.s1) {
                                let dividers = ChatTimestamps.dividerIndices(gameState.gameLog.map(\.timestamp))
                                ForEach(Array(gameState.gameLog.enumerated()), id: \.element.id) { i, entry in
                                    GameLogEntryView(entry: entry)
                                        .id(entry.id)
                                        .reportBlockMenu(for: entry, currentUsername: gameState.username ?? "", reportTarget: $reportTarget)
                                        .chatTimeDivider(dividers.contains(i), date: entry.timestamp)
                                }
                                #if os(macOS)
                                if chatClosed != nil { GameOverLogLine().id(GameEndKeys.gameOverLineId) }
                                #endif
                            }
                            .padding(.horizontal, Theme.Space.s3)
                            .padding(.vertical, 6)
                        }
                        #if os(iOS)
                        // dragging the messages takes the keyboard down with the finger
                        .scrollDismissesKeyboard(.interactively)
                        #endif
                        .onAppear {
                            #if os(macOS)
                            if chatClosed != nil { return proxy.scrollTo(GameEndKeys.gameOverLineId, anchor: .bottom) }
                            #endif
                            if let last = gameState.gameLog.last {
                                proxy.scrollTo(last.id, anchor: .bottom)
                            }
                        }
                        #if os(macOS)
                        // the results came with the inspector open: the log's end is "Game over"
                        .onChange(of: chatClosed != nil) { _, closed in
                            if closed { withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(GameEndKeys.gameOverLineId, anchor: .bottom) } }
                        }
                        #endif
                        .onChange(of: gameState.gameLog.count) {
                            if let last = gameState.gameLog.last {
                                withAnimation(.easeOut(duration: 0.2)) {
                                    proxy.scrollTo(last.id, anchor: .bottom)
                                }
                            }
                        }
                    }

                    Divider().background(Theme.inputBorder, ignoresSafeAreaEdges: [])  // not into the vertical bar

                    // Slash command autocomplete; after an unknown command, why nothing was sent
                    // and every command (the web gets the server's "Unknown command: /x")
                    if showAutocomplete && chatOpen && (!filteredCommands.isEmpty || commandHint != nil) {
                        VStack(spacing: 0) {
                            if let hint = commandHint {
                                HStack(spacing: Theme.Space.s2) {
                                    Image(systemName: "exclamationmark.circle.fill")
                                        .foregroundColor(Theme.warning)
                                        .accessibilityHidden(true)
                                    Text(hint)
                                        .font(.caption.bold())
                                        .foregroundColor(Theme.textPrimary)
                                        .fixedSize(horizontal: false, vertical: true)
                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, Theme.Space.s3)
                                .padding(.vertical, Theme.Space.s2)
                                .accessibilityElement(children: .combine)
                                .accessibilityIdentifier("chat.commandHint")
                            }
                            ForEach(commandHint != nil ? availableCommands : filteredCommands, id: \.command) { cmd in
                                Button(action: { submitCommand(cmd.command) }) {
                                    HStack(spacing: Theme.Space.s2) {
                                        Text(cmd.command)
                                            .font(.footnote.bold().monospaced())
                                            .foregroundColor(Theme.success)
                                        Text(cmd.description)
                                            .font(.caption)
                                            .foregroundColor(Theme.textDim)
                                        Spacer()
                                    }
                                    .padding(.horizontal, Theme.Space.s3)
                                    .padding(.vertical, Theme.Space.s2)
                                    #if os(macOS)
                                    .contentShape(Rectangle())
                                    #endif
                                }
                                // a suggestion list, not a stack of push buttons, on the Mac
                                .bareButtonStyle()
                            }
                        }
                        .background(Theme.surface, ignoresSafeAreaEdges: .bottom)
                    }

                    chatInputArea
                }
        // docked and visible (the Duo's panel, the Mac's inspector): what it shows is read
        .onAppear { if style == .docked { gameState.apply(.local(.chatRead)) } }
        .onChange(of: gameState.gameLog.count) { if style == .docked { gameState.apply(.local(.chatRead)) } }
        .safetyAlerts(reportTarget: $reportTarget, reportContext: "game chat")
    }

    /// The chat field and its Send button.
    private var chatInput: some View {
        HStack(spacing: Theme.Space.s2) {
            TextField("Chat...", text: $chatMessage)
                .textFieldStyle(BABTextFieldStyle())
                .onChange(of: chatMessage) {
                    commandHint = nil
                    showAutocomplete = chatMessage.hasPrefix("/")
                    gameState.chatDraft = chatMessage
                }
                .onAppear { if chatMessage.isEmpty { chatMessage = gameState.chatDraft } }
                .onSubmit(sendChat)
                // the Mac: the cursor comes here when the player opens the inspector
                .macChatField()
                #if os(iOS)
                .focused($fieldFocused)
                .onChange(of: fieldFocused) { _, focused in
                    if chatFocus?.wrappedValue != focused { chatFocus?.wrappedValue = focused }
                }
                .onChange(of: chatFocus?.wrappedValue ?? false) { _, focused in
                    if !focused && fieldFocused { fieldFocused = false }
                }
                // a panel closed or collapsed with the keyboard up: the table's catcher goes too
                .onDisappear { if chatFocus?.wrappedValue == true { chatFocus?.wrappedValue = false } }
                #endif

            Button(action: sendChat) {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.title3)
                    .foregroundColor(chatMessage.isEmpty ? Theme.textDim : Theme.primary)
            }
            .disabled(chatMessage.isEmpty)
            .accessibilityLabel("Send")  // not the symbol's "Arrow Up Circle"
            .borderlessOnMac()
        }
        .padding(Theme.Space.s2)
    }

    private func sendChat() {
        guard chatOpen else { return }
        let text = chatMessage.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }

        // Slash command: a unique prefix is sent as its command (the web's rule); anything
        // else starting with "/" is not sent and says so, with the commands, in place
        if text.hasPrefix("/") {
            switch ChatCommand.resolve(text, commands: availableCommands.map(\.command)) {
            case .send(let command): submitCommand(command)
            case .unknown(let word):
                commandHint = "Unknown command: \(word)"
                showAutocomplete = true  // a draft with a leading space has no list up yet
                AccessibilityNotification.Announcement("Unknown command \(word). Commands: \(availableCommands.map(\.command).joined(separator: ", "))").post()
            }
            return
        }

        ChatEmitter.sendMessage(text)
        chatMessage = ""
        gameState.chatDraft = ""
        showAutocomplete = false
    }

    private func submitCommand(_ command: String) {
        ChatEmitter.sendMessage(command)
        commandHint = nil
        chatMessage = ""
        gameState.chatDraft = ""
        showAutocomplete = false
    }
}

/// A set hand's fault line stands apart from the coral team's colour, as the web's
/// .log-row.is-fault: a faint red ground, a solid red bar at the left, the full row's width.
/// The /help room notice gets the same chrome in the suggestion's gold (.log-row.is-help), the
/// tutorial's room lines in that gold too (owner 2026-12-07) (.log-row.is-tutorial), a spectator's chat
/// line in the spectator green (.log-row.is-spectator-chat; owner 2026-12-07).
struct HighlightRowChrome: ViewModifier {
    /// The bar's colour, nil for a plain row.
    let tint: Color?
    var groundOpacity: Double = 0.16

    func body(content: Content) -> some View {
        if let tint {
            content
                .padding(.vertical, 2)
                .padding(.horizontal, Theme.Space.s2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(tint.opacity(groundOpacity))
                .overlay(alignment: .leading) {
                    Rectangle().fill(tint).frame(width: 3)
                }
                .clipShape(UnevenRoundedRectangle(bottomTrailingRadius: Theme.Radius.sm, topTrailingRadius: Theme.Radius.sm))
        } else {
            content
        }
    }
}

struct GameLogEntryView: View {
    let entry: ChatMessage

    var body: some View {
        HStack(alignment: .top, spacing: Theme.Space.s1) {
            if entry.type == .system {
                Text(entry.message)
                    .font(Self.isHighlighted(entry) ? .caption2.weight(.semibold) : .caption2)
                    .foregroundColor(Self.systemColor(entry))
                    // a fault line, the /help notice and the tutorial's lines are upright, as the web's
                    // .log-row.is-fault / .is-help / .is-tutorial; other system rows italic
                    .italic(!Self.isHighlighted(entry))
                    .accessibilityIdentifier(Self.rowIdentifier(entry))
                    .modifier(Self.chrome(entry))
            } else if entry.type == .spectator {
                spectatorRow
            } else {
                Text("\(entry.username):")
                    .font(.caption2.bold())
                    .foregroundColor(usernameColor)
                Text(entry.message)
                    .font(.caption2)
                    .foregroundColor(Theme.textPrimary)
            }
        }
    }

    /// A spectator's chat line (a pure spectator's, or a watching owner's: the wire's isSpectator)
    /// stands out as the fault / help / tutorial rows do (owner 2026-12-07: "spectator chat is hard
    /// to notice"; the web's .log-row.is-spectator-chat): the spectator green's bar and ground, an
    /// eye first (the spectator badge's), the name bold in that green, the message in the normal
    /// text colour. The eye and the "name: message" shape keep it apart from the tutorial's
    /// near-identical green, also for colour-blind players. One VoiceOver element, "lou, watching:
    /// go go"; the long-press menu (View Profile, Report, Block) stays the row's, as for any chat line.
    private var spectatorRow: some View {
        HStack(alignment: .top, spacing: Theme.Space.s1) {
            Image(systemName: "eye.fill")
                .font(.caption2)
                .imageScale(.small)
                .foregroundColor(Theme.success)
                .accessibilityHidden(true)
            Text("\(entry.username):")
                .font(.caption2.bold())
                .foregroundColor(Theme.success)
            Text(entry.message)
                .font(.caption2)
                .foregroundColor(Theme.textPrimary)
        }
        .modifier(Self.chrome(entry))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.spokenLine(entry))
        .accessibilityAddTraits(.isStaticText)  // a line of text, as the other rows (and no AXGroup on the Mac)
        .accessibilityIdentifier(Self.rowIdentifier(entry))
    }

    /// The row's chrome: a fault line red, the /help notice gold, a tutorial line gold too,
    /// a spectator's chat line the spectator green (Theme.success, the badge's speaking ring); none
    /// for any other row.
    static func chrome(_ entry: ChatMessage) -> HighlightRowChrome {
        if entry.type == .spectator { return HighlightRowChrome(tint: Theme.success, groundOpacity: 0.12) }
        return entry.isFault ? HighlightRowChrome(tint: Theme.danger)
            : entry.isHelp ? HighlightRowChrome(tint: Theme.gold, groundOpacity: 0.14)
            : entry.isTutorial ? HighlightRowChrome(tint: Theme.gold, groundOpacity: 0.14)
            : HighlightRowChrome(tint: nil)
    }

    /// What VoiceOver reads for a spectator's chat line: "lou, watching: go go".
    static func spokenLine(_ entry: ChatMessage) -> String { "\(entry.username), watching: \(entry.message)" }

    /// A fault line, the /help room notice or a tutorial line: drawn upright and semibold in its chrome.
    static func isHighlighted(_ entry: ChatMessage) -> Bool { entry.isFault || entry.isHelp || entry.isTutorial }

    /// The UI tests' handle on a highlighted row or a spectator's chat line ("" for any other).
    static func rowIdentifier(_ entry: ChatMessage) -> String {
        if entry.type == .spectator { return "logSpectatorRow" }
        return entry.isFault ? "logFaultRow" : entry.isHelp ? "logHelpRow" : entry.isTutorial ? "logTutorialRow" : ""
    }

    /// A system row's colour: a set hand's fault line red (danger.text, the web's
    /// .log-row.is-fault), the /help room notice in the suggestion's gold (.log-row.is-help),
    /// a tutorial line in that gold too (owner 2026-12-07; until then the cap's green:
    /// .log-row.is-tutorial), a row only I see (my /help answer) dim in that gold, any other dim.
    static func systemColor(_ entry: ChatMessage) -> Color {
        if entry.isFault { return Theme.error }
        if entry.isHelp { return Theme.gold }
        if entry.isTutorial { return Theme.gold }  // the /help gold (owner 2026-12-07; the cap's green before)
        return entry.isPrivate ? Theme.gold.opacity(0.75) : Theme.textDim
    }

    private var usernameColor: Color {
        // Use team-based color if position is available
        if let position = entry.position {
            return UsernameColor.teamColor(for: position)
        }
        // Fall back to username-based color
        return UsernameColor.color(for: entry.username)
    }
}

/// What a chat line starting with "/" does (the web GameLog.submitChat rule, with the
/// server's "Unknown command: /x" answered in place: a spectator's or a watching owner's
/// unknown command gets no answer from the server at all). A deliberate difference from the
/// web, which sends every line and shows the server's reply.
enum ChatCommand {
    enum Resolution: Equatable {
        /// Send this command (the line was it, or its unique prefix).
        case send(String)
        /// Not a command: its first word, for "Unknown command: /x".
        case unknown(String)
    }

    /// Commands the server answers from anyone (server/socket/chatHandlers.js spectatorCommand):
    /// typed in full they are sent whatever the list shows. A spectator recorded as a seat's
    /// owner takes it back with `/active`, though a spectator's list shows only `/leave`.
    /// `/help` too (the server answers a spectator "/help is for players only."), and `/tutorial`
    /// ("/tutorial is for players only.").
    static let server = ["/active", "/leave", "/help", "/tutorial"]

    static func resolve(_ text: String, commands: [String]) -> Resolution {
        let line = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let query = line.lowercased()
        if server.contains(query) { return .send(query) }
        // "/tutorial on" / "off" / "keep" (or a unique prefix of /tutorial with a word): sent with it
        if let tutorial = TutorialRules.typedLine(line, commands: commands) { return .send(tutorial) }
        if query != "/" {
            let matches = commands.filter { $0.hasPrefix(query) }
            if matches.count == 1 { return .send(matches[0]) }
        }
        return .unknown(String(line.split(separator: " ").first ?? "/"))
    }
}
