# Server: Get Your Bid

Never auto-loaded: open it for `server/game/gameMode.js`, the `gyb*` rules in `rules.js`, `game.gyb` and `game.seatCount`, `bot/gybStrategy.js`, the cap `getYourBid` and the lists, the Get Your Bid wire and its tests. Rules every session needs are in `server/CLAUDE.md`; this file holds the detail. Keep it current in present tense; history goes in PR bodies, never here.

## The mode and its rules

- Rules for players: `docs/RULES.md` "Get Your Bid"; iOS side: `iOSClient/CLAUDE.md` "iOS Get Your Bid". A lobby option on the web and in iOS from 1.2.7 (41), never a tournament table.
- Three seats, no teams; the base game's card play (every other seat is an opponent of a HI joker lead). Each seat scores only for taking exactly its bid: 10 + the bid, an exact 0 scores 5, anything else 0, never negative. No bores. On hands of 5 or more cards the last bidder (the dealer) may not make the bids add up to the hand (the Forbidden Bid); taking exactly that many tricks anyway scores 1. All zeros is played, never redealt, led by the first bidder. No rainbow bonus (the owner's scoring lists none: ask before adding one), no HSI, no /help, no tutorial, no stats.

## One engine, one flag

- `server/game/gameMode.js` exports `MODE` ({CLASSIC: 'classic', GYB: 'gyb'}), `GYB_CAP` ('getYourBid'), `GYB_SEATS` (3), `CLASSIC_SEATS` (4), `normalizeMode`, `isGyb`, `seatsOf`, `GYB_UNSUPPORTED` (the shared refusal wording).
- `lobby.mode` ('gyb', else absent) is set by `createLobby {mode}` (`GameManager.createNamedLobby`), carried by play again (`playAgain.originOf` / `openLobby`), and becomes `game.mode` (`GameManager.createGame(ids, {mode})`, `new GameState(id, {mode})`); fixed for the game's life.
- `game.seatCount` (3 | 4) and `game.isSolo` replace every hardcoded 4 on the turn path: `rules.rotatePosition(pos, n)`, `determineWinner(trick, lead, trump, n)`, `findHighestBidder(start, bids, n)`, `isLegalPlay({..., solo})`, GameState's draw / bid / play / `_stageErrors` checks, `SeatState.validateSeats`, `tableView.openTrick(game, n)` (n is passed, never read there: `assist/seatView` may only read its own field list), and the draw paths' `drawIndex === game.seatCount`. Seat 4 never exists (`seats[4]` null; loops over 1..4 that null-check are unchanged). A new place that counts seats must use `game.seatCount`, never 4.

## Rules functions and state

- Pure functions in `server/game/rules.js`: `gybHandScore`, `gybForbiddenBid` (only on hands of `GYB_FORBIDDEN_MIN_HAND` 5 or more cards; null otherwise), `isValidGybBid`, `gybSafeBid` (the bot fallback and the bid clock's timeout bid: '0', or '1' when 0 is forbidden), `gybDrawPosition` (the highest card sits at 1, no partner swap). `GameState.isBidLegal` picks the bid rule; `GameState.gybForbidden()` derives `{position, bid}` from the bids and the dealer (never stored).
- State: `game.gyb = {scores: {1,2,3}, made: {1,2,3}}` (null in the base game). The team fields keep their classic SHAPE and carry no meaning: `score` stays 0/0, `bids` becomes `{team1: sum, team2: 0}` after bidding so the stage invariants hold, `tricks.team1/team2` still count by parity so their sum is the tricks played, mults 1, rainbows 0. Each seat's tricks are `game.handTricks`.
- `gameHandlers.handlePostBid` has the mode's branch (no REDEAL; the lead from `findHighestBidder`, which gives the first bidder on all zeros); `handleHandComplete` splits into `scoreGybHand` / `scoreClassicHand` and the shared `finishGame`; `handleDrawComplete` skips `teamsAnnounced` and its hold.

## Not saved, not recorded

- `gameCodec.refusal` answers 'mode' for a Get Your Bid game, and `mode` / `gyb` are DERIVED fields (a restored game is classic), so a Get Your Bid table does not survive a deploy even with `LIVE_PERSIST=on`.
- `finishGame` skips `recordGameStats` and `assistHandlers.gameFinished`: no `gameRecords` entry, no `stats` / `botStats`, a new account's tutorial flag untouched. Adding stats later means a codec version and a record shape first.

## Bots

- `server/game/bot/gybStrategy.js` (pure; exports `decideBid`, `decideCard`, `expectedTricks`, `beats`; every personality plays it): bids the hand's expected tricks (HSI's share scaled to three seats) moved off the Forbidden Bid, takes tricks while it needs them and ducks once it has its bid.
- `BotController.processBotBid` / `processBotPlay` route by `isGyb(game)`; the team quips (`sentABoyChat`, `notBeStupidChat`, `handleHandCompleteChat`, `updatePartnerHistory`) return early. Seat bots (lazy, resign, AFK) use the same path, so every seat rule of "Seats and presence" holds unchanged.

## The client cap and the lists

- Only the web and iOS from 1.2.7 (41) send the clientHello cap `getYourBid` (`clientInfo.KNOWN_CAPS`, `clientInfo.listOpts`, which returns `{wide, gyb}`).
- Without it: `createLobby {mode: 'gyb'}`, `joinLobby` (`GameManager.joinSpecificLobby {gyb}`), `joinAsSpectator` and `rejoinGame` (`reconnectHandlers.seatRejoin`) are refused with `GYB_UNSUPPORTED`; sign-in / restoreSession name no active game and keep the pointer (`authHandlers.gybHidden`); the lists leave such lobbies and tables out (`getAllLobbies({gyb})`, `getInProgressGames(viewer, {gyb})`, `joinMainRoom({gyb})`).
- While one exists (`GameManager.hasGybActivity`) `gameLifecycle.emitLobbiesUpdated` sends each main-room socket its own lists (`emitLobbiesUpdatedPerSocket`); otherwise that path is the plain broadcast.
- Lobbies seat `seatsOf(lobby)`: the family-lobby rules at 3 (the first three ready play, the rest watch), Add Bot up to 3.

## Wire

- Additive only (`contract/README.md` "Client capabilities", `contract/CLAUDE.md` "Get Your Bid"): `gyb` on gameStart, doneBidding, handComplete, gameEnd and play again's `lobbyReturn.lastGame` (`socket/playAgain.js`); `mode` on lobby events, list entries and allPlayersReady.
- The v2 snapshot keeps its frozen four-seat shape (padded); `snapshotHandlers.gybExtra(game)` spreads `gyb` (`GameState.gybWire()`: scores, made, hands, forbidden (in-hand only), the three-card `trickHistory`) into every carrier (`carrierFor`, actionRejected, stateSnapshot, the watchHand reply).

## /help and the tutorial

- `assistHandlers.gybRefused` answers one private line ("/help is not available in Get Your Bid." / "The tutorial is not available in Get Your Bid.") from every entry (`request`, `help`, `tutorialCommand`); `autoStart` skips the mode.

## Tests

- `server/game/__tests__/gybRules.test.js`: scoring, the Forbidden Bid, three-seat turns / winner / lead / HI joker, the bot's bids.
- `server/socket/__tests__/getYourBid.test.js`: the lobby and its lists, an app without the cap, a whole 13-hand game checked hand by hand against the rules with nothing recorded, play again, the Forbidden Bid and all zeros with three humans, /help and /tutorial, a snapshot and its carrier.
