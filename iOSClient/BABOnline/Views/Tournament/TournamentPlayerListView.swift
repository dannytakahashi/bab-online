import SwiftUI

/// The tournament lobby's players. Every ready mark is a status (a green check when ready, an
/// empty circle when not), except my own wherever the lobby shows its slot (the lobby phase and
/// between rounds, not a spectator; owner 2026-11-28): there my mark is the button for my own
/// ready flag, host and member alike (`TournamentLobbySlot.MyMark`), so nothing sits under the
/// slot's button. During a round, the cut and the results there are no marks (`TournamentLobbySlot.showsMarks`):
/// nobody readies up then, and a column of empty circles read as nobody being ready.
struct TournamentPlayerListView: View {
    @EnvironmentObject var authState: AuthState
    @EnvironmentObject var tournamentState: TournamentState

    /// My own mark as a button: what it shows (the lobby's local flag, so a tap shows at once,
    /// before tournamentReadyUpdate), whether it can send now, and the lobby's toggleReady.
    struct MyMarkButton {
        var mark: TournamentLobbySlot.MyMark
        var enabled: Bool
        var action: () -> Void
    }

    /// nil: my mark is status only (no slot: a round in play, the cut, the results, a spectator).
    var myMark: MyMarkButton? = nil
    /// The number of players beside the heading (under top pills, whose line has no room for it).
    var showsCount = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Players")
                    .font(.caption.bold())
                    .foregroundColor(Theme.textSecondary)
                Spacer()
                if showsCount {
                    Text(TournamentLobbySlot.Copy.players(tournamentState.players.count))
                        .font(.caption)
                        .foregroundColor(Theme.textSecondary)
                }
            }
            .padding(.horizontal)
            .padding(.top, Theme.Space.s3)
            .padding(.bottom, Theme.Space.s1)

            VStack(spacing: Theme.Space.s2) {
                ForEach(tournamentState.players) { player in
                    playerRow(player)
                }
            }
            .padding(.horizontal)
            .padding(.bottom, Theme.Space.s2)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("tournament.players")
    }

    private func playerRow(_ row: TournamentPlayer) -> some View {
        let isCurrentUser = row.username == authState.username
        let myButton = isCurrentUser ? myMark : nil
        // my row reads the local flag where it is a button, as the slot does
        var player = row
        if let myButton { player.isReady = myButton.mark.isReady }
        // past the ready deadline a member who is not ready sits the next round out
        let sitsOut = TournamentBegin.sitsOut(player, phase: tournamentState.phase,
                                              deadlinePassed: tournamentState.readyDeadlinePassed)

        return HStack(spacing: Theme.Space.s3) {
            // Avatar
            Circle()
                .fill(isCurrentUser ? Theme.primary.opacity(0.3) : Theme.surfaceLight)
                .frame(width: 40, height: 40)
                .overlay(
                    Image(systemName: "person.fill")
                        .foregroundColor(isCurrentUser ? Theme.primary : Theme.textSecondary)
                        .accessibilityHidden(true)
                )

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(player.username)
                        .font(.body.bold())
                        .foregroundColor(isCurrentUser ? Theme.primary : Theme.textPrimary)

                    if isCurrentUser {
                        Text("(you)")
                            .font(.caption)
                            .foregroundColor(Theme.textDim)
                    }

                    if player.isCreator {
                        Text("HOST")
                            .font(.caption2.bold())
                            .foregroundColor(Theme.warning)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Theme.warning.opacity(0.15))
                            .cornerRadius(Theme.Radius.sm)
                    }
                }

                if !player.connected {
                    Text("reconnecting\u{2026}")
                        .font(.caption2)
                        .foregroundColor(Theme.textDim)
                        .italic()
                } else if sitsOut {
                    Text("Sitting out")
                        .font(.caption2)
                        .foregroundColor(Theme.textSecondary)
                        .accessibilityIdentifier("tournament.sittingOut")
                }
            }

            Spacer()

            // Ready indicator: a status, or my own flag's button
            if let myButton {
                Button(action: myButton.action) {
                    readyMark(player.isReady)
                }
                .bareButtonStyle()  // my mark looks like the others' (no bezel on the Mac)
                .disabled(!myButton.enabled)
                .opacity(myButton.enabled ? 1 : 0.5)
                .accessibilityLabel(myButton.mark.label)
                .accessibilityHint(myButton.mark.hint)
                .accessibilityIdentifier(TournamentLobbySlot.MyMark.identifier)
                .macTooltip(myButton.mark.hint)
            } else if TournamentLobbySlot.showsMarks(phase: tournamentState.phase) {
                readyMark(player.isReady)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(player.isReady ? "Ready" : "Not ready")
            }
        }
        .frame(minHeight: Theme.hitTarget)  // as tall without its mark
        .padding(.horizontal)
        // 8, not 10: the 44 pt mark (40 pt avatar) keeps the row 60 pt tall, as before
        .padding(.vertical, 8)
        .background(Theme.surface)
        .cornerRadius(Theme.Radius.md)
        .opacity(player.connected ? 1.0 : 0.5)
    }

    /// The check or the empty circle, in a 44 pt square on every row (my button's hit target; the
    /// other rows' marks line up with it, and every row is the same height).
    private func readyMark(_ ready: Bool) -> some View {
        Image(systemName: ready ? "checkmark.circle.fill" : "circle")
            .foregroundColor(ready ? Theme.success : Theme.textDim)
            .font(.title3)
            .frame(minWidth: Theme.hitTarget, minHeight: Theme.hitTarget)
            .contentShape(Rectangle())
    }
}
