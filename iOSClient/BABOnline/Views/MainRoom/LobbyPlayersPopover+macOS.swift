#if os(macOS)
import SwiftUI

/// The Mac's View Players (Mac PR4b, plan §3.2): a main-room card's players in a popover from
/// the row's context menu or Game > View Players (`MacLobbyList`). A waiting lobby lists every member (all
/// 8 of a family lobby, which the card cuts at two lines); a game in progress its partnerships,
/// each headed by the partners' names with the score, or Get Your Bid's seats with theirs. A
/// person's row opens their profile in this same popover (the popover form of
/// PlayerProfileView, `MacProfilePopover.size`), with Players to come back (Cmd-[) and the
/// profile's close button (Escape) to close it all; a bot's row is plain. Names only, never a
/// team number. Watchers come as a count, so they are in the subtitle only.
struct LobbyPlayersPopover: View {
    let members: LobbyMembers
    /// The profile on show; nil: the list.
    @State private var profile: String?

    /// The context menu's item.
    static let menuTitle = "View Players"
    static let listWidth: CGFloat = 280

    var body: some View {
        if let profile {
            profilePage(profile)
        } else {
            list
        }
    }

    // MARK: - The list

    private var list: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s3) {
            VStack(alignment: .leading, spacing: 2) {
                Text(members.title)
                    .font(.headline)
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(2)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("lobbyPlayers.title")
                Text(members.subtitle)
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                    .accessibilityIdentifier("lobbyPlayers.subtitle")
            }
            ForEach(members.groups) { group in
                VStack(alignment: .leading, spacing: 2) {
                    if let heading = group.heading { headingRow(heading, group: group) }
                    ForEach(group.members) { member in
                        ViewPlayersRow(member: member) { profile = member.username }
                    }
                }
            }
        }
        .padding(Theme.Space.s4)
        .frame(width: Self.listWidth, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .background(Theme.background)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("lobbyPlayers")
    }

    /// "uma & wes" in the partnership's colour (the card's score line), the score trailing.
    private func headingRow(_ heading: String, group: LobbyMembers.Group) -> some View {
        HStack(spacing: Theme.Space.s2) {
            Text(heading)
                .font(.caption.bold())
                .foregroundStyle(group.tint == .second ? Theme.teamB : Theme.teamA)
                .lineLimit(1)
            Spacer(minLength: 0)
            if let score = group.score {
                Text("\(score)")
                    .font(.caption.bold().monospacedDigit())
                    .foregroundStyle(Theme.textSecondary)
            }
        }
        .padding(.top, Theme.Space.s1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(group.spokenHeading ?? heading)
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("lobbyPlayers.heading.\(group.id)")
    }

    // MARK: - A profile

    /// The profile's popover page at its own size, Players over its top leading corner (the
    /// close button holds the trailing one).
    private func profilePage(_ name: String) -> some View {
        PlayerProfileView(username: name, inPopover: true)
            .overlay(alignment: .topLeading) {
                Button { profile = nil } label: {
                    Label("Players", systemImage: "chevron.left")
                        .font(.callout.weight(.semibold))
                        .padding(.horizontal, Theme.Space.s3)
                        .frame(minHeight: 30)
                        .background(Theme.surface, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.textSecondary)
                .keyboardShortcut("[", modifiers: .command)
                .accessibilityLabel("Players")
                .accessibilityHint("Back to the players")
                .accessibilityIdentifier("lobbyPlayers.back")
                .help("Back to the players")
                .padding(Theme.Space.s2)
            }
    }
}

/// One player: the initial (the list carries no pictures; a bot's robot), the name (a bot's
/// without the 🤖, with the BOT tag), "You" on mine, a Get Your Bid score; a person's row is a button with a chevron and a hover tint, a bot's is plain.
private struct ViewPlayersRow: View {
    let member: LobbyMembers.Member
    let open: () -> Void
    @State private var hovering = false

    var body: some View {
        if member.hasProfile {
            Button(action: open) {
                content(chevron: true)
                    .background(hovering ? Theme.surface : Color.clear, in: RoundedRectangle(cornerRadius: Theme.Radius.sm))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(member.spokenLabel)
            .accessibilityHint(member.profileHint)
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("lobbyPlayers.row.\(member.username)")
        } else {
            content(chevron: false)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(member.spokenLabel)
                .accessibilityIdentifier("lobbyPlayers.row.\(member.username)")
        }
    }

    private func content(chevron: Bool) -> some View {
        HStack(spacing: Theme.Space.s3) {
            AvatarImageView(pictureKey: nil, name: member.username)
                .frame(width: 26, height: 26)
            Text(member.shownName)
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(1)
                .truncationMode(.tail)
            if member.showsBotTag {
                // the game lobby's tag (LobbyPlayerRow)
                Text("BOT")
                    .font(.caption2.bold())
                    .foregroundColor(Theme.warning)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Theme.warning.opacity(0.15))
                    .cornerRadius(Theme.Radius.sm)
                    .fixedSize()
            }
            if member.isMe {
                Text("You")
                    .font(.subheadline)
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize()
            }
            Spacer(minLength: 0)
            if let score = member.score {
                Text("\(score)")
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(Theme.textSecondary)
            }
            if chevron {
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Theme.textDim)
            }
        }
        .padding(.horizontal, Theme.Space.s2)
        .frame(minHeight: 34)
    }
}
#endif
