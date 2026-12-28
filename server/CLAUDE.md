# Server: game engine, seats and table lifecycle

Loads automatically when Claude reads a file under `server/`; the root `CLAUDE.md` "Where to read" table lists every other area. `server/admin/` and `server/demo/` have their own CLAUDE.md files, which load on top of this one.

## Keeping this file current

- This file holds only what is true today and what every session needs before touching server code. Detail (identifiers, event names, constants, timers, file and function names, tests, how a feature works step by step) lives in the `docs/claude/server-*.md` files listed in "Where to read" at the end.
- PR history, owner quotes and verification go in the PR body, never here or in those docs.
- When behavior changes, edit the statement that describes it, in present tense; a new fact goes under its topic, not at the end.
- CI fails if this file passes 30,000 bytes (`scripts/check-claude-md-size.js`).

## Key Architecture Patterns

- `GameManager` (singleton): main room, lobbies, live games, tournaments. `GameState`: one game. `rules.js`: pure game logic. Socket handlers are wrapped with validation, rate limiting and error handling; Socket.IO options (cors, `connectTimeout` 10 s) in `server/socket/serverOptions.js`.
- Never a bare `setTimeout` / `setInterval`: a throw is an uncaughtException, exit 1, every game dropped. Use `utils/safeTimer.js` `safeTimeout(fn, ms, label)` / `safeInterval`, or `game.setTimer`; `safeTimer.test.js` fails on a new bare timer.

## Key Data Structures

- GameState fields (`seats`, `players` / `positions`, `entrants`, `hands`, `bids`, `stage`, `bidClock`, `hsiValues`, `gameLog`): `docs/claude/server-engine.md`, GameState fields.
- HSI: a seat owner receives only its own position's value (spectators none); `server/testUtils/hsiGuard.js` fails any test that leaks another seat's.
- A log line's chat sender `from` is internal, never on the wire. Code that checks senders against `users` must skip bot personas (`🤖 ` prefix, `isBotName`).
- Bids: `rules.BID_VALUES` is the one list; legality is `rules.isValidBid`.

## Game phase FSM

- `game.stage` changes only through `game.transition(F, T)` (call sites: `if (!game.transition(F, T)) return;`), `tryTransition` and `terminate`. Never write `game.phase` / `game.bidding` (read-only projections); gate on `game.stage` (`acceptsTurnInput()`, `actionTypeForTurn()`, `isPreSeating()`), never on flags.
- Waits: `if (!(await game.pause(ms))) return;`; timers: `game.setTimer(key, ms, fn)`; bot actions: `BotController._arm`. A new timer path outside these escapes the epoch cancel and the self-fence.
- Abort only through `gameLifecycle.abortGame(io, game, reason)`; start the draw only through `gameLifecycle.beginDraw`; `recordDraw` is the only writer of draw state; `gameEnd` goes out before stats are persisted.
- `GameState.restoreFrom` / `restoreSeats` are called only from `persist/gameCodec.js` `hydrate`, on a fresh GameState.
- Codec field guard: a new field of GameState, seat records, BotPlayer or TournamentState goes in its codec's `SAVED` or `DERIVED` (`gameCodec.js`, `tournamentCodec.js`; `gameCodec.fieldGuard.test.js` names an unlisted one). A field optional both ways joins `SAVED` without a `CODEC_V` bump (the release before cannot read a bumped doc, so a rollback would drop every live game) and re-pins the field guard; any other change to what is saved bumps `CODEC_V` / `TOURNAMENT_CODEC_V` and keeps the old version in `READ_VERSIONS`. The version history is in `gameCodec.js`'s header.
- Live persist rules: a saved change must pass a hook in the same synchronous run (`nextSeq`, `_afterSeat`, `_applyTransition`, `addLogEntry`; a TournamentState field written directly calls `t._changed?.()`; a log line edited in place calls `liveStore.markFullLog(game)`). Hooks are passive: never draw `Math.random`, emit, throw or await. Game code never awaits the store except the terminal claim. Persist code never logs a doc, a hand or chat.
- While `restoreGame.isGated(game)` nothing runs by itself (no bot action, AFK, stall watchdog or bid clock). `game.freeze()` is the one-way handoff stop; `suspend()` / `unsuspend(io)` the reversible self-fence.

## Pacing

- `server/game/pacing.js` is the only home of presentation delays and bot think ranges (not safety timers such as grace, abandon and the progress watchdog). Read `pacing(game).X` at call time, never destructure: tests and the ambient / SOLO overlays swap the values. Every non-zero profile meets the shipped iOS floors (`pacing.test.js`); profiles, floors and the SOLO overlay: the `pacing.js` header. After a retune, repin the pacingBudget report (`docs/claude/server-engine.md`, Pacing).
- A bot's think range may depend on public state only: never a quicker range for "one legal card" (it leaks a void). One `Math.random()` per bot action.
- Inside a trick or hand hold (`game.scheduleResume`) every bid / play is rejected `not_your_turn`, never queued. The wire carries a relative `resumeInMs`, never an absolute time.
- Before merging a pacing change (owner): play one hand of the App Store build against staging and check the gaps (`docs/claude/server-engine.md`, Manual pacing check).

## Bots

- Every bid and play, human or bot, goes through `GameState.applyBid` / `applyPlay` (a bot card is `checkPlay`ed first, so a bot's hand never reorders). A refused or throwing bot logs `gameLogger.error` and falls back to `rules.safeBid` / `rules.firstLegalCard`; never drop it silently.
- Bot decisions are reproducible: the play search is seeded from the position with a node budget, never a clock or `Math.random`; quip rolls use `botController.chatRoll`, never `Math.random`, so seeded runs keep their RNG stream. Decision `trace` arguments are for /help only: bots never pass one and decide identically with one (`decisionTrace.test.js`).
- Benchmark strategy changes with `npm run sim` against `sim/legacyStrategy.js`. Any bot-decision change (strategy, `playSearch.js`, `bidModel.js`) re-records the wire golden (`UPDATE_WIRE_GOLDEN=1`), the iOS fixtures (`npm run ios:fixtures`), the contract fixtures (`npm run contract:fixtures`) and the /help review texts (`node server/game/assist/sim/buildFixtures.js`). It also raises `RATING_V` (`server/game/rating/version.js`), so every player's skill rating is measured against the same Mary. `bot/bidModel.js` is GENERATED: refit it after any bidding or card-play change (`sim/README.md`).
- Every bot timer (lazy, resign and draw-leaver bots included) goes through `BotController.scheduleBotAction` / `sendBotChat`, keyed `${gameId}:${botSocketId}:...`, so `cancelBotActions` (`/active`) and `cleanupGame` clear it.
- A bot turn or a server-only stage must move on by itself: the progress watchdog (`server/socket/progressWatchdog.js`) retries, then aborts. A human turn never arms it (the AFK watchdog owns slow humans).
- `rules.handFaults` is the one source of faults (fault lines, `setsCaused`, scorecard, badges); a set bore is always at fault (owner).

## Game history

- Game history (`server/game/playHistory.js`, pure; `server/socket/historyHandlers.js`): `game.playHistory` is written beside writes the game codec already saves (`GameState.applyBid` / `applyPlay`, the all-zero redeal in `gameHandlers.handlePostBid`, `resumeTrick`, `scoreClassicHand`) and is saved by the codec; a new move path must note it too. A record gets `gameRecords.plays` (`recordPlays`) only for a finished base game of four seats with no native `bot` seat (a lazy / resign bot finishing a seat and /help still count, so `withBots` is not the test) and only when every scorecard hand is whole: a history is whole or absent. A game with a native bot seat keeps the same as `gameRecords.botPlays` (`recordBotPlays`), for grading play only: never answer a client from it.
- Records are by seat position, never by name (names come from `statsDeltas.names`), so a rename, merge or deletion rewrites nothing. `getGameHistory` / `getGameDetail` answer participants only: anyone else gets 'Game not found', exactly as a missing id (owner). `game.coach` (a player's costliest moves, `game/rating/coach.js`) goes only to the player who made them.
- Game notes (`server/socket/gameNotes.js`): `announce` runs only on a fresh record insert, never a replay; every read (live and `getGameDetail`) goes through `notesWire`, which leaves out authors that socket blocked.

## Badges

- Earned-only (owner): a badge a player has not earned is never shown or named; the catalog (`server/game/badges.js`, pure) never goes on the wire, only `publicBadge` entries of earned ones, and only to sockets with the cap `badges`.
- Bot games never count, by the leaderboard's rule and no stricter (the seat's stats go to the human bucket; a lazy-bot game is a human game). The only exceptions: Graduate (`ANY_BUCKET_BADGES`) and Table for One's lifetime count (`anyBucket` in `LIFETIME_COUNTS`). Get Your Bid earns nothing.
- Only HUMAN-made moves earn skill badges (owner; `badges.noteBid` / `notePlay` in `applyBid` / `applyPlay`). A missing `game.badgeTrack` field must under-award, never award wrongly; its insides need no codec re-pin.
- Award paths may re-run (each badge a guarded `$push`); `awardAndNotify` runs before `statsPending` is cleared. Details: the `badges.js` and `badgeAwards.js` headers.
- Adding a badge: an entry in `BADGES`, its rule in `gameBadges` or `lifetimeBadges`, its emblem in `scripts/build-badges.py` (`badges.test.js` holds ids and art files, Android WebP included, to each other). Life Raft and Table for One details: `docs/claude/server-records.md`.

## Seats and presence

- Seats: `server/game/SeatState.js` (`GameState.seats`; records, edge table), orchestration in `server/socket/seatLifecycle.js`. Seats change only through the GameState `seat*` transitions. seatLifecycle runs transition -> playerGames/room -> emits -> `maybeAbort`; handlers only dispatch.
- A bot-controlled seat plays through its own `bot:` socket; the owner's socket (`ownerSocketId`, set exactly while connected) is separate and can never bid/play over it.
- `playerGames` maps exactly: connected entrants (before seating), each seat's `ownerSocketId`, each bot seat's bot socket; never a dead or stale socket. Pure spectators live only in `gameManager.spectatorGames` / `game.spectators`; a mapped socket is never a pure spectator, and a socket leaves spectating before it becomes a seat owner. The newest socket owns a seat.
- `chatMessage` resolves the sender's role (owner / entrant / spectator) first: only the owner socket may `/active`, `/lazy`, `/leave` a seat (sole exception: `reclaimSeat` of an `away` seat). `/help`, `?help` and `/tutorial` go to `assistHandlers` for every role and are never chat; /help never touches a timer.
- Leave is the chat command `/leave` (both clients' Leave buttons send it): at a human seat it is /lazy + leave for good (seat `gone`, rejoin gets `rejoinFailed`). What Leave says must follow `maybeAbort`: change iOS `LeaveOutcome.swift`, web `GameLog.js` and README's `/leave` row together.
- `seatLifecycle.maybeAbort` is the only presence-driven abort; native-bot / ambient tables are never presence-aborted. With no owner connected: a casual table whose owners are all returnable and include a human seat (grace / resignable) waits 15 min (`SOLO_ABANDON_MS`, owner); otherwise (a `gone` owner, all owners bot-played, any tournament table) 60 s.
- AFK (`seatLifecycle.armAfk`, 90 s): a connected human who neither bids nor plays goes lazy as with /lazy. Never in a solo casual game (`afkExempt`). At a tournament table with another owner connected there is no automatic takeover (owner): the others are offered the idle seat. Neither /lazy-then-/active nor dropping buys a fresh clock.
- Bid clock (`server/socket/bidClock.js`, owner): every game, a human bid turn gets 10 s then a 30 s clock, then the server bids 0 (in Get Your Bid `gybSafeBid`, '1' when 0 is the Forbidden Bid). Presence is ignored; bots never arm it and it draws no RNG. Suites that idle a human bid turn past 10 s run with `BID_CLOCK=off`.
- Lazy, AFK, replaced, resigned and /leave'd seats credit their owner (`getOriginalPlayer`, `gameHandlers.seatName`): scores, records and stats name the owner, never a team number; a native bot seat keeps its persona. `pickBotPersonality` never reuses a name at the table.
- After a restore nobody is connected: human seats come back in grace keyed `restored:<gameId>:<pos>` (never on the wire).

## Lobby seats

- One lobby seat per username (`GameManager.findStaleLobbySeat` / `takeOverLobbySeat` / `evictStaleLobbySeat`): a new socket's `joinLobby` takes the old socket's seat over in place (a half-open old socket can live ~45 s). Joining or creating another lobby or a tournament gives the old seat up as a leave.
- A transport disconnect holds a human seat for `GameManager.LOBBY_SEAT_GRACE_MS` (30 s; `suspendLobbySeat` / `expireLobbySeat`). Grace timers live in `gameManager.lobbyGrace`, never on wire objects. Sign-out / account switch leaves at once (`handleDisconnect(..., {lobbyGrace: false})`). A held seat is never ready, so it keeps the lobby waiting.
- One membership per socket (`GameManager.activityOf`: lobby seat, game seat, or incomplete tournament; spectating is not one): every create / join / rejoin / owner-spectate path refuses a socket that belongs elsewhere, and one user never holds a lobby seat and a tournament seat (`giveUpStaleTournament`, `evictStaleLobbySeat`).
- Lobby start has ONE tail, `lobbyHandlers.startLobbyIfAllReady` (`playerReady`, `addBot` via `readyBotsIfHumansReady`, family tables via `readyTableBotsIfFull` / `tableBotsReadied`). `removeBot` unreadies only bots; a human leaving resets every ready flag except in a capacity-8 lobby or for a play-again hold.
- Family lobbies (up to 8) only while every human member sent the clientHello cap `casualSpectators` (`GameManager.lobbyCapacity`: 8, else 4; bots count). The wire without the cap must stay byte-identical (`wireGolden.test.js`): `players` / `reconnecting` are always the first 4 (frozen maxItems 4), the main-room list keeps `playerCount <= 4`, and every extra lobby key goes only into a capable socket's copy (`GameManager.lobbyWire` / `lobbyExtrasWire` / `getAllLobbies({wide})`). A new optional key never reuses a required key's name (the additive-only guard refuses it).
- A lobby of 4 or fewer starts exactly as before (same checks, entrant order, events). The table is `GameManager.lobbyTable`; members off it become spectators of the game.
- Play again (`server/socket/playAgain.js`; caps `playAgain` + `casualSpectators`): `startGameFromLobby` records `game.lobbyOrigin` (never on the wire; never for tournament tables or the demo). At gameEnd `playAgain.plan` must read seats, spectators and voice BEFORE `gameManager.endGame` (its `_retire` clears them) and `playAgain.open` runs right after, before the first await. Never for an aborted game or `PLAY_AGAIN=off`.
- Play-again holds are socketless rows (`away:<uuid>`, never `bot:`), so `handleDisconnect` never reaches them: sign-out must call `playAgain.releaseUser`.
- Every lobby c2s act (Ready, chat, bots, options, rename, "Don't wait", re-entry) settles a play-again member (`playAgain.settle`); a reply that carries no lobby list calls `playAgain.announceSettled`. New lobby handlers must do the same.
- Lobbies are never saved; a lobby-born game saves `lobbyOrigin` (incl. `rotation` and `privacy`) through the game codec, so a lobby-option change that must survive a deploy goes in `lobbyOrigin` and the codec's SAVED list (`gameCodec.fieldGuard.test.js`).
- Rotate partners never rigs the draw's cards (owner): it plans the teams and the draw only picks the dealer. It runs only when every human at the table has the cap `tournamentPairings`; a host whose live socket lacks `rotatePartners` turns it off (`lobbyRotation.settleHost`).
- Private lobbies (web only): the password is never logged; passwords are unique among live private lobbies and the games they started (owner). A private lobby / its game is in no list and is 'Lobby not found' / 'Game not found' by id unless `lobbyPrivacy.mayWatch` or a re-entry path.

## Game notifications

- Game notifications (`server/push/`, `socket/pushHandlers.js`; detail `docs/claude/server-push.md`): `createLobby` arms one decision for the next timer tick (`pacing().NEW_GAME_PUSH_DELAY_MS`, 0); it never changes createLobby's emits. Never a token or key in a log. The per-player gap (5 min) is in memory and resets on a deploy.

## Get Your Bid

- Get Your Bid (`server/game/gameMode.js`; rules `docs/RULES.md` "Get Your Bid"; details `docs/claude/server-gyb.md`): a lobby-only second mode (the web; iOS from 1.2.7 (41)), never a tournament table. One engine, one flag: `lobby.mode` 'gyb' becomes `game.mode`, fixed for the game's life. Code that counts seats uses `game.seatCount` (3 | 4), never a literal 4; seat 4 never exists there (`seats[4]` null). The team fields keep their classic shape and carry no meaning; per-seat state is `game.gyb` and `game.handTricks`.
- No rainbow bonus, HSI, /help, tutorial or stats in Get Your Bid: ask the owner before adding one. Never saved (`gameCodec.refusal` 'mode') or recorded (`finishGame` skips `recordGameStats` / `assistHandlers.gameFinished`); stats need a codec version and a record shape first.
- Only sockets with the clientHello cap `getYourBid` ever see, join, watch or rejoin such a lobby or table (else `GYB_UNSUPPORTED`; the lists leave it out). Its wire is additive (`gyb` / `mode` keys only); the v2 snapshot keeps its frozen four-seat shape (padded), with `gyb` beside it on every carrier.

## Tournament lifecycle

- Lifecycle: `server/socket/tournamentHandlers.js` + `TournamentState` (details `docs/claude/server-tournaments.md`). `t.totalRounds` (1..5, default 4) is the host's lobby-phase pick: never size anything to 4 rounds.
- `startTournamentRound` re-checks `t.isLive(epoch)` (and that the id still resolves to `t`) after EVERY await and stops; a new await there needs the same check. A frozen (handed-off) tournament's tables are never aborted.
- Outside the cut phase `cancelTournament` does the whole in-memory teardown synchronously before its first await, in this order (clients rely on it): `deleteTournament` → `abortGame` per table → `tournamentCancelled` → room leave → lobbiesUpdated; then the scoped DB clears.
- A tournament game resolves exactly once (`handleTournamentGameEnd` deletes the mapping first); scores are recorded only while the game is still mapped, always through `game/tournamentScoring.recordTableScores`.
- Tournament partners (`game/tournamentPartners.js`, cost order in its header): the plan is public (`pairings`) and honoured at the draw; the draw decides only who deals first, never the partners (owner). Never stage draw cards to seat the plan; planning spends no RNG.
- Seating comes only from `GameState.drawPositions()` (`rules.seatPlannedTeams` when `game.drawTeams` is set); partners always sit opposite; `teamsAnnounced.team1` is positions 1 & 3. `drawTeams` / `drawTeamsWire` are derived, pre-deal only, never saved, reset at TEAMS_ANNOUNCED -> DEALING. Pairings rely on the upgrade gate (`MIN_IOS_BUILD` >= 41, cap `tournamentPairings`).
- Late arrivals (`socket/tournamentLateJoin.js`): somebody new joins until the rounds are over, each missed round gets a random middle score of that round (`game/missedRoundScore.js`; a member who sits out gets its lowest), and a bot's seat is taken over at once; a member who missed the start gets one only by asking, never by reconnecting. A seat taken from a bot keeps `fromBot`: ask `assistState.nativeBotSeat`, not `controller === 'bot'`, whether a game is a bot game.
- Cut for a buck: pure engine `game/cutForABuck.js`, orchestration `socket/cutForABuck.js` (lifecycle in its header). `tournamentHandlers.finishTournament` is the only completion; call `recordTournament` through `module.exports`. Every cut step re-checks registered, same epoch, not frozen, phase 'cut'. Never put a pending card on the wire (`testUtils/cutGuard.js`). Pass `cutCap` to every per-socket `getClientState` (a socket without the cap sees phase 'round_active').
- Tournament scoring (owner): only through `game/tournamentScoring.js` (rules in its header); a member who left an aborted table scores at most 0.
- Tournament liveness (`socket/tournamentLiveness.js`): every readiness, membership, host or phase change must call `refreshHostIdle`.
- Server notices in tournament chat go out only as `tournamentMessage` built by `systemLine` (username 'System', `system: true`, `type: 'system'`); a player's line never carries either flag.

## Where to read

The `docs/claude/server-*.md` files below never load on their own: open the one whose topic matches the code you touch. To find the section for an identifier: `grep -n <identifier> docs/claude/server-*.md`.

| Topic | Read |
| --- | --- |
| Socket.IO options, safe timers | `docs/claude/server-engine.md`, Socket.IO server options and safe timers |
| GameState fields (HSI, game log, bid values) | `docs/claude/server-engine.md`, GameState fields |
| Game phase FSM (applyBid / applyPlay, hand-end log lines) | `docs/claude/server-engine.md`, Game phase FSM |
| Restore writers and codecs | `docs/claude/server-engine.md`, Restore writers and codecs |
| Live persist store hooks | `docs/claude/server-engine.md`, Live persist store: hooks for game code |
| Restored tables and the self-fence | `docs/claude/server-engine.md`, Restored tables, the gate and the self-fence |
| Deploy-survival test kit | `docs/claude/server-engine.md`, Deploy-survival test kit |
| Pacing (resume holds, rate limits, manual check) | `docs/claude/server-engine.md`, Pacing |
| Progress watchdog | `docs/claude/server-engine.md`, Progress watchdog |
| Socket rooms, draw watchdog | `docs/claude/server-engine.md`, Socket rooms and draw watchdog |
| Bot players and personalities | `docs/claude/server-bots.md`, Bot players and personalities |
| Bidding model | `docs/claude/server-bots.md`, Bidding model |
| Play search | `docs/claude/server-bots.md`, Play search |
| Play-outs of the 12- and 13-card hands | `docs/claude/server-bots.md`, Play-outs |
| Decision traces | `docs/claude/server-bots.md`, Decision traces |
| Bot faults and fallbacks | `docs/claude/server-bots.md`, Bot faults and fallbacks |
| Table quips | `docs/claude/server-bots.md`, Table quips |
| Lazy-bot timers | `docs/claude/server-bots.md`, Lazy-bot timers |
| Scorecard | `docs/claude/server-records.md`, Scorecard |
| Game history | `docs/claude/server-records.md`, Game history |
| Skill rating | `docs/claude/server-records.md`, Skill rating |
| Game notes | `docs/claude/server-records.md`, Game notes |
| Badges: catalog and rules | `docs/claude/server-records.md`, Badges: catalog and rules |
| Badges: tracker and awards | `docs/claude/server-records.md`, Badges: tracker and awards |
| Graduate, Teacher's Pet, Contrarian, Faultless | `docs/claude/server-records.md`, Badges: Graduate, Teacher's Pet, Contrarian, Faultless |
| Life Raft | `docs/claude/server-records.md`, Life Raft |
| Table for One | `docs/claude/server-records.md`, Table for One |
| Badge backfill | `docs/claude/server-records.md`, Badge backfill |
| Badge art and older clients | `docs/claude/server-records.md`, Badge art and older clients |
| Seat records and transitions | `docs/claude/server-seats.md`, Seat records and transitions |
| playerGames, spectators, socket ownership | `docs/claude/server-seats.md`, playerGames, spectators and socket ownership |
| Chat commands /help, /tutorial | `docs/claude/server-seats.md`, Chat commands: /help and /tutorial |
| /leave, /lazy, /active (Leave alert) | `docs/claude/server-seats.md`, /leave, /lazy, /active |
| Draw-phase disconnect and reconnect | `docs/claude/server-seats.md`, Draw-phase disconnect and reconnect |
| Disconnect, grace and abort | `docs/claude/server-seats.md`, Disconnect, grace and abort |
| Turn timeout / AFK, idle tournament seat | `docs/claude/server-seats.md`, Turn timeout / AFK |
| Crediting a seat's owner | `docs/claude/server-seats.md`, Crediting a seat's owner |
| Bid clock | `docs/claude/server-seats.md`, Bid clock |
| Restored seats (grace with nobody here) | `docs/claude/server-seats.md`, Restored seats |
| Rejoin as a lazy or resigned owner | `docs/claude/server-seats.md`, Rejoin as a lazy or resigned owner, and /active |
| Lobby seats: takeover, reload grace | `docs/claude/server-lobbies.md`, Lobby seats: one per username and reload grace |
| One membership per socket | `docs/claude/server-lobbies.md`, One membership per socket |
| Lobby start | `docs/claude/server-lobbies.md`, Lobby start |
| Family lobbies (up to 8) | `docs/claude/server-lobbies.md`, Family lobbies (up to 8) |
| Play again | `docs/claude/server-lobbies.md`, Play again |
| Play again for pure spectators | `docs/claude/server-lobbies.md`, Play again for pure spectators |
| Rotate partners | `docs/claude/server-lobbies.md`, Rotate partners |
| Private lobbies | `docs/claude/server-lobbies.md`, Private lobbies |
| Renaming a lobby, the online list | `docs/claude/server-lobbies.md`, Renaming a lobby and the online list |
| Round count | `docs/claude/server-tournaments.md`, Round count |
| Renaming a tournament | `docs/claude/server-tournaments.md`, Renaming a tournament |
| Start generation and the round start | `docs/claude/server-tournaments.md`, Start generation and the round start |
| Cancel | `docs/claude/server-tournaments.md`, Cancel |
| Game end, abort and leaving | `docs/claude/server-tournaments.md`, Game end, abort and leaving |
| Late arrivals (joining a running tournament) | `docs/claude/server-tournaments.md`, Late arrivals |
| Tournament partners | `docs/claude/server-tournaments.md`, Tournament partners |
| Cut for a buck | `docs/claude/server-tournaments.md`, Cut for a buck |
| Tournament scoring | `docs/claude/server-tournaments.md`, Tournament scoring |
| Tournament liveness | `docs/claude/server-tournaments.md`, Tournament liveness |
| Tournament server notices | `docs/claude/server-tournaments.md`, Tournament server notices |
| Tournament voice, deploy survival | `docs/claude/server-tournaments.md`, Voice and deploy survival (pointers) |
| Game notifications (push) | `docs/claude/server-push.md` |
| The widget: `POST /api/widget/games`, `widgetDevices`, the nudge (`push/widgetPush.js`, called first in `emitLobbiesUpdated`) | `docs/claude/server-widget.md` |
| Get Your Bid: the mode and its rules (three seats, exact-bid scoring, the Forbidden Bid, all zeros played) | `docs/claude/server-gyb.md`, The mode and its rules |
| Get Your Bid: one engine, one flag | `docs/claude/server-gyb.md`, One engine, one flag |
| Get Your Bid: rules functions and state | `docs/claude/server-gyb.md`, Rules functions and state |
| Get Your Bid: not saved, not recorded | `docs/claude/server-gyb.md`, Not saved, not recorded |
| Get Your Bid: bots | `docs/claude/server-gyb.md`, Bots |
| Get Your Bid: the client cap and the lists | `docs/claude/server-gyb.md`, The client cap and the lists |
| Get Your Bid: wire | `docs/claude/server-gyb.md`, Wire |
| Get Your Bid: /help and the tutorial | `docs/claude/server-gyb.md`, /help and the tutorial |
| Get Your Bid: tests | `docs/claude/server-gyb.md`, Tests |
