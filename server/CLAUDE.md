# Server: game engine, seats and table lifecycle

Loads automatically when Claude reads a file under `server/`; the root `CLAUDE.md` "Where to read" table lists every other area. `server/admin/` and `server/demo/` have their own CLAUDE.md files, which load on top of this one.

## Keeping this file current

- This file holds only what is true today and what every session needs before touching server code. Detail (identifiers, event names, constants, timers, file and function names, tests, how a feature works step by step) lives in the `docs/claude/server-*.md` files listed in "Where to read" at the end.
- Do not append per-PR notes, history, owner quotes, test-run logs or build-by-build notes here or in those docs: a PR's reasoning and verification go in its PR body.
- When behavior changes, edit the statement that describes it, in present tense; a new fact goes under its topic, not at the end.
- CI fails if this file passes 45,000 bytes (`scripts/check-claude-md-size.js`).

## Other server docs

| Topic | File |
| --- | --- |
| Sessions, socket identity, usernames, passwords, sign-in throttle | `docs/claude/server-accounts.md` |
| Deploys, live game persistence (modes, adoption, resolve), DB, indexes, caches, soft limits, Express pages, avatars | `docs/claude/server-infra.md` |
| Spectators, spectator chat, the over-the-shoulder view (`server/socket/shoulderView.js`) | `docs/claude/spectators.md` |
| Voice signaling and TURN | `docs/claude/voice.md` |
| /help and /tutorial (`server/game/assist`, `server/socket/assistHandlers.js`) | `docs/claude/assist.md` |
| Merged accounts, admin panel, reset links, account deletion | `server/admin/CLAUDE.md` |
| Ambient bot activity | `server/demo/CLAUDE.md` |
| Socket contract, snapshot v2, `seq`, upgrade gate | `contract/CLAUDE.md` |

## Key Architecture Patterns

- `GameManager` (singleton): main room, lobbies, live games, tournaments. `GameState`: one game. `rules.js`: pure game logic. Socket handlers are wrapped with validation, rate limiting and error handling; Socket.IO options (cors, `connectTimeout` 10 s) in `server/socket/serverOptions.js`.
- Never a bare `setTimeout` / `setInterval`: a throw is an uncaughtException, exit 1, every game dropped. Use `utils/safeTimer.js` `safeTimeout(fn, ms, label)` / `safeInterval`, or `game.setTimer`; `safeTimer.test.js` fails on a new bare timer.

## Key Data Structures

**Card:**
```javascript
{ suit: 'spades'|'hearts'|'diamonds'|'clubs'|'joker', rank: '2'-'A'|'HI'|'LO' }
```

- GameState fields (`seats`, `players` / `positions`, `entrants`, `hands`, `bids`, `stage`, `bidClock`, `hsiValues`, `gameLog`): `docs/claude/server-engine.md`, GameState fields.
- `players` / `positions` are a derived index of `seats`, written only by the seat transitions.
- HSI: a seat owner receives only its own position's value (spectators none); `server/testUtils/hsiGuard.js` fails any test that leaks another seat's.
- A log line's chat sender `from` is internal, never on the wire. Code that checks senders against `users` must skip bot personas (`🤖 ` prefix, `isBotName`).
- Bids: `rules.BID_VALUES` is the one list. A number never exceeds the hand size ('13' only on the 13-card hand); each bore level needs the one below on the table and is bid at most once per deal (owner).

## Game phase FSM

- `game.stage` changes only through `game.transition(F, T)` (call sites: `if (!game.transition(F, T)) return;`), `tryTransition` and `terminate`. Never write `game.phase` / `game.bidding` (read-only projections); gate on `game.stage` (`acceptsTurnInput()`, `actionTypeForTurn()`, `isPreSeating()`), never on flags.
- Waits: `if (!(await game.pause(ms))) return;`; timers: `game.setTimer(key, ms, fn)`; bot actions: `BotController._arm`. A new timer path outside these escapes the epoch cancel and the self-fence.
- Abort only through `gameLifecycle.abortGame(io, game, reason)`; start the draw only through `gameLifecycle.beginDraw`; `recordDraw` is the only writer of draw state; `gameEnd` goes out before stats are persisted.
- `GameState.restoreFrom` / `restoreSeats` are called only from `persist/gameCodec.js` `hydrate`, on a fresh GameState.
- Codec field guard: every field of GameState, seat records, BotPlayer and TournamentState is listed in its codec's `SAVED` or `DERIVED` (`gameCodec.js`, `tournamentCodec.js`). Changing `SAVED` or its shape bumps `CODEC_V` / `TOURNAMENT_CODEC_V`, keeps the old version in `READ_VERSIONS` and re-pins `gameCodec.fieldGuard.test.js`.
- Live persist rules: a saved change must pass a hook in the same synchronous run (`nextSeq`, `_afterSeat`, `_applyTransition`, `addLogEntry`; a TournamentState field written directly calls `t._changed?.()`; a log line edited in place calls `liveStore.markFullLog(game)`). Hooks are passive: never draw `Math.random`, emit, throw or await. Game code never awaits the store except the terminal claim. Persist code never logs a doc, a hand or chat.
- While `restoreGame.isGated(game)` nothing runs by itself (no bot action, AFK, stall watchdog or bid clock). `game.freeze()` is the one-way handoff stop; `suspend()` / `unsuspend(io)` the reversible self-fence.

## Pacing

- `server/game/pacing.js` is the only home of presentation delays and bot think ranges (safety timers such as grace, abandon and the progress watchdog are not pacing). Read `pacing(game).X` at call time, never destructure: tests and the ambient / SOLO overlays swap the values. Profiles via `BAB_PACING`: `standard` (default), `legacy` (rollback knob), `fast` (dev only), `zero` (tests only).
- Every non-zero profile meets `SHIPPED_IOS_FLOORS`; standard and legacy also meet `IOS_1_0_FLOORS`, because `UPGRADE_GATE=off` lets iOS 1.0.0 play (`pacing.test.js` enforces both). The SOLO overlay (exactly one human, standard only) is below the 1.0 floors, so it is off while `UPGRADE_GATE=off`. After a retune, rerun the pacingBudget report and repin it (`docs/claude/server-engine.md`, Pacing).
- A bot's think range may depend on public state only: never a quicker range for "one legal card" (it leaks a void). One `Math.random()` per bot action.
- Inside a trick or hand hold (`game.scheduleResume`) every bid / play is rejected `not_your_turn`, never queued. The wire carries a relative `resumeInMs`, never an absolute time.
- Before merging a pacing change (owner): play one hand of the App Store build against staging and check the gaps (`docs/claude/server-engine.md`, Manual pacing check).

## Bots

- Every bid and play, human or bot, goes through `GameState.applyBid` / `applyPlay` (a bot card is `checkPlay`ed first, so a bot's hand never reorders). A refused or throwing bot logs `gameLogger.error` and falls back to `rules.safeBid` / `rules.firstLegalCard`; never drop it silently.
- Bot decisions are reproducible: the play search is seeded from the position with a node budget, never a clock or `Math.random`; quip rolls use `botController.chatRoll`, never `Math.random`, so seeded runs keep their RNG stream. Decision `trace` arguments are for /help only: bots never pass one and decide identically with one (`decisionTrace.test.js`).
- Benchmark strategy changes with `npm run sim` against `sim/legacyStrategy.js`. Any bot-decision change (strategy, `playSearch.js`, `bidModel.js`) re-records the wire golden (`UPDATE_WIRE_GOLDEN=1`) and the iOS fixtures (`npm run ios:fixtures`). `bot/bidModel.js` is GENERATED: refit it after any bidding or card-play change (`sim/README.md`).
- Every bot timer (lazy, resign and draw-leaver bots included) goes through `BotController.scheduleBotAction` / `sendBotChat`, keyed `${gameId}:${botSocketId}:...`, so `cancelBotActions` (`/active`) and `cleanupGame` clear it.
- A bot turn or a server-only stage must move on by itself: the progress watchdog (`server/socket/progressWatchdog.js`) retries, then aborts. A human turn never arms it (the AFK watchdog owns slow humans).
- `rules.handFaults` is the one source of faults (fault lines, `setsCaused`, scorecard, badges); a set bore is always at fault (owner).

## Scorecard

- `game.scorecard` rows are built only in `server/game/scorecard.js`, at hand end, from the values the hand was scored with (`scoreClassicHand` / `scoreGybHand`); an all-zero redeal adds no row.

## Game history

- Game history (`server/game/playHistory.js`, pure; `server/socket/historyHandlers.js`): `game.playHistory` is written beside writes the game codec already saves (`GameState.applyBid` / `applyPlay`, the all-zero redeal in `gameHandlers.handlePostBid`, `resumeTrick`, `scoreClassicHand`) and is saved by the codec; a new move path must note it too. A record gets `gameRecords.plays` (`recordPlays`) only for a finished base game of four seats with no native `bot` seat (a lazy / resign bot finishing a seat and /help still count, so `withBots` is not the test) and only when every scorecard hand is whole: a history is whole or absent.
- Records are by seat position, never by name (names come from `statsDeltas.names`), so a rename, merge or deletion rewrites nothing. `getGameHistory` / `getGameDetail` answer participants only: anyone else gets 'Game not found', exactly as a missing id (owner).
- Game notes (`server/socket/gameNotes.js`; web only, cap `gameNotes`): only a record with `plays` takes notes; stored on the record by seat position (`gameRecords.notes [{p, t, at}]`), never by name; `announce` runs only on a fresh record insert, never a replay; text is `filterProfanity`'d like chat; every read (live and `getGameDetail`) goes through `notesWire`, which leaves out the authors that socket blocked. Not in the game codec (written after the game is over).

## Badges

- Earned-only (owner): a badge a player has not earned is never shown or named; the catalog (`server/game/badges.js`, pure) never goes on the wire, only `publicBadge` entries of earned ones, and only to sockets with the cap `badges`.
- Bot games never count, by the leaderboard's rule and no stricter (the seat's stats go to the human bucket; a lazy-bot game is a human game). The only exceptions: Graduate (`ANY_BUCKET_BADGES`) and Table for One's lifetime count (`anyBucket` in `LIFETIME_COUNTS`). Get Your Bid earns nothing.
- Skill badges count only moves the seat's HUMAN made (owner): `GameState.applyBid` / `applyPlay` mark every bid and card human or not (`badges.noteBid` / `notePlay`); a lazy, AFK, idle-replaced or resign bot's move, or the bid clock's timeout bid (`auto`), earns its owner nothing. Result badges (score-based) stay the team's.
- `game.badgeTrack` is saved by the game codec and records only "it happened": a missing tracker or field must under-award, never award wrongly (a new field defaults so a doc without it earns nothing). Its insides need no codec re-pin (the field guard hashes the key list).
- Awards (`server/socket/badgeAwards.js`) are idempotent: each badge is its own guarded `$push` (`'badges.id': {$ne: id}`) and lifetime counts (`users.badgeProgress`, never sent to a client) `$inc` in the same guarded stats write, so every path that applies a record (live end, pending-stats resume, ENDED tombstone) may run it again. `awardAndNotify` runs BEFORE `statsPending` is cleared, all reads and writes through `withRetry`; a player whose award did not fully go through keeps the pending entry. Account merge carries badges and all `LIFETIME_COUNTS`.
- Adding a badge: an entry in `BADGES`, its rule in `gameBadges` or `lifetimeBadges`, its emblem in `scripts/build-badges.py` (`badges.test.js` holds ids and art files, Android WebP included, to each other). Life Raft and Table for One details: `docs/claude/server-records.md`.

## Socket rooms and draw watchdog

- Players join the socket room `game:{gameId}`; tournaments use `tournament:{tournamentId}`.
- DRAWING always ends within ~30 s: `draw:watchdog` (`seatLifecycle.startDrawWatchdog`) auto-draws stragglers; disconnected / left entrants are auto-drawn at once.

## Seats and presence

- Seats: `server/game/SeatState.js` (`GameState.seats`), orchestration in `server/socket/seatLifecycle.js`. One record per position: `controller` human | lazyBot | resignBot | bot, plus `presence`. Seats change only through the GameState `seat*` transitions, checked against SeatState's edge table (illegal -> 'seat-illegal'); `gone` is absorbing; `forceSeat` is test-only. seatLifecycle runs transition -> playerGames/room -> emits -> `maybeAbort`; handlers only dispatch.
- A bot-controlled seat plays through its own `bot:` socket; the owner's socket (`ownerSocketId`, set exactly while connected) is separate and can never bid/play over it.
- `playerGames` maps exactly: connected entrants (before seating), each seat's `ownerSocketId`, each bot seat's bot socket; never a dead or stale socket. Pure spectators live only in `gameManager.spectatorGames` / `game.spectators`; a mapped socket is never a pure spectator, and a socket leaves spectating before it becomes a seat owner. The newest socket owns a seat.
- `chatMessage` resolves the sender's role (owner / entrant / spectator) first: only the owner socket may `/active`, `/lazy`, `/leave` a seat (sole exception: `reclaimSeat` of an `away` seat). `/help`, `?help` and `/tutorial` go to `assistHandlers` for every role and are never chat; /help never touches a timer.
- Leave is the chat command `/leave` (both clients' Leave buttons send it): at a human seat it is /lazy + leave for good (seat `gone`, rejoin gets `rejoinFailed`). What Leave says must follow `maybeAbort`: change iOS `LeaveOutcome.swift`, web `GameLog.js` and README's `/leave` row together.
- `seatLifecycle.maybeAbort` is the only presence-driven abort; native-bot / ambient tables are never presence-aborted. With no owner connected: a casual table whose owners are all returnable and include a human seat (grace / resignable) waits 15 min (`SOLO_ABANDON_MS`, owner); otherwise (a `gone` owner, all owners bot-played, any tournament table) 60 s.
- AFK (`seatLifecycle.armAfk`, 90 s): a connected human who neither bids nor plays goes lazy as with /lazy. Never in a solo casual game (`afkExempt`). At a tournament table with another owner connected there is no automatic takeover (owner): the others are offered the idle seat. Neither /lazy-then-/active nor dropping buys a fresh clock.
- Bid clock (`server/socket/bidClock.js`, owner): every game, a human bid turn gets 10 s then a 30 s clock, then the server bids 0. Presence is ignored; bots never arm it and it draws no RNG. Suites that idle a human bid turn past 10 s run with `BID_CLOCK=off`.
- Lazy, AFK, replaced, resigned and /leave'd seats credit their owner (`getOriginalPlayer`, `gameHandlers.seatName`): scores, records and stats name the owner, never a team number; a native bot seat keeps its persona. `pickBotPersonality` never reuses a name at the table.
- After a restore nobody is connected: human seats come back in grace keyed `restored:<gameId>:<pos>` (never on the wire).

## Lobby seats

- One lobby seat per username (`GameManager.findStaleLobbySeat` / `takeOverLobbySeat` / `evictStaleLobbySeat`): a new socket's `joinLobby` takes the old socket's seat over in place (a half-open old socket can live ~45 s). Joining or creating another lobby or a tournament gives the old seat up as a leave.
- A transport disconnect holds a human seat for `GameManager.LOBBY_SEAT_GRACE_MS` (30 s; `suspendLobbySeat` / `expireLobbySeat`). Grace timers live in `gameManager.lobbyGrace`, never on wire objects. Sign-out / account switch leaves at once (`handleDisconnect(..., {lobbyGrace: false})`). A held seat is never ready, so it keeps the lobby waiting.
- One membership per socket (`GameManager.activityOf`: lobby seat, game seat, or incomplete tournament; spectating is not one): every create / join / rejoin / owner-spectate path refuses a socket that belongs elsewhere, and one user never holds a lobby seat and a tournament seat (`giveUpStaleTournament`, `evictStaleLobbySeat`).
- Lobby start has ONE tail, `lobbyHandlers.startLobbyIfAllReady` (`playerReady`, `addBot` via `readyBotsIfHumansReady`, family tables via `readyTableBotsIfFull` / `tableBotsReadied`). `removeBot` unreadies only bots; a human leaving resets every ready flag except in a capacity-8 lobby or for a play-again hold.
- Family lobbies (up to 8) only while every human member sent the clientHello cap `casualSpectators` (`GameManager.lobbyCapacity`: 8, else 4; bots count). The wire without the cap must stay byte-identical (`wireGolden.test.js`): `players` / `reconnecting` are always the first 4 (frozen maxItems 4), the main-room list keeps `playerCount <= 4`, and every extra lobby key (`members`, `host`, `settings`, `capacity`, `onResults`, `rotatePartners`, `private`, `renamedTo`) goes only into a capable socket's copy via `GameManager.lobbyWire` / `lobbyExtrasWire` / `getAllLobbies({wide})`. A new optional key never reuses a required key's name (the additive-only guard refuses it).
- A lobby of 4 or fewer starts exactly as before (same checks, entrant order, events). The table is `GameManager.lobbyTable`; members off it become spectators of the game.
- `settings` is always `{spectatorsCanTalk: true}`; `setSpectatorsCanTalk` is ignored and never answered with an error (owner).
- Play again (`server/socket/playAgain.js`; caps `playAgain` + `casualSpectators`): `startGameFromLobby` records `game.lobbyOrigin` (never on the wire; never for tournament tables or the demo). At gameEnd `playAgain.plan` must read seats, spectators and voice BEFORE `gameManager.endGame` (its `_retire` clears them) and `playAgain.open` runs right after, before the first await. Never for an aborted game or `PLAY_AGAIN=off`.
- Play-again holds are socketless rows (`away:<uuid>`, never `bot:`), so `handleDisconnect` never reaches them: sign-out must call `playAgain.releaseUser`.
- Every lobby c2s act (Ready, chat, bots, options, rename, "Don't wait", re-entry) settles a play-again member (`playAgain.settle`); a reply that carries no lobby list calls `playAgain.announceSettled`. New lobby handlers must do the same.
- Lobbies are never saved; a lobby-born game saves `lobbyOrigin` (incl. `rotation` and `privacy`) through the game codec, so a lobby-option change that must survive a deploy goes in `lobbyOrigin` and the codec's SAVED list (`gameCodec.fieldGuard.test.js`).
- Rotate partners never rigs the draw's cards (owner): it plans the teams and the draw only picks the dealer. It runs only when every human at the table has the cap `tournamentPairings`; a host whose live socket lacks `rotatePartners` turns it off (`lobbyRotation.settleHost`).
- Private lobbies (web only): the password is never logged; passwords are unique among live private lobbies and the games they started (owner). A private lobby / its game is in no list and is 'Lobby not found' / 'Game not found' by id unless `lobbyPrivacy.mayWatch` or a re-entry path.

## Get Your Bid

- Get Your Bid (`server/game/gameMode.js`; rules `docs/RULES.md` "Get Your Bid"; details `docs/claude/server-gyb.md`): a lobby-only second mode (the web; iOS from 1.2.7 (41)), never a tournament table. One engine, one flag: `lobby.mode` 'gyb' becomes `game.mode`, fixed for the game's life. Code that counts seats uses `game.seatCount` (3 | 4), never a literal 4; seat 4 never exists there (`seats[4]` null). The team fields keep their classic shape and carry no meaning; per-seat state is `game.gyb` and `game.handTricks`.
- No rainbow bonus, HSI, /help, tutorial or stats in Get Your Bid: ask the owner before adding one. Never saved (`gameCodec.refusal` 'mode') or recorded (`finishGame` skips `recordGameStats` / `assistHandlers.gameFinished`); stats need a codec version and a record shape first.
- Only sockets with the clientHello cap `getYourBid` ever see, join, watch or rejoin such a lobby or table (else `GYB_UNSUPPORTED`; the lists leave it out). Its wire is additive (`gyb` / `mode` keys only); the v2 snapshot keeps its frozen four-seat shape (padded), with `gyb` beside it on every carrier.

## Tournament lifecycle

- Lifecycle: `server/socket/tournamentHandlers.js` + `TournamentState` (details `docs/claude/server-tournaments.md`). `t.totalRounds` (1..5, default 4) is the host's lobby-phase pick: never size anything to 4 rounds.
- `startTournamentRound` re-checks `t.isLive(epoch)` (and that the id still resolves to `t`) after EVERY await and stops; a new await there needs the same check. A frozen (handed-off) tournament's tables are never aborted.
- Outside the cut phase `cancelTournament` does the whole in-memory teardown synchronously before its first await, in this order (clients rely on it): `deleteTournament` → `abortGame` per table → `tournamentCancelled` → room leave → lobbiesUpdated; then the scoped DB clears.
- A tournament game resolves exactly once (`handleTournamentGameEnd` deletes the mapping first); scores are recorded only while the game is still mapped, always through `game/tournamentScoring.recordTableScores`.
- Tournament partners (`game/tournamentPartners.js`): `startTournamentRound` plans each round with `planRoundTables(usernames, t.partnerHistory())`: first no member with the partner of the last round they played, then the fewest earlier partnerships; only human partners count. The plan is shown openly (`pairings` on every tournament event and `getClientState`) and honoured at the draw: the draw decides only who deals first, never the partners (owner). Every draw card is the one asked for: never stage cards to seat the plan, and the draw spends no RNG on planning.
- Seating comes only from `GameState.drawPositions()` (`rules.seatPlannedTeams` when `game.drawTeams` is set); partners always sit opposite; `teamsAnnounced.team1` is positions 1 & 3. `drawTeams` / `drawTeamsWire` are derived, pre-deal only, never saved, reset at TEAMS_ANNOUNCED -> DEALING. Pairings rely on the upgrade gate (`MIN_IOS_BUILD` >= 41, cap `tournamentPairings`).
- Cut for a buck: engine `game/cutForABuck.js` is pure (no io / timers / Mongo); orchestration `socket/cutForABuck.js`. It starts only from `cutForABuck.maybeStart`, called first in `broadcastRoundOutcome` (kill switch env `CUT_FOR_A_BUCK`). `tournamentHandlers.finishTournament` is the only completion (tournamentComplete once, the record once); call `recordTournament` through `module.exports`. Every cut step runs only while the tournament is registered, same epoch, not frozen and still phase 'cut'. Never put a pending card on the wire (Jest's `testUtils/cutGuard.js` fails such a test). Sockets without the `cutForABuck` cap see phase 'round_active' and no `cut`: pass `cutCap` to every per-socket `getClientState`.
- Tournament scoring (owner; `game/tournamentScoring.js`): a finished table scores each member their team's final score; an aborted table the running score, except a member who LEFT scores `min(running, 0)`; before seating 0; a member with no score at `completeRound` scores the round's lowest (`missed: true`). Former members get a row but are never winners (`getWinners` takes members only).
- Tournament liveness (`socket/tournamentLiveness.js`): ready-deadline and host-idle timers live on the tournament (`t.setTimer`), are cleared by every `beginStart` and by `retire`, and re-check their condition when they fire; never during a round. Every readiness, membership, host or phase change must call `refreshHostIdle`.
- Server notices in tournament chat go out only as `tournamentMessage` built by `systemLine` (username 'System', `system: true`, `type: 'system'`); a player's line never carries either flag.

## Where to read

The `docs/claude/server-*.md` files below never load on their own: open the one whose hook matches the code you touch.

| Topic | Read | Hook |
| --- | --- | --- |
| Socket.IO options, safe timers | `docs/claude/server-engine.md`, Socket.IO server options and safe timers | `serverOptions.js` `socketServerOptions`, `CONNECT_TIMEOUT_MS`, `connectTimeout.test.js`, `safeTimeout` / `safeInterval` |
| GameState fields (HSI, game log, bid values) | `docs/claude/server-engine.md`, GameState fields | `seats`, `players` / `positions`, `entrants`, `stage`, `hsiValues` (`hsi.js`, `addHSI`), `gameLog` / `logTotal`, chat `from`, `hideChatFrom`, `renameChatSender`, `BID_VALUES`, `isValidBid`, `findHighestBidder` |
| Game phase FSM (applyBid / applyPlay, hand-end log lines) | `docs/claude/server-engine.md`, Game phase FSM | `transition` / `tryTransition` / `terminate`, timer keys, `abortGame`, `beginDraw`, `fsmGuard.js`, `BAB_FSM_CHECK`, `checkPlay`, `actionRejected` reasons, `scoreClassicHand` lines, fault lines (`gameLogEntry.fault`) |
| Restore writers and codecs | `docs/claude/server-engine.md`, Restore writers and codecs | `restoreFrom`, `restoreSeats`, `hydrate` / `serialize` / `serializeEnded`, `freeze`, `markTainted`, `SAVED` / `DERIVED`, `CODEC_V`, `READ_VERSIONS`, `casualVoice`, `restoreKit.js` |
| Live persist store hooks | `docs/claude/server-engine.md`, Live persist store: hooks for game code | `liveStore.js`, `persist/hooks.js`, `nextSeq`, `_afterSeat`, `_changed`, `markFullLog`, `passiveHooks.test.js`, `claimable`, `beforeRun` |
| Restored tables and the self-fence | `docs/claude/server-engine.md`, Restored tables, the gate and the self-fence | `restoreGame.adoptGame`, `isGated`, `waitingFor`, `openGateIfReady`, `kick`, `restoreAbandon`, `suspend` / `unsuspend`, `abortOnThaw`, `unsavedNotice` |
| Deploy-survival test kit | `docs/claude/server-engine.md`, Deploy-survival test kit | `persistHarness.js`, `killInstance`, `PROCESS_RESETS`, `_resetForTests`, `deployKit.js`, `CHAOS_RESTORE_SEEDS` |
| Pacing (resume holds, rate limits, manual check) | `docs/claude/server-engine.md`, Pacing | `BAB_PACING`, `SHIPPED_IOS_FLOORS`, `IOS_1_0_FLOORS`, `pacing.SOLO`, `AMBIENT_PREGAME`, `pacingBudget.test.js`, `game.hold`, `scheduleResume`, `resumeInMs`, `rateLimiter.js` |
| Progress watchdog | `docs/claude/server-engine.md`, Progress watchdog | `progressWatchdog.js`, timer `stall`, `STALL_MS`, `STALL_RETRY_MS`, `GAME_STALL_MS`, 'Game stalled' |
| Socket rooms, draw watchdog | `docs/claude/server-engine.md`, Socket rooms and draw watchdog | `game:{gameId}`, `DRAW_WATCHDOG_MS`, `draw:watchdog`, `autoDraw` |
| Bot players and personalities | `docs/claude/server-bots.md`, Bot players and personalities | `bot:` socket ids, `BotStrategy.js`, `personalities.js`, `buildCardView`, `PLAY_TUNING`, `cardMemory.js` |
| Bidding model | `docs/claude/server-bots.md`, Bidding model | `bidModel.js` (generated), `fitBidModel.js`, `UPDATE_WIRE_GOLDEN`, `kept-bots-s12.json` |
| Play search | `docs/claude/server-bots.md`, Play search | `playSearch.js`, `SEARCH`, `nodeBudget`, `replayCardMemory`, `noteSearchError` |
| Decision traces | `docs/claude/server-bots.md`, Decision traces | `trace.bid` paths, `selectLead` / `selectFollow` / `selectDiscard` `note`, `selectOptimalCard` opts, `decisionTrace.test.js` |
| Bot faults and fallbacks | `docs/claude/server-bots.md`, Bot faults and fallbacks | `safeBid`, `gybSafeBid`, `firstLegalCard`, `botController.fallbacks`, `botFaults.test.js` |
| Table quips | `docs/claude/server-bots.md`, Table quips | `sendBotChat`, "he sends a boy" (`SENT_A_BOY`), "not be stupid" (`NOT_BE_STUPID`), `chatRoll` / `playRoll` |
| Lazy-bot timers | `docs/claude/server-bots.md`, Lazy-bot timers | `scheduleBotAction` keys, `unregisterBot`, `cancelBotActions`, `botTiming.test.js` |
| Scorecard | `docs/claude/server-records.md`, Scorecard | `scorecard.js` (`classicRow`, `gybRow`), `scorecardRow`, `scorecardWire`, `normalizeScorecard`, `gameRecords.scorecard` |
| Game history | `docs/claude/server-records.md`, Game history | `playHistory.js` (`noteBid`, `noteTrick`, `recordPlays`, `decodePlays`), `getGameHistory`, `getGameDetail`, `HISTORY_PAGE` |
| Game notes | `docs/claude/server-records.md`, Game notes | `gameNotes.js`, `addGameNote`, `NOTE_WINDOW_MS`, `MAX_NOTES`, `notesWire`, `announce` |
| Badges: catalog and rules | `docs/claude/server-records.md`, Badges: catalog and rules | `BADGES` catalog order, `LIMITS`, `LIFETIME_COUNTS`, `seatLifetimeCounts`, skill rule (`byPos.hb` / `hp`), Chemistry (`gamesTogether`) |
| Badges: tracker and awards | `docs/claude/server-records.md`, Badges: tracker and awards | `badgeTrack` (`newTrack`, `normalizeTrack`), `noteBadgeHandKept`, `applyPendingStats`, `awardAndNotify`, `awardRecord`, `badgesAwarded`, `accountMerge.js` |
| Graduate, Teacher's Pet, Contrarian, Faultless | `docs/claude/server-records.md`, Badges: Graduate, Teacher's Pet, Contrarian, Faultless | `marks`, `mv`, `bot`, `untut`, `pet` / `contra`, `noteHelpSuggestion`, `ANY_BUCKET_BADGES` |
| Life Raft | `docs/claude/server-records.md`, Life Raft | `badges.carriedSeats`, `LIMITS.carriedHands`, `hh` / `cr`, `badgeLifeRaft.test.js` |
| Table for One | `docs/claude/server-records.md`, Table for One | `soloBotSeat`, `soloRecordName`, `soloGames`, `SILVER_BADGES` |
| Badge backfill | `docs/claude/server-records.md`, Badge backfill | `badgeBackfill.js` (`lifeRaftSeats`, `soloGames`), `scripts/backfill-badges.js --apply`, `$max` |
| Badge art and older clients | `docs/claude/server-records.md`, Badge art and older clients | `build-badges.py` (`--android-all`), `client/assets/badges/`, `BadgeArt.exists`, badge test list |
| Seat records and transitions | `docs/claude/server-seats.md`, Seat records and transitions | `SeatState.js` edge table, `controller` / `presence`, `ownerView`, `seat*` transitions, `_applySeatEdge` |
| playerGames, spectators, socket ownership | `docs/claude/server-seats.md`, playerGames, spectators and socket ownership | `spectatorGames`, `addSpectator`, `reclaimSeat`, `leaveSpectatingFor`, `announceEntrantVoice`, `offerPos` |
| Chat commands /help, /tutorial | `docs/claude/server-seats.md`, Chat commands: /help and /tutorial | `?help`, `tutorTick`, `autoStart`, `tutorHandEnd` |
| /leave, /lazy, /active (Leave alert) | `docs/claude/server-seats.md`, /leave, /lazy, /active | `seatLeft`, `leaveSeat`, `playerLazyMode`, `LeaveOutcome.swift`, `LeaveAlertFlow`, `LeaveAlertPresenter` |
| Draw-phase disconnect and reconnect | `docs/claude/server-seats.md`, Draw-phase disconnect and reconnect | `reconnectEntrant`, `reattachEntrant`, `seatRecovery.test.js` |
| Disconnect, grace and abort | `docs/claude/server-seats.md`, Disconnect, grace and abort | `RECONNECT_GRACE_MS`, `resignationAvailable`, `forceResign`, `replayPresenceTo`, `ABANDON_MS`, `SOLO_ABANDON_MS` |
| Turn timeout / AFK, idle tournament seat | `docs/claude/server-seats.md`, Turn timeout / AFK | `armAfk`, `AFK_TIMEOUT_MS`, `afkClock`, `AFK_RESUME_MIN_MS`, `offerIdle`, `replaceIdleSeat`, `withdrawIdleOffer` |
| Crediting a seat's owner | `docs/claude/server-seats.md`, Crediting a seat's owner | `getOriginalPlayer`, `seatName`, `teamPlayerData` |
| Bid clock | `docs/claude/server-seats.md`, Bid clock | `bidClock.js` (`onTurn`, `afterSuspend`), `BID_CLOCK_*`, `bidClockInfo`, strike rule `BID_TIMEOUT_AFK_STRIKES`, `bidclock.m4a` |
| Restored seats | `docs/claude/server-seats.md`, Restored seats | `restored:<gameId>:<pos>`, `restoreGame.waitingFor`, grace with nobody here |
| Rejoin as a lazy or resigned owner | `docs/claude/server-seats.md`, Rejoin as a lazy or resigned owner, and /active | `rejoinSuccess` `isLazy`, `/active` from the watch view, `restorePlayerState` |
| Lobby seats: takeover, reload grace | `docs/claude/server-lobbies.md`, Lobby seats: one per username and reload grace | `releaseStaleLobbySeat`, `reattachPlayerByUsername`, `lobbyGrace`, `reconnecting` |
| One membership per socket | `docs/claude/server-lobbies.md`, One membership per socket | `activityOf`, 'Already in a lobby', `membershipExclusive.test.js` |
| Lobby start | `docs/claude/server-lobbies.md`, Lobby start | `startLobbyIfAllReady`, `LOBBY_START_MS`, `readyBotsIfHumansReady` |
| Family lobbies (up to 8) | `docs/claude/server-lobbies.md`, Family lobbies (up to 8) | `casualSpectators`, `lobbyCapacity`, `lobbyWire`, `tableBots`, `_reassignHost` |
| Play again | `docs/claude/server-lobbies.md`, Play again | `playAgain.js` (`plan`, `open`, `settle`), `lobbyOrigin`, `lobbyReturn`, `away:` holds, `PLAY_AGAIN_HOLD_MS`, reservations, `releaseLobbyHold` |
| Play again for pure spectators | `docs/claude/server-lobbies.md`, Play again for pure spectators | `roomForSpectator`, `afterGame.leftOut`, `spectatorReturn`, `SPECTATOR_FULL_MESSAGE` |
| Rotate partners | `docs/claude/server-lobbies.md`, Rotate partners | `setRotatePartners`, `lobbyPartners.js`, `lobbyRotation.js`, `drawRotate`, `skippedLine` |
| Private lobbies | `docs/claude/server-lobbies.md`, Private lobbies | `lobbyPrivacy.js`, `setLobbyPrivate`, `joinPrivateLobby`, `mayWatch`, `privatePassword` |
| Renaming a lobby, the online list | `docs/claude/server-lobbies.md`, Renaming a lobby and the online list | `renameLobby`, `renamedTo`, `watchOnline`, `onlineWatch`, `onlineList` |
| Round count | `docs/claude/server-tournaments.md`, Round count | `setTournamentRounds`, `MIN_ROUNDS` / `MAX_ROUNDS` / `DEFAULT_ROUNDS`, `tournamentSettingsUpdated` |
| Renaming a tournament | `docs/claude/server-tournaments.md`, Renaming a tournament | `renameTournament`, `tournamentSettingsUpdated.name` |
| Start generation and the round start | `docs/claude/server-tournaments.md`, Start generation and the round start | `tournament.epoch`, `beginStart`, `retire`, `ROUND_ANNOUNCE_MS`, `TABLE_COUNTDOWN_MS` |
| Cancel | `docs/claude/server-tournaments.md`, Cancel | `cancelTournament` order, `tournamentCancelled`, `cutForABuck().cancel` |
| Game end, abort and leaving | `docs/claude/server-tournaments.md`, Game end, abort and leaving | `handleTournamentGameEnd`, `handleAbortedTournamentGame`, `clearActiveGameForAll` |
| Tournament partners | `docs/claude/server-tournaments.md`, Tournament partners | `planRoundTables`, `NODE_BUDGET`, `pairings`, `createRoundTable`, `plannedTeamsWire`, `seatPlannedTeams`, `drawSeating.test.js` |
| Cut for a buck | `docs/claude/server-tournaments.md`, Cut for a buck | `CutEngine`, `maybeStart`, `finishTournament`, `CUT_DRAW_MS`, `CUT_AWAY_STRIKES`, `cutCap`, `afterRestore` |
| Tournament scoring | `docs/claude/server-tournaments.md`, Tournament scoring | `recordTableScores`, `scoreMissedRound`, `roundDetails` |
| Tournament liveness | `docs/claude/server-tournaments.md`, Tournament liveness | `readyDeadline`, `hostIdle`, `transferCreator`, `startForIdleHost`, `handedOffThisWait` |
| Tournament server notices | `docs/claude/server-tournaments.md`, Tournament server notices | `systemLine`, `tournamentChatLine` |
| Tournament voice, deploy survival | `docs/claude/server-tournaments.md`, Voice and deploy survival (pointers) | `tournamentVoice.js`, `restoreTournament.js` |
| Get Your Bid: the mode and its rules | `docs/claude/server-gyb.md`, The mode and its rules | three seats, exact-bid scoring, the Forbidden Bid, all zeros played |
| Get Your Bid: one engine, one flag | `docs/claude/server-gyb.md`, One engine, one flag | `gameMode.js` (`MODE`, `GYB_CAP`, `seatsOf`), `lobby.mode` → `game.mode`, `game.seatCount`, `isSolo` |
| Get Your Bid: rules functions and state | `docs/claude/server-gyb.md`, Rules functions and state | `gybHandScore`, `gybForbiddenBid`, `gybSafeBid`, `gybDrawPosition`, `game.gyb`, `scoreGybHand` |
| Get Your Bid: not saved, not recorded | `docs/claude/server-gyb.md`, Not saved, not recorded | `gameCodec.refusal` 'mode', `finishGame` skips |
| Get Your Bid: bots | `docs/claude/server-gyb.md`, Bots | `gybStrategy.js`, `isGyb(game)` routing |
| Get Your Bid: the client cap and the lists | `docs/claude/server-gyb.md`, The client cap and the lists | cap `getYourBid`, `listOpts`, `GYB_UNSUPPORTED`, `gybHidden`, `hasGybActivity` |
| Get Your Bid: wire | `docs/claude/server-gyb.md`, Wire | `gyb` / `mode` keys, `gybExtra`, `gybWire` |
| Get Your Bid: /help and the tutorial | `docs/claude/server-gyb.md`, /help and the tutorial | `gybRefused` |
| Get Your Bid: tests | `docs/claude/server-gyb.md`, Tests | `gybRules.test.js`, `getYourBid.test.js` |
