# BAB Online - Claude Context Document

This document helps Claude understand the project quickly in new sessions.
This root file is the index: per-area detail lives in the files listed under "Where to read" below.

## What is this?

BAB Online is a 4-player online multiplayer trick-taking card game ("Back Alley Bridge"). Players form 2 teams (positions 1&3 vs 2&4) and compete across 13 hands with varying card counts.

**See `docs/RULES.md` for complete game rules.**

## Tech Stack

- **Frontend (web)**: Phaser 3.55.2 (game engine), ES6 modules, Socket.IO client 4.8.1 (the server's version), Vite bundler; both libraries are bundled (`client/src/vendor.js`, `client/src/socket/createSocket.js`), no CDN scripts
- **iOS and macOS**: Native SwiftUI app for iOS and macOS in `iOSClient/` (SpriteKit game scene, Socket.IO-Client-Swift, WebRTC voice) — NOT a webview; it mirrors the web client's socket contract
- **Android**: native Kotlin/Compose app in `androidClient/` (CI `android` job; release notes `androidClient/RELEASE.md`)
- **Backend**: Node.js 26 (`engines`; `server/__tests__/nodeVersion.test.js` keeps `.nvmrc`, CI and `Dockerfile.local` in step), Express, Socket.IO
- **Database**: MongoDB (native driver, no ORM); collections are assigned in `server/database.js` `connectDB`: `users`, `gameRecords`, `reports`, `passwordResets`, `adminAudit`, `tournamentRecords`, `pushDevices`, `widgetDevices`, plus `liveGames` / `liveTournaments` / `serverInstances` (deploy survival)
- **Testing**: Jest (server), Vitest (client)
- **Deployment**: Railway deploys main after CI passes; settings as code in `.railway/railway.ts` (applied by hand, `railway config plan` / `apply`). Details: `docs/claude/server-infra.md` (CI, Deploys)

## Directory Structure

Only the pointers that are hard to find:

```
bab-online/
├── client/
│   ├── src/
│   │   ├── entry.js           # Page entry: phone gate (boot/), then import('./main.js'), the app
│   │   └── rules/             # Card legality, bids.js bid totals (a bore = the hand, capped at it; mirror the server)
│   └── assets/                # Avatars, badges, icons, fonts, bid/rainbow sprites, sounds/ (npm run build:sounds; cards are drawn in src/phaser/cards/)
├── server/
│   ├── game/
│   │   ├── Deck.js            # Fisher-Yates shuffle (crypto.randomInt; a replaced Math.random, i.e. a seeded run, keeps its stream)
│   │   ├── SeatState.js       # Seat controller/presence edge table + invariants
│   │   ├── pacing.js          # EVERY presentation delay + bot think range (profiles, solo overlay, shipped-iOS floors)
│   │   └── persist/           # Live game persistence (deploy survival)
│   ├── socket/
│   │   ├── seatLifecycle.js   # Seat changes: disconnect, rejoin, lazy/active, resign, leave, abort
│   │   ├── adminHandlers.js   # Admin panel API (adminRequest/adminResponse), DB-checked per request
│   │   └── upgradeGate.js     # Update screen for old iOS/Android builds (contract/CLAUDE.md, Upgrade gate)
│   ├── testUtils/memoryDb.js  # In-memory Mongo collection fake for Jest (no mongod needed; a duplicate _id or unique key rejects with E11000: createMemoryDb has the server's unique users.username and gameRecords.gameId; updateOne upserts)
│   └── utils/                 # safeTimer.js (a throwing callback is logged, never a crash), clientIp.js (behind Railway's edge), shutdown.js (exit 0 on SIGTERM, 1 on a crash)
├── scripts/                    # Owner-run CLIs against production (merge-accounts, set-password, set-admin, backup-db / restore-db, backfill-badges: read-only without --apply); build-* asset generators; ci-* and check-* CI helpers
├── contract/                   # Socket contract: schema source, generator, v1 + per-iOS-build baselines, v2 fixtures (dev/test only)
├── iOSClient/BABOnline.xcodeproj # THE project config (hand-maintained; no XcodeGen); BABOnline/ is a synchronized folder = the app target
├── androidClient/              # Native Android app
└── docs/
    ├── claude/                # Per-area Claude docs that never auto-load (see "Where to read")
    └── BACKLOG.md             # Known, deferred issues and small ideas (check before fixing a "new" nit)
```

## Game Flow (Socket Events)

1. **Auth**: `signIn`/`signUp` → `signInResponse` (includes `blockedUsers`; `deleteAccount` → `deleteAccountResponse` for in-app account deletion, refused mid-game, the name then held 30 days; `changePassword` → `changePasswordResponse`, other devices signed out); `restoreSession` resumes a saved per-device token without a password (a failure with `retryable: true` keeps the token: `docs/claude/server-accounts.md`)
2. **Lobby**: `createLobby` / `joinLobby` → `lobbyCreated` → `playerReadyUpdate` → `allPlayersReady`
3. **Draw**: `startDraw` → `draw` → `playerDrew` → `teamsAnnounced`
4. **Bidding**: `gameStart` → `updateTurn` → `playerBid` → `bidReceived` → `doneBidding` (if both teams bid 0 there is no `doneBidding`: the server sends a log entry, `destroyHands` and a fresh `gameStart` for the redeal). A human bid turn idle for 10 s gets the bid clock (`bidClock`, unsequenced; the table plays a 30 s tune) and at 40 s the server bids 0 for the seat ("<name> ran out of time."; `server/CLAUDE.md`, Bid clock)
5. **Play**: `updateTurn` → `playCard` → `cardPlayed` → `trickComplete` → `handComplete` (then, for a set team, one stored room `gameLogEntry` with `fault {position, bid, took}` per player short of their own bid: the red "Fault: <name> (bid N, took M)" lines; `docs/claude/server-engine.md`, Hand-end log lines)
6. **End**: `gameEnd` (payload always includes `tournamentId`, null for casual games)
7. **Resync (snapshot v2)**: `requestSnapshot {requestId?, customPics?, log?}` → `stateSnapshot {snapshot, requestId?}` or `{snapshot: null, reason: 'not_in_game'}` (any seat owner, entrant or spectator; custom pictures only with `customPics: true`; `snapshot.partial` lists what was left out and the client keeps it — `mergeSnapshot`; `seq` on room broadcasts tells a v2 client when it missed something)
8. **Over the shoulder** (clientHello cap `shoulderView`): a pure spectator's `watchHand {gameId, position | null}` → `stateSnapshot {snapshot, reason: 'watchHand'}` with `viewer.shoulder {position, hand, hsi}` (viewer.position stays null) or `watchHandRefused {reason}` (tournament tables as casual ones; an owner's other tab only its own seat); every deal's spectator `gameStart.shoulder`, the watched seat's hints as `assistHint {watched}`, `shoulder` on spectator entries (`docs/claude/spectators.md`, Over-the-shoulder view)

**Tournaments**: `createTournament`/`joinTournament` → `tournamentJoined` (the joiner) / `tournamentPlayerJoined` (the others) → ready-up (the host may pick 1 to 5 rounds first, default 4: `setTournamentRounds`) → `beginTournament` → rounds (`tournamentGameAssignment`, `tournamentGameComplete` / `tournamentRoundComplete`, `beginNextRound`) → Cut for a buck (cap `cutForABuck`) → `tournamentComplete` → its `tournamentRecords` entry. The host role passes on a leave or drop, and back when a host who dropped returns (`tournamentPlayerLeft.newCreator`; never a new-host toast or controls once complete: `client/src/reload/tournamentFinalHost.test.js`). Host hand-off, cancel, partners, scoring and liveness: `server/CLAUDE.md`, Tournament lifecycle; `docs/claude/server-tournaments.md`. An idle connected player at a tournament table is never taken over while another human is there (`docs/claude/server-seats.md`). Voice: one room for the tournament's lobby (cap `tournamentVoice`) and one per table, its watching members included (`server/voice/tableVoice.js`; an SFU room when every player's app has the cap `sfuTables`), never casual voice; with `VOICE_SFU=tournament` the lobby's is an SFU room (`VOICE_SFU_ROOM_MAX`, default 100; mesh cap 8), otherwise a mesh of up to `TOURNAMENT_VOICE_MAX` (20) with `tournamentVoiceStatus` for anyone waiting (`docs/claude/voice.md`, Tournament voice, Tournament table voice).

**/help and /tutorial**: a seat owner's `chatMessage '/help'` (or the exact line `?help`, for shipped iOS) on their turn gets the bid or card a Mary bot would choose, privately (`assistHint`, cap `assist`); 3 free a game, then the game is bot-assisted for that player (only a win goes to their `botStats`); unlimited, with no count shown, in a game with a native bot seat. `/tutorial` (toggle, or `on|off`) pushes the same answer on each own decision plus rule tips; turning it on also makes the game bot-assisted for that player; a new account's first game starts with it on (cap `tutorial`; never at tournament tables). `docs/claude/assist.md`.

**Get Your Bid**: a lobby-only second mode, three seats and no teams (`createLobby {mode: 'gyb'}`, cap `getYourBid`; never a tournament table, no stats): exactly your bid scores 10 + the bid (an exact 0 scores 5), anything else nothing; no bores. `server/CLAUDE.md`, Get Your Bid; `docs/claude/server-gyb.md`.

**Rotate partners**: a regular lobby host's option, off by default (`setRotatePartners {on}`): each game after the first gets the pairing played least recently, through an honest draw, only when every human at the table has the cap `tournamentPairings`; never in tournaments or Get Your Bid. `server/CLAUDE.md`, Lobby seats; `docs/claude/server-lobbies.md`, Rotate partners.

**Private lobbies** (web only): `setLobbyPrivate {on, password?}` / `joinPrivateLobby {password}`; the lobby and its game are off every list; the password is never logged and is unique among live private lobbies. `server/CLAUDE.md`, Lobby seats; `docs/claude/server-lobbies.md`, Private lobbies.

**Lobby header and renaming** (web only, but every client renames a tournament): `watchOnline {on}` → `onlineList`; `renameLobby` / `renameTournament` (at most 50 characters, profanity-filtered). `docs/claude/server-lobbies.md`, Renaming a lobby and the online list.

**Badges**: earned-only: a badge nobody earned is never shown or named (the catalog stays on the server). HUMAN games only, by the leaderboard's rule (exceptions Graduate and Table for One; never Get Your Bid); skill badges count only the player's own bids and cards. Cap `badges`; s2c `badgesAwarded`. Catalog `server/game/badges.js`, art `scripts/build-badges.py` (web, iOS and Android copies); `server/CLAUDE.md`, Badges; `docs/claude/server-records.md`.

**Game history and notes**: `gameRecords.plays` for a finished base game that started with four people (one with a bot seat keeps `botPlays`, which no client sees); `getGameHistory` / `getGameDetail` answer only a player of the game (anyone else 'Game not found'); notes (web only, cap `gameNotes`) go on that record by seat for 24 h after the game. `server/CLAUDE.md`, Game history; `docs/claude/server-records.md`.

**Safety**: `reportUser` → `reportUserResponse` (stored in `reports` collection); `blockUser`/`unblockUser` → `blockListUpdated`. Chat is profanity-filtered server-side; clients hide blocked users' messages.

## Quick Game Rules Reference

- 54 cards (52 + HI/LO jokers), jokers are always trump
- Hand sizes: 12→10→8→6→4→2→1→3→5→7→9→11→13
- Must follow suit; trump can't lead until broken (unless hand is all trump)
- HI joker led: opponents must play their highest trump; the partner is free
- Scoring: Made bid = (bid × 10 × multiplier) + overtricks; Set = -(bid × 10 × multiplier)
- Rainbow bonus: +10 on 4-card hand if hand has all 4 suits

## Commands

```bash
npm run dev          # Server under nodemon (restarts on change; no client, use dev:client for Vite HMR)
npm start            # Server only (port 3000)
npm run dev:client   # Client Vite dev server (port 5173; serves client/index.html → /src/entry.js → /src/main.js, API on 3000)
npm run build:client # Production build: client/dist (index.html + hashed assets/); Express serves / from it
npm run build:avatars # Re-encode stock avatar art from the fcdd885 masters (scripts/build-avatars.js)
npm run build:icons  # favicon.ico (16/32/48), assets/icons/icon-192.png + apple-touch-icon.png, assets/app-icon.webp (the phone gate's) from the iOS app icon (scripts/build-icons.js)
npm run build:sounds # Table sound effects (macOS + numpy): client/assets/sounds/*.m4a and the same files in iOSClient/BABOnline/Resources/Sounds/ from sounds-src/ (scripts/build-sounds.py, incl. the synthesized bid clock tune bidclock.m4a; `-- --only bidclock[,name]` rebuilds just those and keeps every other file and manifest entry: AAC encodes differ across macOS versions; sounds:check = stale check, run by CI)

npm test             # Server tests (Jest)
npm run test:client  # Client tests (Vitest)
npm run sim          # Bot-vs-bot simulation (tuning/regression; see server/game/bot/sim/README.md)

npm run contract:gen        # regenerate events.schema.json + web/Swift constants from contract/src
npm run contract:check      # fail if a generated file is stale
npm run contract:fixtures   # rewrite contract/fixtures/v2 from real games
npm run contract:baseline -- --build <n>   # on every iOS upload: freeze that build's contract + decode floor (contract/baselines/README.md)
npm run test:contract       # 1500 chaos seeds + tournamentLifecycle + contract.test (also run with NODE_ENV=production)
npm run test:race           # BAB_PACING=zero: chaos (200) + tournamentLifecycle + harness A + budget with every delay 0 (CI)
# SocketEvents.swift changes: CI apple.yml builds iOS on the PR; local xcodebuild flags: docs/ios-development.md
```

## Cross-client rules

- Card legality has four copies (`server/game/rules.js`, `client/src/rules/legality.js`, iOS `Rules/CardLegality.swift`, Android `rules/CardLegality.kt`; rules `docs/RULES.md`). All run against ONE case table, `contract/rules/legality-cases.json` (its `about` names the Jest / Vitest / XCTest runners; Android `LegalityCaseTableTest.kt`). A rules row goes in the table, never in one copy's test
- One of each on the server (`server/game/rules.js`): `calculateScore` (handleHandComplete, playSearch.teamScore and the sim all score through it), `HAND_PROGRESSION` / `nextHandSize()` (handleHandComplete, BotStrategy, snapshotV2 `HAND_SEQUENCE`, the sim; `handProgression.test.js` holds the web `ranks.js` and iOS `CardConstants` / `HandSequence` copies to it); the stock avatar count 82 is `server/avatar/stockAvatars.js` (`randomStockPic`, `isStockPic`) and web `client/src/constants/avatars.js` (`stockAvatars.test.js` holds the web copy and the contract's profilePic bounds to it)
- Over-trump (OT) effect rule (owner): the card just played is a trump or joker on a non-trump lead (a joker lead is trump) and takes the trick from an OPPONENT's winning trump or joker; over a partner's trump is never an OT. Web `client/src/rules/overTrump.js` (`GameScene.detectOverTrump`, from cardPlayed only, never a snapshot), iOS `TrickRules.isOverTrump` (TableTypes.swift), Android `TrickRules.isOverTrump`; cases are the table's `tricks` rows

## Where to read

The nested `CLAUDE.md` files (`server/`, `server/admin/`, `server/demo/`, `contract/`, `iOSClient/`) load automatically ONLY when Claude reads a file in that folder; the `docs/claude/` files never load on their own. These files say what is true today, in present tense: a PR's reasoning, owner quotes and verification go in its PR body, never appended here (CI caps every `CLAUDE.md`'s size, `scripts/check-claude-md-size.js`, and checks that each path and "Where to read" pointer resolves, `scripts/check-doc-refs.js`). A task that spans areas (a wire change, a feature on web and iOS, a seat or session change seen from a client) must open every doc below that it touches before editing.

| Topic | Read | Hook |
| --- | --- | --- |
| Server architecture | `server/CLAUDE.md`, Key Architecture Patterns | GameManager / GameState / rules.js roles; Socket.IO `serverOptions.js` (connectTimeout 10 s) |
| Key data structures | `server/CLAUDE.md`, Key Data Structures; `docs/claude/server-engine.md`, GameState fields | Card shape, server GameState fields, the `stage` FSM chain, bid values (13, bores) |
| Game phase FSM | `server/CLAUDE.md`, Game phase FSM; `docs/claude/server-engine.md` | `game.transition` / `terminate` / `setTimer`, abort and draw entry points, fsmGuard |
| Pacing | `server/CLAUDE.md`, Pacing; `docs/claude/server-engine.md`, Pacing | `pacing.js` profiles, SOLO overlay, iOS floors, resume holds, rate limits, the manual pacing check |
| Bots | `server/CLAUDE.md`, Bots; `docs/claude/server-bots.md` | bot socket ids, strategy + personalities, `npm run sim` benchmark, lazy-bot timers |
| Server engine detail | `docs/claude/server-engine.md` | GameState fields, HSI, game log, bid values, FSM detail, `applyBid` / `applyPlay`, hand-end and fault lines, restore writers and codecs, live persist hooks, restored tables and the self-fence, deploy-survival test kit, pacing profiles and floors, resume holds, progress watchdog, draw watchdog |
| Server bots detail | `docs/claude/server-bots.md` | `BotStrategy`, personalities, card memory, `bidModel.js`, `playSearch.js`, decision traces, fallbacks, table quips, lazy-bot timers |
| Server records: scorecard, history, notes, badges | `docs/claude/server-records.md` | `scorecard.js`, `playHistory.js`, skill rating (`game/rating/`), `gameNotes.js`, badge catalog / tracker / awards, Life Raft, Table for One, backfill, badge art |
| Server seats detail | `docs/claude/server-seats.md` | seat records, `playerGames`, /leave /lazy /active and the Leave alert words, grace / resign / abort, AFK and the idle tournament seat, owner credit, the bid clock, restored seats |
| Server lobbies detail | `docs/claude/server-lobbies.md` | lobby takeover and reload grace, one membership per socket, lobby start, family lobbies, play again (pure spectators too), rotate partners, private lobbies, renaming, the online list |
| Server tournaments detail | `docs/claude/server-tournaments.md` | round count, rename, start generation, cancel, game end, partners and pairings, Cut for a buck, scoring, liveness, notices |
| Get Your Bid server detail | `docs/claude/server-gyb.md` | `gameMode.js`, `game.seatCount`, `rules.gyb*`, `gybStrategy.js`, the cap and lists, wire, tests |
| /help and /tutorial (assist) | `docs/claude/assist.md` | `server/game/assist` (`curriculum`, `seatView`, `advise`, `explain`), copy rules, owner-review fixtures, sims; `server/socket/assistHandlers.js`: /help and ?help, counting, `assistHint` or private lines, the stats marker |
| Badges | `server/CLAUDE.md`, Badges; `docs/claude/server-records.md`; `docs/claude/web-client.md`, Badges and the Players page; `iOSClient/CLAUDE.md`, iOS badges; `docs/claude/ios-screens.md`, Badges | `game/badges.js` (catalog, `game.badgeTrack`, `gameBadges`), `LIFETIME_COUNTS`, `socket/badgeAwards.js` (guarded `$push`, `badgesAwarded`), the cap `badges`, merge carry-over, the backfill script |
| Socket rooms, draw watchdog | `docs/claude/server-engine.md`, Socket rooms and draw watchdog | `game:` / `tournament:` rooms; the 30 s auto-draw |
| Seats and presence | `server/CLAUDE.md`, Seats and presence; `docs/claude/server-seats.md` | SeatState records, `playerGames`, /leave /lazy /active (incl. the iOS Leave alert: `LeaveAlertPresenter` UIAlertController, `LeaveOutcome`), grace / resign / abort, AFK, lazy rejoin |
| Lobby seats | `server/CLAUDE.md`, Lobby seats; `docs/claude/server-lobbies.md` | one lobby seat per username, takeover, 30 s reload grace, `reconnecting` |
| Get Your Bid (3 players, no teams) | `server/CLAUDE.md`, Get Your Bid; `docs/claude/server-gyb.md`; `docs/claude/web-table.md`, Get Your Bid on the web; `contract/CLAUDE.md`, Get Your Bid | `gameMode.js`, `game.seatCount`, `rules.gyb*`, the cap `getYourBid`, the padded snapshot, not saved / not recorded; web `GameState.mode`, `utils/positions.js`, `computeTableLayout({solo})`, the Forbidden Bid |
| Game history (a finished game read back to the card) | `server/CLAUDE.md`, Game history; `contract/CLAUDE.md`, Game history; `docs/claude/web-client.md`, Game history; `iOSClient/CLAUDE.md`, iOS game history; `docs/claude/ios-screens.md`, Game history | `game/playHistory.js` (`gameRecords.plays`, whole or absent), `socket/historyHandlers.js` (participants only), web `state/gameHistory.js` + `ui/screens/GameHistoryPage.js`; iOS `State/GameHistory.swift`, `Views/Profile/GameHistoryViews.swift` |
| Game notes (the players' notes on a finished game; web only) | `server/CLAUDE.md`, Game history "Game notes"; `contract/CLAUDE.md`, Game history; `docs/claude/web-client.md`, Game notes | `socket/gameNotes.js` (`gameRecords.notes` by position, the cap `gameNotes`, blocked authors left out), web `state/gameNotes.js`, `ui/components/GameNotes.js` |
| Scorecard (every hand's bids, tricks, faults, points) | `docs/claude/server-records.md`, Scorecard; `contract/CLAUDE.md`, Scorecard; `docs/claude/web-table.md`, Scorecard on the web; `iOSClient/CLAUDE.md`, iOS scorecard; `docs/claude/ios-table.md`, Score bar, scorecard and card art | `game/scorecard.js` (one row per completed hand, from the hand's scoring), `game.scorecard` (saved, on the record), handComplete `scorecardRow`, gameStart `scorecardRows`, snapshot / gameEnd `scorecard`; the results' Summary \| Scorecard and the score bar's mid-game sheet / modal |
| Cut for a buck (tournament finale) | `server/CLAUDE.md`, Tournament lifecycle "Cut for a buck"; `docs/claude/server-tournaments.md`, Cut for a buck; `contract/README.md`, Cut for a buck; `docs/claude/web-client.md`, Cut for a buck, web | `game/cutForABuck.js` engine, `socket/cutForABuck.js` orchestration, cap `cutForABuck`, `finishTournament`, `CUT_FOR_A_BUCK=off`; web `state/cutForABuck.js`, `ui/cut/` |
| Tournament history (records, profiles, Lucky Buck) | `docs/claude/server-infra.md`, Tournament history | `tournamentRecords` (`game/tournamentRecord.js`, `profileHandlers.recordTournament` / `tournamentProfile`), profile `tournaments` / `cutForABuck`, the Lucky Buck superlative (2 wins), admin rename / merge / delete (`admin/tournamentRecordNames.js`), web `ui/components/TournamentHistory.js` |
| Tournament lifecycle | `server/CLAUDE.md`, Tournament lifecycle; `docs/claude/server-tournaments.md` | `tournament.epoch`, round start shape, cancel order, scores recorded once; partner rotation (`game/tournamentPartners.js`), pairings shown openly, the draw for first deal (always honest, cap `tournamentPairings`; `seatPlannedTeams`, `drawPositions`) |
| Spectator badge and chat, over-the-shoulder view | `docs/claude/spectators.md` | `spectatorList()`, unsequenced `spectatorsUpdated`, web badge + spectator bubble; `watchHand` / `shoulderView` cap, the client spec |
| Ambient bot activity | `server/demo/CLAUDE.md` | on-demand demo game, idle rules, `AMBIENT_CHAT_USERS` (test1): who sees the bot chat AND the demo game (lists, spectate, demand) |
| Sessions and socket identity | `docs/claude/server-accounts.md`, Sessions and socket identity | per-device tokens, one live socket, supersede / parked tabs, `releaseIdentity` |
| Username rules, password hashing, sign-in throttle | `docs/claude/server-accounts.md` | sign-up name rules and budgets (per socket, per IP, server-wide), bcrypt worker pool, failed-sign-in limits + client IP |
| Database, caches, limits, CI, deploys | `docs/claude/server-infra.md` | `.railway/railway.ts` (plan/apply), `/ready` vs `/health`, crash exit codes, `safeTimer`, `LOG_LEVEL`; startup DB + indexes, what CI runs (`ci-boot-check.sh`, `REQUIRE_REAL_MONGO`, the gated `android` job), stats scopes (`stats` / `botStats`), profile caches, soft limits |
| Backups and restore | `docs/claude/server-infra.md`, Backups and restore | Railway volume backups; owner-run `scripts/backup-db.js` (never in a repo) and `scripts/restore-db.js` (`--into-db`, `--i-mean-production`); the drill. Stats are `$inc` counters and deletes are final: only backups undo them |
| Express pages, avatars | `docs/claude/server-infra.md` | /privacy /support /terms; avatar pipeline, `clientHello` caps, kill switches |
| Game notifications (push) | `docs/claude/server-push.md` | c2s `setPushDevice` / s2c `pushDevice` (cap `newGamePush`), the test button `testPush` / `testPushResult`, `pushDevices`, `server/push/` (APNs, FCM, the rules), `NEW_GAME_PUSH`, `APNS_*`, `FCM_SERVICE_ACCOUNT` |
| The widget (games on the Home Screen / Mac desktop), server side | `docs/claude/server-widget.md` | `POST /api/widget/games` (`contract/widget/games-v1.json`, `server/routes/widget.js`), `widgetDevices`, the nudge from `emitLobbiesUpdated` (`server/push/widgetPush.js`), `WIDGET_PUSH` |
| Client error reports | `docs/claude/server-infra.md`, Client error reports | c2s `clientError` (web `telemetry/clientErrors.js`, iOS `ErrorReporter.swift`), limits, scrubbing, `CLIENT_ERRORS=off` |
| Voice | `docs/claude/voice.md` | signaling checks, Cloudflare TURN, web/iOS restart rules, web voice keys, `micChoice.js` / `micSilence.js`, no voice alone, tournament voice (`server/voice/tournamentVoice.js`), SFU voice (`VOICE_SFU`, `server/voice/sfu/`, `server/socket/sfuHandlers.js`, cap `sfuVoice`, `npm run voice:sfu-smoke`, web `client/src/voice/sfu/`), Same room (cap `sameRoom`, `server/voice/sameRoom.js`, web `client/src/voice/sameRoom.js`, `SAME_ROOM`: people in one physical room turned down for each other, the same-network hint) |
| Merged accounts, admin panel, reset links, deletion | `server/admin/CLAUDE.md` | tombstones, `adminRequest` authorization + audit, merge / delete / rename, one-time reset links |
| Account Admin CLIs | `server/admin/CLAUDE.md`, Account Admin | owner-run `scripts/` against production; the database is `DB_NAME`, else `babonline` (never the MONGO_URI path) |
| Socket contract | `contract/CLAUDE.md`, Socket contract | `contract/src`, `npm run contract:gen`, contract guard, additive-only wire, `contract/V1_REMOVALS.md` |
| Snapshot v2, `seq` | `contract/CLAUDE.md` | `getSnapshotV2`, `trickHistory`, `watching`; seq stamping, consumer rules R1-R5 |
| Upgrade gate | `contract/CLAUDE.md`, Upgrade gate | `MIN_IOS_BUILD` 58 by User-Agent (env `BAB_MIN_IOS_BUILD` only raises it), the toast of builds 3 to 40, `updateRequired` from 41, `UPGRADE_GATE=off`; the Android gate (`MIN_ANDROID_BUILD`, `BAB_MIN_ANDROID_BUILD`, `socket.data.androidBuild`) |
| iOS and Mac (auto-loaded under `iOSClient/`) | `iOSClient/CLAUDE.md` | what every iOS / Mac session needs: platform rules, reconnect, table store, lobbies, screens, the macOS app and its test rules (every macOS test, unit plan too, runs only in the tart VM `bab-mac-ui`, never on the owner's Mac: `docs/claude/mac-testing.md`); its "Where to read" table lists every section of `docs/claude/ios-*.md` and `docs/claude/mac-*.md`. Mac UI tests: tart VM only (`mac-ui-tests.sh`, `MacUIGuard`), never on the owner's Mac |
| Play again (after a lobby-born casual game) | `server/CLAUDE.md`, Lobby seats ("Play again"); `docs/claude/server-lobbies.md`, Play again; `docs/claude/web-client.md`, Play again; `docs/claude/voice.md`, Play again voice | the `playAgain` cap, `lobbyReturn`, holds / reservations, the score modal kept until Return to Lobby, `releaseLobbyHold` |
| Private lobbies (hidden, joined by password; web only) | `server/CLAUDE.md`, Lobby seats ("Private lobbies"); `docs/claude/server-lobbies.md`, Private lobbies; `contract/CLAUDE.md`, Socket contract; `docs/claude/web-client.md`, Private lobbies | `socket/lobbyPrivacy.js` (`mayWatch`), hidden in `getAllLobbies` / `getInProgressGames`, `lobbyOrigin.privacy` (saved by the codec), web `GameLobby.renderPrivate`, `MainRoom.showJoinPrivateDialog` |
| Lobby header pages, renaming a lobby (web only) | `docs/claude/server-lobbies.md`, Renaming a lobby and the online list; `contract/CLAUDE.md`, Socket contract; `docs/claude/web-client.md`, Lobby header | `socket/lobbyNaming.js`, `socket/onlinePresence.js` (the `onlineWatch` room), web `ui/components/LobbyNav.js` |
| Family lobbies (up to 8), spectator voice | `server/CLAUDE.md`, Lobby seats; `docs/claude/web-client.md`, Family lobbies; `docs/claude/voice.md`, Spectator voice | the `casualSpectators` cap, `members` / `capacity`, the host's "Spectators can talk", extras at CREATED, listen-only voice, `voiceSettings` |
| Web client architecture | `docs/claude/web-client.md`, Architecture | ClientSession screen FSM, SocketManager ping, reconnect order |
| Web stay signed in, delivery, screens, phone gate | `docs/claude/web-client.md` | session storage, `staticAssets.js` + CSP + restart notice, `.screen--full`, phone gate |
| Web table, layout, design system | `docs/claude/web-table.md` | GameState one writer, SeqGate, TableDirector, MyAction; `computeTableLayout`, `GameScene.relayout()` and its tests; tokens + kit; keyboard card play (`ui/handA11y.js`); table keys and the keyboard-mode pill (`ui/tableKeys.js`, `keysPillSpot`) |
| Web table sound effects | `docs/claude/web-table.md`, Web table sound | `audio/SoundManager.js`, `audio/tableSounds.js`, silent on snapshot / SeqGate replay (the bid clock's tune excepted: `_syncTune`), `SoundToggle`; the bidder's countdown is `BidManager.syncClock` (`state/bidClock.js`) |

## Common Files to Check

| Task | Files |
|------|-------|
| Bot AI / strategy | `server/game/bot/BotStrategy.js`, `docs/bot-strategy-guide.md`, `server/game/bot/sim/` |
| Seats: lazy / resign / leave / rejoin / disconnect | `server/game/SeatState.js`, `server/socket/seatLifecycle.js` |
| Phone gate (send phones to the iOS app) | `client/src/boot/deviceGate.js`, `client/src/boot/gateScreen.js`, `client/src/entry.js` |
| Visual card display | `client/src/phaser/managers/CardManager.js` |
| Web table layout / DOM HUD | `client/src/phaser/layout/computeTableLayout.js`, `client/src/ui/tableHud.js` |
| Socket events list / payloads | `contract/src/s2c.js`, `contract/src/c2s.js` (then `npm run contract:gen`) |
| Sign-in sessions / account merge | `server/socket/authHandlers.js`, `server/utils/sessionTokens.js`, `server/admin/accountMerge.js` |
| Admin panel / reset links / audit | `server/socket/adminHandlers.js`, `server/admin/`, `server/routes/passwordReset.js`, `client/src/ui/screens/AdminPanel.js`, `client/src/reset/`, `scripts/set-admin.js` |
