import SwiftUI

/// Where the Mac's table shows the score (Mac PR4, plan §3.3 "Score bar"): the window toolbar's
/// principal slot (`ScoreToolbarItem`) instead of the score bar over the felt. Kept on because
/// `MacWindowLayoutTests.testTheScoreBarInTheToolbarSweep` shows the table gains height with no
/// degraded layout in any window size or inspector state (the felt is the score bar's 71 to
/// 109 pt taller, and the zoom grows wherever the height held it). One line to turn it off:
/// `enabled`, and the score bar is back over the felt, as in PR3. iOS never uses it.
enum MacScoreBar {
    /// The switch (macOS).
    static let enabled = true

    /// The score is a toolbar item: on the Mac with the switch on, never on iOS.
    static var inToolbar: Bool {
        #if os(macOS)
        return enabled
        #else
        return false
        #endif
    }
}

/// The score bar's content as the toolbar item shows it (pure over the store: tests render it
/// with any names and scores).
struct ScoreToolbarModel: Equatable {
    /// One side of a team game: its two names, score in its team's colour, bore level, bids
    /// and tricks (the content bar's three lines in two).
    struct Side: Equatable {
        var names: ScoreBarView.SideNames?
        var score: Int
        var team: Int
        var level: String?
        var bids: String?
        var tricks: String
    }

    var mine: Side
    var theirs: Side
    /// Get Your Bid's three players (nil in a team game).
    var solo: [ScoreBarView.SoloColumn]?
    var trump: Card?
    var hand: Int
    var hasScorecard: Bool

    @MainActor
    static func from(_ g: GameState) -> ScoreToolbarModel {
        let myTeam = Positions.getTeamNumber(g.viewPosition)
        let names = ScoreBarView.viewerTeams(position: g.watchedSeat ?? g.position, spectator: g.isPlainSpectator,
                                             usernames: g.players.teamNames)
        let mults = ScoreBarView.sideMults(team1: g.team1Mult, team2: g.team2Mult, myTeam: myTeam)
        return ScoreToolbarModel(
            mine: Side(names: names.team, score: g.teamScore, team: myTeam, level: ScoreBarView.boreLevel(mults.mine),
                       bids: g.teamBids, tricks: ScoreBarView.tricksText(g.teamTricks, of: g.bidTotals?.mine)),
            theirs: Side(names: names.opp, score: g.oppScore, team: 3 - myTeam, level: ScoreBarView.boreLevel(mults.theirs),
                         bids: g.oppBids, tricks: ScoreBarView.tricksText(g.oppTricks, of: g.bidTotals?.theirs)),
            solo: g.isGyb ? ScoreBarView.soloColumns(g) : nil,
            trump: g.trump, hand: g.currentHand, hasScorecard: g.hasScorecard)
    }
}
