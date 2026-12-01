# BAB Online

An online multiplayer trick-taking card game for the web, iPhone and iPad, and Android. One Socket.IO server; the web client is Phaser 3, the iOS app SwiftUI and SpriteKit, the Android app Kotlin and Jetpack Compose.

## Game Overview

BAB (Back Alley Bridge) is a partnership trick-taking game where players bid on tricks and score points based on their performance. Players are divided into two teams (positions 1 & 3 vs positions 2 & 4) and compete across multiple hands. There is also **Get Your Bid** (3 players, no teams) and tournaments of several rounds.

For complete game rules including bidding, scoring, and special mechanics, see [docs/RULES.md](docs/RULES.md).

## Tech Stack

| Layer | Technology |
|-------|------------|
| Web Client | Phaser 3.55.2, ES6 Modules, Socket.IO Client 4.8.1 |
| iOS Client | SwiftUI, SpriteKit, Socket.IO-Client-Swift 16, Combine |
| Android Client | Kotlin 2.1, Jetpack Compose, socket.io-client-java, WebRTC (stream-webrtc-android); Android 8.0 (API 26) and later |
| Build | Vite (web), Xcode 16+ (iOS), Gradle with JDK 17 (Android) |
| Backend | Node.js 26, Express.js 4.21.2, Socket.IO 4.8.1 |
| Voice | WebRTC peer to peer; Cloudflare Realtime (SFU) in tournament lobbies, Cloudflare TURN |
| Database | MongoDB (native driver) — `users`, `gameRecords`, `reports` collections |
| Security | Helmet, bcryptjs |
| Testing | Vitest (web), Jest (server), XCTest (iOS), JUnit and Compose UI tests (Android) |
| Deployment | Railway.app |

## Getting Started

### Prerequisites
- Node.js 26 (`.nvmrc`)
- MongoDB (local or Atlas)
- Xcode 16+ (for the iOS client)
- JDK 17 and the Android SDK, platform 36 (for the Android client)

### Installation

```bash
# Clone the repository
git clone https://github.com/dannytakahashi/bab-online.git
cd bab-online

# Install dependencies
npm install

# Create environment file
cp .env.example .env
# Edit .env with your MongoDB connection string

# Start development server
npm run dev
```

### iOS Client

Open `iOSClient/BABOnline.xcodeproj` in Xcode 16 or later, select your target device (iOS 17+), and build. Command-line compile check (no signing):

```bash
xcodebuild -project iOSClient/BABOnline.xcodeproj -scheme BABOnline \
  -destination 'platform=iOS Simulator,name=<simulator>' -derivedDataPath /tmp/bab-dd \
  CODE_SIGNING_ALLOWED=NO build
```

The project layout, tests, screenshots and design notes are in [docs/ios-development.md](docs/ios-development.md). Releasing (versions, upload, update gates, privacy manifest, what each build carried) is in [docs/ios-releases.md](docs/ios-releases.md).

### Android Client

`androidClient/` is a Gradle project (one module, `app`, package `com.babonline.android`, Kotlin and Jetpack Compose). Open it in Android Studio, or use the wrapper with JDK 17 and an SDK (`ANDROID_HOME`, or `sdk.dir` in a git-ignored `local.properties`):

```bash
cd androidClient
./gradlew assembleDebug                      # app/build/outputs/apk/debug/app-debug.apk
./gradlew testDebugUnitTest lintVitalRelease # JVM tests (some run on Robolectric) and release lint
./gradlew assembleRelease                    # R8 build; unsigned without a keystore
```

- **Server**: the app connects to `https://babonline.io`. A debug build can be pointed at another server when it is started: `adb shell am start -n com.babonline.android/.MainActivity --es serverURL http://10.0.2.2:3000` (`10.0.2.2` is the computer, seen from an emulator).
- **Tests**: JVM tests are in `app/src/test`, on-device tests in `app/src/androidTest` (`./gradlew connectedDebugAndroidTest`, with a device or emulator; two of them play a live game and need a server at the device's `localhost:3000`, for example `adb reverse tcp:3000 tcp:3000`).
- **Contract**: the Kotlin tests read `contract/` (events, legality cases, snapshot fixtures). What a contract change must also do in Kotlin is in `contract/README.md`, "The Android app".
- **CI**: the `android` job builds and tests it when `androidClient/` or `contract/` changed (`scripts/ci-android-*.sh`).
- **Releasing** (Google Play): `androidClient/RELEASE.md`. Raise `versionCode` by 1 for every upload; the server's Android update gate reads it ([docs/ios-releases.md](docs/ios-releases.md), "Update gates"). Never change the `User-Agent`, the `bab_online_prefs` preferences or the Keystore alias: installed apps would be signed out or could no longer be recognised.

### Environment Variables

```bash
NODE_ENV=development
PORT=3000
MONGO_URI=mongodb://localhost:27017/bab-online
# Voice TURN (optional; both or neither; never logged). Unset = STUN only
CLOUDFLARE_TURN_KEY_ID=...
CLOUDFLARE_TURN_API_TOKEN=...
# Tournament lobby voice through Cloudflare Realtime (optional; docs/claude/voice.md)
VOICE_SFU=tournament
CF_SFU_APP_ID=...
CF_SFU_APP_SECRET=...
```

## Project Structure

```
bab-online/
├── client/                            # Web client (Phaser + Vite)
│   ├── src/
│   │   ├── main.js                    # Entry point
│   │   ├── constants/                 # events.js, ranks.js
│   │   ├── utils/                     # positions.js, cards.js, colors.js
│   │   ├── rules/                     # legality.js - card play validation
│   │   ├── state/                     # GameState.js - client state singleton
│   │   ├── socket/                    # SocketManager.js - connection management
│   │   ├── handlers/                  # Socket event handlers (auth, game, chat, lobby, profile, leaderboard, tournament)
│   │   ├── phaser/
│   │   │   ├── config.js              # Phaser game configuration
│   │   │   ├── PhaserGame.js          # Game instance wrapper
│   │   │   ├── scenes/                # GameScene.js
│   │   │   └── managers/              # CardManager, TrickManager, BidManager, etc.
│   │   └── ui/
│   │       ├── UIManager.js           # DOM lifecycle management
│   │       ├── components/            # Toast, GameLog, ScoreModal, ChatBubble, TournamentScoreboard
│   │       └── screens/               # SignIn, Register, MainRoom, GameLobby, TournamentLobby, ProfilePage, LeaderboardPage
│   ├── styles/
│   │   └── components.css             # UI component styles
│   ├── assets/                        # Card images, backgrounds
│   ├── vite.config.js                 # Vite build configuration
│   └── index.html                     # Entry point
├── iOSClient/BABOnline/               # iOS client (SwiftUI + SpriteKit)
│   ├── BABOnlineApp.swift             # App entry point
│   ├── ContentView.swift              # Root view switch + session restore
│   ├── Constants/                     # CardConstants, LayoutConstants, SocketEvents
│   ├── Models/                        # Card, ChatMessage, Lobby, Player, ScoreData, Tournament
│   ├── Networking/
│   │   ├── SocketService.swift        # Socket.IO connection management
│   │   ├── Emitters/                  # Auth, Chat, Game, Lobby, Tournament, Safety emitters
│   │   └── Handlers/                  # Auth, Chat, Game, Lobby, Tournament, Safety socket handlers
│   ├── State/                         # AuthState, GameState, LobbyState, MainRoomState, TournamentState, SafetyState
│   ├── SpriteKit/
│   │   ├── GameSKScene.swift          # Main game scene
│   │   ├── Managers/                  # Card, Trick, Bid, Draw, Opponent, Effects managers
│   │   └── Nodes/                     # CardSprite, HandNode, TrickArea, BidBubble, etc.
│   └── Views/
│       ├── Auth/                      # SignInView, RegisterView
│       ├── Components/                # ConnectionStatusToast, SafetyMenus (report/block)
│       ├── Game/                      # GameContainerView, BidOverlay, DrawPhase, GameEnd, GameLog, ScoreBar
│       ├── GameLobby/                 # GameLobbyView, LobbyChatView, LobbyPlayerRow
│       ├── MainRoom/                  # MainRoomView, MainRoomChatView, LobbyListView, AccountSettingsView
│       └── Tournament/                # TournamentLobby, PlayerList, Chat, Scoreboard, ActiveGames, Results
├── androidClient/                     # Android client (Kotlin + Jetpack Compose)
│   ├── RELEASE.md                     # Google Play release steps
│   └── app/src/main/java/com/babonline/android/
│       ├── BabApplication.kt          # App graph: stores, socket, voice
│       ├── MainActivity.kt            # Root screen switch, sheets, update screen
│       ├── contract/                  # SocketEvents.kt
│       ├── model/                     # Card, table, room, profile, admin models
│       ├── network/                   # SocketService (Socket.IO), parsers, error reports
│       ├── store/                     # AppStores, TableReducer, SeqGate, assist, restore routing
│       ├── rules/                     # Legality, bid and trick rules
│       ├── table/                     # TableLayout solver, TableCanvas, CardRenderer
│       ├── voice/                     # Voice chat: direct calls, SFU, audio routing
│       ├── platform/                  # Saved session (Keystore), sounds, haptics, avatars
│       ├── theme/                     # Design tokens
│       └── ui/                        # auth, mainroom, lobby, tournament, game, profile, admin, components
├── contract/                          # Socket event contract, fixtures and rule cases, checked by all clients
├── server/
│   ├── index.js                       # Entry point
│   ├── config/
│   │   └── index.js                   # Server configuration
│   ├── game/
│   │   ├── Deck.js                    # Card deck management
│   │   ├── GameState.js               # Game state + room management
│   │   ├── GameManager.js             # Multi-game and tournament coordination
│   │   ├── TournamentState.js         # Per-tournament state + round management
│   │   ├── rules.js                   # Pure game logic functions
│   │   └── bot/                       # Bot player system
│   │       ├── BotPlayer.js           # Bot player class with card memory
│   │       ├── BotController.js       # Bot lifecycle and personality hooks
│   │       ├── BotStrategy.js         # AI strategy (contract-aware, card-counting)
│   │       ├── personalities.js       # Personality registry (bid + play styles)
│   │       ├── sim/                   # Bot-vs-bot simulation harness (npm run sim)
│   │       └── __tests__/             # Strategy tests + legality fuzz suite
│   ├── socket/
│   │   ├── index.js                   # Socket event routing
│   │   ├── authHandlers.js            # Auth events + account deletion
│   │   ├── mainRoomHandlers.js        # Main room & lobby browser
│   │   ├── queueHandlers.js           # Matchmaking events
│   │   ├── lobbyHandlers.js           # Game lobby events
│   │   ├── gameHandlers.js            # Game events
│   │   ├── reconnectHandlers.js       # Reconnection logic
│   │   ├── chatHandlers.js            # Chat events
│   │   ├── profileHandlers.js         # Profile and leaderboard events
│   │   ├── tournamentHandlers.js      # Tournament lifecycle events
│   │   ├── safetyHandlers.js          # Report / block / unblock users
│   │   ├── validators.js              # Joi validation schemas
│   │   ├── errorHandler.js            # Handler wrappers
│   │   └── rateLimiter.js             # Per-socket rate limiting
│   ├── voice/                         # Voice rooms, TURN credentials, SFU
│   ├── admin/                         # Admin panel
│   ├── routes/
│   │   └── index.js                   # Express routes
│   ├── middleware/
│   │   └── requestLogger.js           # Request logging
│   ├── utils/
│   │   ├── timing.js                  # Async timing utilities
│   │   ├── logger.js                  # Winston logger
│   │   ├── errors.js                  # Custom error classes
│   │   ├── profanityFilter.js         # UGC filter (chat, usernames, lobby names)
│   │   └── shutdown.js                # Graceful shutdown
│   └── database.js                    # MongoDB connection
├── docs/
│   ├── RULES.md                       # Complete game rules
│   ├── bot-strategy-guide.md          # Bot strategy reference
│   └── todos/                         # Improvement roadmap
├── scripts/
│   └── build-tokens.js                # Design tokens (client/tokens/tokens.json -> CSS + JS)
├── .github/
│   └── workflows/ci.yml              # GitHub Actions CI (Jest, Vitest, boot checks; the Android build when it changed)
├── package.json
├── docker-compose.yml
└── .env.example
```

## Development

```bash
# Start with hot reload (server + client)
npm run dev

# Start production server
npm start

# Run server tests (Jest)
npm test

# Run client tests (Vitest)
npm run test:client

# Bot-vs-bot simulation: benchmarks strategy changes against a frozen
# baseline and validates every bot decision against the rules engine
npm run sim

# Vite dev server only (port 5173, proxies to :3000)
npm run dev:client

# Build client
npm run build:client

# Regenerate the design tokens after editing client/tokens/tokens.json: the web's
# tokens.css / tokens.js and the iOS app's Generated/Theme.swift
# (tokens:check fails when a generated file is stale or a contrast pair fails)
npm run tokens

# Rebuild the sound effects (macOS: afconvert, plus python3 with numpy) after
# editing scripts/build-sounds.py or sounds-src/: writes client/assets/sounds/
# and iOSClient/BABOnline/Resources/Sounds/ (sounds:check fails when stale)
npm run build:sounds
```

The web cards are drawn at runtime (`client/src/phaser/cards/`, a port of the
iOS `CardTextureGenerator`) into one atlas at the device pixel ratio; there is
no card art to build.

The server runs on `http://localhost:3000` by default.

**Ambient bot activity**

- In production the server can run one bot-vs-bot game (spectatable from the main room) and seeds the global chat with bot-persona messages, so the App Review demo account never lands in an empty room (both only for the accounts below).
- Control with `AMBIENT_BOTS=true|false` (default: on in production, off in development).
- The bot chat lines are shown only to the accounts in `AMBIENT_CHAT_USERS` (comma list, ignoring case; default `test1`, the App Review demo account; `*` everyone, `none` nobody); everyone else sees a humans-only main-room chat.
- The bot game follows the same list: only those accounts see it in the games list, can spectate it, or cause one to start (with nobody from the list signed in, no bot game runs).

## How to Play

1. **Sign up/Sign in** - Create an account (auto-logs in) or log in
2. **Main Room** - Chat globally, browse game lobbies, create a new game, or create/join a tournament
3. **Game Lobby** - Wait for 4 players, chat, and click "Ready" when prepared
   - Click "+ Add Bot" to add AI players (up to 3 bots with unique personalities)
   - Bot names are hidden in lobby and revealed at game start
   - Personalities: Mary (balanced), Sharon (conservative), Danny (calculated risk-taker), Mike (overconfident), Zach (adaptive)
   - Click "✕" next to a bot to remove it before readying up
   - Bots auto-ready when lobby is full
4. **Draw Phase** - Draw cards from deck to determine seating positions; teams announced
5. **Bidding** - Bid on how many tricks your team will take
6. **Play** - Take turns playing cards, following suit when possible
7. **Score** - Points awarded based on bids vs tricks taken (shown in game log)

### Mid-Game Commands

Type these in the game log chat input (autocomplete appears when you type `/`):

| Command | Effect |
|---------|--------|
| `/lazy` | A bot takes over for you temporarily. You stay in the game as a spectator. |
| `/active` | Take back control from the bot. |
| `/leave` | A bot takes your seat for good (no rejoin) and you go back to the main room (or, at a tournament table, the tournament). If no other player is at the table or can come back, the game ends instead (at a tournament table you then score your team's running score or 0, whichever is lower, for that round). |

### Spectating

Browse in-progress games in the main room lobby panel and click **Spectate** to watch. Spectators can see tricks, bids, scores, and chat — but not player hands. Spectators only see `/leave` in autocomplete; `/lazy` and `/active` are silently ignored.

### Disconnection & Resignation

If a player disconnects, a 60-second grace period starts. If they don't return, any remaining player can click to replace them with a bot. The game only aborts if all human players disconnect: after 60 seconds, or after 15 minutes in a casual game whose players can all still come back (e.g. you plus three bots) and that is waiting on a disconnected player's seat, so a solo player has time to return. If every player had switched to /lazy before leaving, it still aborts after 60 seconds rather than letting the bots finish it.

At a tournament table, a player who is connected but sits on their turn for 90 seconds is not replaced automatically: the other players at the table get the same "Replace with Bot" prompt, and it is withdrawn as soon as the idle player acts.

### Bid timer

If you have not bid 10 seconds into your bidding turn, a 30-second timer starts: everyone at the table hears some "thinking music" and you see a countdown on your bid panel. When it runs out, you bid 0 ("<name> ran out of time." in the game log); a bid at any time stops it. It applies in every game, casual and tournament, and only to players (bots bid at once). Running out twice in a row without bidding or playing a card yourself counts as idle: at a casual table a bot takes over your seat (type `/active` to return); at a tournament table the other players are offered to replace you. A solo game (you plus three bots) just bids 0 for you.

### Tournaments

Create a tournament from the main room to compete across 1 to 5 rounds (the host picks, 4 by default) of planned games:

1. Click **New Game → Tournament** — opens a tournament lobby (unbounded player count)
2. Other players click **Join** on the tournament listing in the main room (joining is only open before the tournament starts)
3. The host picks the number of rounds (**Rounds 1 2 3 4 5**, beside Begin; everyone sees "Waiting to start · 3 rounds"), all players ready up, then the host clicks **Begin Tournament**
4. Players are shuffled and divided into games of 4 (bots fill remaining slots)
5. Play a normal game — when it ends, click **Return to Tournament** to see the scoreboard
6. Ready up again for the next round
7. After the last round, the player with the highest cumulative score wins (ties produce co-winners)
8. Then **Cut for a buck**: everyone still connected draws a card each round, the lowest is out (suits don't count, ties all go out, a full tie redraws) until one player is left (docs/RULES.md). Events: `cutForABuckStart`, `cutForABuckRound`, `cutForABuckDraw` (c2s), `cutForABuckDrew`, `cutForABuckLeft`, `cutForABuckReveal`, `cutForABuckWinner`, then `tournamentComplete {cutForABuck}`; only with a member whose client sends the clientHello cap `cutForABuck` (older apps are drawn for and see the rounds as chat lines)

Each player's round score is their team's final score from that round's game. Spectators can watch tournament games in progress from the tournament lobby. Disconnecting mid-tournament doesn't forfeit your seat — your scores are kept and you're re-attached when you reconnect; disconnected players just sit out rounds until they return. Final standings stay viewable for ~10 minutes after the tournament completes.

### Stats: human games and bot games

The Leaderboard, Records and Profile pages count **human games** by default (no bot at the table at the end; a player who went /lazy still counts as human). A switch at the top of each page shows **Bot games** (games with a bot or a resigned seat: solo games, tournament tables with filler bots) or **All games** (both added up). The choice is remembered on that device and shared by the three pages. Games with bots are counted from the release that added this (2026-11-13) on; older ones were never kept. The iOS app shows human games.

### Badges

Players earn **badges** for things that happen in human games (bot games never count, by the same rule as the leaderboard). The badges a player has earned are listed on their profile page on the web, below the statistics, and when a game earns you a new one a toast says so on the score screen. Badges nobody has shown you are a surprise: there is no list of them anywhere, on purpose. To look at another player's, open their profile from a seat at the table or from the main room's **Players** search. The iOS app shows them too from version 1.2.7: your badges in the Account sheet, another player's on their profile, and the toast over the score screen.

A few badges can be proven from games recorded before badges existed. To award those once, against production with `MONGO_URI` set as for the server:

```bash
node scripts/backfill-badges.js          # read-only: lists what it would award
node scripts/backfill-badges.js --apply  # shows the list, then asks you to type BADGES
```

### Safety & Account Management

- All chat (main room, lobby, in-game, tournament), usernames, and lobby names are profanity-filtered server-side.
- **Report or block any player**: on iOS and Android, long-press a chat message; on web, open a player's profile (leaderboard/search) for Report/Block buttons. Blocking hides that user's messages everywhere and persists across sessions; manage blocks on iOS and Android under Account Settings → Blocked Users.
- **Sign out / delete account**: on iOS and Android, main room account button → Account Settings; on web, your profile page. Account deletion confirms with your password, removes the account and stats immediately, and anonymizes the username in match records.
- Legal pages served by the app: `/privacy`, `/terms`, `/support`.

### Admin

Admins get an **Admin** entry: on the web in the Account section of their profile, in the iOS and Android apps in the main room. It lists players (with password reset links, rename, sign out everywhere, delete), merges duplicate accounts, handles reports, and shows who is an admin and the audit log. How each action works, and how to make the first admin, is in [docs/admin.md](docs/admin.md).

### Card Rankings
- High Joker (highest)
- Low Joker
- A, K, Q, J, 10, 9, 8, 7, 6, 5, 4, 3, 2

Trump suit beats all other suits. Must follow suit if possible.

## Architecture

### Communication Flow
```
Web Client (Phaser/ES6)  ←→ Socket.IO ←→ Server (Node/Express) ←→ MongoDB
iOS Client (SwiftUI/SK)  ←→ Socket.IO ←↗
Android Client (Compose) ←→ Socket.IO ←↗
```

### Server Architecture

The server uses a modular architecture with clear separation of concerns:

- **GameManager** - Singleton managing queue, active games, tournaments, and in-progress game listing
- **GameState** - Encapsulated state for each game instance (includes resignation, lazy mode, and spectator tracking)
- **TournamentState** - Per-tournament state managing players, rounds, scoring, and game distribution
- **Deck** - Card deck with Fisher-Yates shuffle
- **rules.js** - Pure functions for game logic (testable)
- **BotController / BotStrategy** - AI bot system: contract-aware card play (bore execution/defense, set denial), card-counting trick play, hand-size-aware bidding, card memory, and in-game chat. Five personalities layer measured bid/play variations over the optimal "Mary" baseline; strategy changes are benchmarked with the simulation harness (`npm run sim`) against a frozen snapshot
- **Socket handlers** - Organized by domain (auth, queue, game, chat, profile, reconnect, tournament)

### Web Client Architecture

The web client uses ES6 modules with Vite bundling and proper lifecycle management:

- **SocketManager** - Tracks listeners for cleanup (prevents memory leaks)
- **GameState** - Single source of truth (replaces 50+ globals)
- **GameScene** - Main Phaser scene coordinating all game visuals
- **Phaser Managers** - Specialized managers for different game aspects:
  - CardManager, TrickManager, BidManager, DrawManager
  - OpponentManager, EffectsManager, LayoutManager
- **UIManager** - DOM element lifecycle management
- **Handler Modules** - Socket event handlers (auth, game, chat, lobby, tournament)

### iOS Client Architecture

The iOS client uses SwiftUI for UI and SpriteKit for the game canvas:

- **SwiftUI Views** - Screen navigation, overlays (bid, score, draw phase, game end, disconnect banner)
- **SpriteKit GameSKScene** - Main game scene subscribing to GameState via Combine
- **SK Managers** - Mirror the web client's Phaser managers (SKCardManager, SKTrickManager, etc.)
- **State Objects** - `@Published` properties on ObservableObject classes, injected as `@EnvironmentObject`
- **SocketService** - Socket.IO connection; on a foreground after the keep-alive, `resumeAfterKeepAlive()` keeps a connection that answers a round trip and otherwise builds a new one (`forceReconnect()`)
- **Emitters / Handlers** - Static emitter methods and handler classes matching the web client's socket event structure
- **Design tokens** - `Generated/Theme.swift` is generated from the web's `client/tokens/tokens.json` by `npm run tokens`; never edit it by hand ([docs/ios-development.md](docs/ios-development.md))

### Android Client Architecture

The Android client is one activity with Compose screens over unidirectional stores:

- **SocketService** - one Socket.IO connection (`User-Agent: BABOnlineAndroid/<versionName> (build <versionCode>)`), session restore, watchdogs, and the wire handlers; emits nothing but `clientHello` and `restoreSession` while the update screen is up
- **AppStores / TableReducer / SeqGate** - state as `StateFlow`s; table events go through the sequence gate (next / stale / gap, then a snapshot) into a pure reducer, as on the web and iOS
- **TableLayout / TableCanvas / CardRenderer** - a pure layout solver (phones, foldables, split screen, tablets, large fonts) and the Compose table it places
- **Voice** - `VoiceChatManager` (direct calls, audio focus, Bluetooth routing) and `SfuVoice` (tournament lobbies)
- **CredentialStore** - the saved session, encrypted with an Android Keystore key

### Key Socket Events

| Client → Server | Description |
|-----------------|-------------|
| `signIn` | Authenticate user |
| `createLobby` / `joinLobby` | Open a named lobby / join one from the main room |
| `playerReady` | Mark ready in lobby |
| `lobbyChat` | Send lobby chat message |
| `leaveLobby` | Leave lobby before game starts |
| `addBot` | Add bot player to lobby |
| `removeBot` | Remove bot from lobby |
| `draw` | Draw card during draw phase |
| `playerBid` | Submit bid |
| `playCard` | Play a card |
| `chatMessage` | Send in-game chat (also handles `/lazy`, `/active`, `/leave`) |
| `rejoinGame` | Reconnect to game after disconnect |
| `forceResign` | Replace disconnected player with a bot |
| `joinAsSpectator` | Join an in-progress game as spectator |
| `getProfile` | Fetch user profile and stats (optional `{scope}`: `human` default, `bots`, `all`) |
| `updateProfilePic` | Change profile picture |
| `getLeaderboard` | Fetch leaderboard data (optional `{scope}`) |
| `getRecords` | Fetch game records (optional `{scope}`) |
| `getPlayerProfile` | Fetch another player's profile (`{username, scope?}`) |
| `createTournament` | Create a new tournament lobby |
| `joinTournament` | Join an existing tournament |
| `leaveTournament` | Leave a tournament |
| `tournamentReady` | Mark ready in tournament lobby |
| `setTournamentRounds` | Pick the number of rounds, 1 to 5 (host only, before Begin) |
| `beginTournament` | Start round 1 (creator only) |
| `beginNextRound` | Start the next round (creator only) |
| `returnToTournament` | Return to tournament lobby after game |
| `deleteAccount` | Permanently delete account (password re-confirm) |
| `reportUser` | Report a user (stored for review) |
| `blockUser` / `unblockUser` | Manage personal block list |

| Server → Client | Description |
|-----------------|-------------|
| `lobbyCreated` | Joined lobby with player list |
| `playerReadyUpdate` | Player ready status changed |
| `lobbyMessage` | Lobby chat message received |
| `allPlayersReady` | All 4 players ready, transitioning |
| `startDraw` | Draw phase begins |
| `playerDrew` | Player drew a card (visible to all) |
| `teamsAnnounced` | Teams announced after draw |
| `gameStart` | Game begins with hand dealt |
| `bidReceived` | Player bid received |
| `cardPlayed` | Card was played |
| `trickComplete` | Trick finished |
| `handComplete` | Hand finished |
| `updateTurn` | Turn changed |
| `gameEnd` | Game finished with final scores |
| `rejoinSuccess` | Successfully reconnected to game |
| `activeGameFound` | Active game found on sign-in |
| `resignationAvailable` | Disconnected player's grace period expired (or, with `idle: true`, an idle player at a tournament table) |
| `playerResigned` | Player replaced by bot |
| `playerLazyMode` | Player entered lazy mode (bot playing) |
| `bidClock` | The bid timer started (`running`, with the time left) or stopped (`reason`: bid, timeout, turn, controller); unsequenced |
| `playerActiveMode` | Player took back control from bot |
| `spectatorJoined` | Spectator joined the game |
| `profileResponse` | User profile data |
| `badgesAwarded` | The badges you just earned (private, after a game; the web and iOS 1.2.7) |
| `leaderboardResponse` | Leaderboard data |
| `tournamentCreated` | Tournament created, show lobby |
| `tournamentJoined` | Joined tournament, show lobby |
| `tournamentSettingsUpdated` | The host changed the number of rounds (`{totalRounds, by}`) |
| `tournamentRoundStart` | Round started, games being created |
| `tournamentGameAssignment` | Player assigned to a game |
| `tournamentGameComplete` | A game in the round finished |
| `tournamentRoundComplete` | All games in round finished |
| `tournamentComplete` | Tournament finished, final results (`winners[]` includes ties) |
| `deleteAccountResponse` | Account deletion result |
| `reportUserResponse` | Report acknowledgement |
| `blockListUpdated` | Current block list after block/unblock |

## Docker

```bash
# Start with Docker Compose
docker-compose up -d

# View logs
docker-compose logs -f app

# Stop services
docker-compose down

# Rebuild after changes
docker-compose up -d --build
```

## Credits

Sound effects: Casino Audio by Kenney (kenney.nl), CC0. The samples used are in
`sounds-src/kenney-casino-audio/` with the pack's License.txt; the chimes and
the bid timer's tune (an original composition) are synthesized by
`scripts/build-sounds.py`.
