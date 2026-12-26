import SwiftUI

struct LobbyChatView: View {
    /// A "Chat" title row of this height above the messages (the wide lobby's
    /// right column, level with the header beside it); nil: none.
    var titleHeight: CGFloat? = nil
    /// Beside top pills (`TopPills`) the title is level with them, no rule; under a stacked screen's
    /// content one rule and no title.
    var top = TopBand()

    @EnvironmentObject var lobbyState: LobbyState
    @EnvironmentObject var authState: AuthState
    @State private var message = ""
    @State private var reportTarget: String?

    var body: some View {
        VStack(spacing: 0) {
            if top.mode != .header {
                if !top.stacked { TopChatTitle(top: top) }
            } else if let titleHeight {
                HStack {
                    Text("Chat")
                        .font(.headline)
                        .foregroundColor(Theme.textPrimary)
                    Spacer()
                }
                .padding(.horizontal)
                .frame(height: titleHeight)
            }

            ChatTopRule(top: top)

            // Messages
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: Theme.Space.s1) {
                        let dividers = ChatTimestamps.dividerIndices(lobbyState.messages.map(\.timestamp))
                        // distinct name colours, as the web's chats (generateDistinctColor)
                        let hues = UsernameColor.distinctHues(for: lobbyState.messages)
                        ForEach(Array(lobbyState.messages.enumerated()), id: \.element.id) { i, msg in
                            ChatBubbleView(message: msg, hue: hues[msg.username])
                                .id(msg.id)
                                .reportBlockMenu(for: msg, currentUsername: authState.username, reportTarget: $reportTarget)
                                .chatTimeDivider(dividers.contains(i), date: msg.timestamp)
                        }
                    }
                    .padding(.horizontal, top.mode == .header ? Theme.Space.s3 : TopPills.edge)
                    .padding(.top, top.stacked && top.mode != .header ? TopPills.gap : 6)
                    .padding(.bottom, top.mode == .header ? 6 : 0)
                }
                .scrollDismissesKeyboard(.interactively)
                .fadesUnderTopPills(top, bottomToo: true)
                .followsNewestMessage(proxy, lastID: lobbyState.messages.last?.id, count: lobbyState.messages.count)
            }

            if top.mode == .header { Divider().background(Theme.inputBorder, ignoresSafeAreaEdges: .vertical) }

            // Input
            HStack(spacing: Theme.Space.s2) {
                TextField("Chat...", text: $message)
                    .textFieldStyle(BABTextFieldStyle())
                    .onSubmit(sendMessage)
                    .accessibilityIdentifier("lobbyChatField")
                    .macChatField()  // the Mac: the cursor comes here when the player opens the chat

                Button(action: sendMessage) {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.title2)
                        .foregroundColor(message.isEmpty || rejoining ? Theme.textDim : Theme.primary)
                }
                .disabled(message.isEmpty || rejoining)
                .accessibilityLabel("Send")  // not the symbol's "Arrow Up Circle"
                .borderlessOnMac()
            }
            .modifier(ChatInputEdges(top: top, header: Theme.Space.s2))
        }
        .safetyAlerts(reportTarget: $reportTarget, reportContext: "lobby chat")
        .onAppear { if message.isEmpty { message = lobbyState.chatDraft } }
        .onChange(of: message) { lobbyState.chatDraft = message }
    }

    /// The restore's joinLobby is unanswered: this socket is not in the lobby yet, and the
    /// server drops a line from it without a word (addLobbyMessage "Not in a lobby"), so the
    /// line stays in the field until the seat is back.
    private var rejoining: Bool { lobbyState.rejoiningLobbyId != nil }

    private func sendMessage() {
        let text = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !rejoining else { return }
        LobbyEmitter.lobbyChat(message: text)
        message = ""
        lobbyState.chatDraft = ""
    }
}
