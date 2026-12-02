# BAB Online

An online multiplayer trick-taking card game for the web, iPhone and iPad, and Android. One Socket.IO server; the web client is Phaser 3, the iOS app SwiftUI and SpriteKit, the Android app Kotlin and Jetpack Compose.

## Game Overview

BAB (Back Alley Bridge) is a partnership trick-taking game where players bid on tricks and score points based on their performance. Players are divided into two teams (positions 1 & 3 vs positions 2 & 4) and play 13 hands. Bots can fill empty seats. There is also **Get Your Bid** (3 players, no teams) and tournaments of 1 to 5 rounds.

For complete game rules including bidding, scoring, and special mechanics, see [docs/RULES.md](docs/RULES.md).

## Tech Stack

| Layer | Technology |
|-------|------------|
| Web Client | Phaser 3.55.2, ES6 Modules, Socket.IO Client 4.8.1 |
| iOS Client | SwiftUI, SpriteKit, Socket.IO-Client-Swift 16, Combine |
| Android Client | Kotlin 2.1, Jetpack Compose, socket.io-client-java, WebRTC (stream-webrtc-android); Android 8.0 (API 26) and later |
| Build | Vite (web), Xcode 27.1+ (iOS), Gradle with JDK 17 (Android) |
| Backend | Node.js 26, Express.js 4.21.2, Socket.IO 4.8.1 |
| Voice | WebRTC peer to peer; Cloudflare Realtime (SFU) in tournament lobbies, Cloudflare TURN |
| Database | MongoDB (native driver) — accounts and stats, game and tournament records, reports, admin data, and games in progress |
| Security | Content-Security-Policy and HSTS headers, Joi input validation, rate limits, bcryptjs |
| Testing | Vitest (web), Jest (server), XCTest (iOS), JUnit and Compose UI tests (Android) |
| Deployment | Railway.app |

## Getting Started

### Prerequisites
- Node.js 26 (`.nvmrc`)
- MongoDB (local or Atlas)
- Xcode 27.1+ (for the iOS client)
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

# Build the web client (the server serves the built page)
npm run build:client

# Start the server: http://localhost:3000
npm run dev
```

### iOS Client

Open `iOSClient/BABOnline.xcodeproj` in Xcode 27.1 or later, select your target device (iOS 17+), and build. A build in the simulator talks to `http://localhost:3000` (Debug: launch argument `-serverURL http://localhost:<port>` for another local server); on a device it talks to `https://babonline.io`. Command-line compile check (no signing):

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
MONGO_URI=mongodb://localhost:27017
# Database name (optional, default babonline). A database in MONGO_URI's path is not used for data
DB_NAME=babonline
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
│   │   ├── entry.js, main.js          # Entry: the phone check, then the app
│   │   ├── constants/                 # Event names (generated from contract/), ranks, avatars
│   │   ├── utils/                     # positions.js, cards.js, colors.js
│   │   ├── rules/                     # Card play, over-trump and bid rules
│   │   ├── state/                     # GameState (the table), ClientSession (the screen), SeqGate (event order), and more
│   │   ├── socket/                    # SocketManager.js - connection management
│   │   ├── handlers/                  # Socket event handlers (auth, game, chat, lobby, profile, leaderboard, records, tournament, voice)
│   │   ├── phaser/
│   │   │   ├── config.js              # Phaser game configuration
│   │   │   ├── PhaserGame.js          # Game instance wrapper
│   │   │   ├── TableDirector.js       # Timing of the table's animations
│   │   │   ├── cards/                 # Cards drawn at runtime
│   │   │   ├── layout/                # Table layout
│   │   │   ├── scenes/                # GameScene.js
│   │   │   └── managers/              # CardManager, TrickManager, BidManager, etc.
│   │   ├── voice/                     # Voice chat: direct calls and SFU
│   │   ├── boot/, reset/              # The phone check; the password reset page
│   │   ├── admin/, audio/, telemetry/ # Admin calls, sounds, error reports
│   │   ├── reload/, table/, testing/  # Tests of reloads and the table, test helpers
│   │   └── ui/
│   │       ├── UIManager.js           # DOM lifecycle management
│   │       ├── components/            # GameLog, ScoreModal, Scorecard, AssistCard, Badges, VoiceChatUI, TournamentScoreboard, ...
│   │       └── screens/               # SignIn, Register, MainRoom, lobbies, profile, leaderboard, records, player search, game history, admin
│   ├── styles/
│   │   └── *.css                      # tokens.css (generated), table, screens, kit, components
│   ├── assets/                        # Pictures, badges, fonts, icons, sounds (the cards are drawn in code)
│   ├── vite.config.js                 # Vite build configuration
│   ├── tokens/                        # Design tokens (tokens.json)
│   ├── index.html                     # The game page
│   └── reset.html                     # The password reset page
├── iOSClient/BABOnline/               # iOS client (SwiftUI + SpriteKit)
│   ├── BABOnlineApp.swift             # App entry point
│   ├── ContentView.swift              # Root view switch + session restore
│   ├── Constants/                     # Card and layout constants; SocketEvents (generated)
│   ├── App/, Platform/, Extensions/, Utils/  # App start-up and small helpers
│   ├── Generated/                     # Theme and TableSnapshot (generated)
│   ├── Resources/                     # Images and sounds
│   ├── Rules/                         # Legal cards, bid totals, hand strength scale
│   ├── Voice/                         # Voice chat: direct calls and SFU
│   ├── Debug/                         # Fixture screens for UI tests
│   ├── Models/                        # Cards, chat, lobbies, players, profiles, badges, records, tournaments
│   ├── Networking/
│   │   ├── SocketService.swift        # Socket.IO connection management
│   │   ├── Emitters/                  # Auth, Chat, Game, Lobby, Tournament, Profile, Leaderboard, Voice, Safety emitters
│   │   └── Handlers/                  # The matching socket handlers, plus Records and Admin
│   ├── State/                         # One state object per area; Table/ has the table reducer and its rules
│   ├── SpriteKit/
│   │   ├── GameSKScene.swift          # Main game scene
│   │   ├── Managers/                  # Card, Trick, Bid, Opponent, Effects managers
│   │   └── Nodes/                     # CardSprite, HandNode, TrickArea, BidBubble, etc.
│   └── Views/
│       ├── Admin/, Profile/           # Admin panel; profiles and game history
│       ├── Auth/                      # SignInView, RegisterView
│       ├── Components/                # ConnectionStatusToast, SafetyMenus (report/block)
│       ├── Game/                      # GameContainerView, BidOverlay, DrawPhase, GameEnd, GameLog, ScoreBar
│       ├── GameLobby/                 # GameLobbyView, LobbyChatView, LobbyPlayerRow
│       ├── MainRoom/                  # Main room, chat, games list, players, stats, account settings
│       └── Tournament/                # Lobby, players, chat, scoreboard, pairings, results, Cut for a buck
├── iOSClient/BABOnlineTests/, BABOnlineUITests/  # Unit and UI tests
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
│   │   ├── assist/                    # Bid and play advice (/help) and the tutorial
│   │   ├── persist/                   # Saved live games, kept across a deploy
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
│   │   ├── queueHandlers.js           # Socket disconnects
│   │   ├── lobbyHandlers.js           # Game lobby events
│   │   ├── gameHandlers.js            # Game events
│   │   ├── reconnectHandlers.js       # Reconnection logic
│   │   ├── chatHandlers.js            # Chat events
│   │   ├── profileHandlers.js         # Profile and leaderboard events
│   │   ├── tournamentHandlers.js      # Tournament lifecycle events
│   │   ├── safetyHandlers.js          # Report / block / unblock users
│   │   ├── validators.js              # Joi validation schemas
│   │   ├── errorHandler.js            # Handler wrappers
│   │   ├── rateLimiter.js             # Per-socket rate limiting
│   │   └── ...                        # Voice, hints, play again, bid timer, game history, admin
│   ├── voice/                         # Voice rooms, TURN credentials, SFU
│   ├── admin/                         # Admin panel
│   ├── avatar/                        # Profile pictures
│   ├── demo/                          # Ambient bot activity
│   ├── testUtils/                     # Test helpers
│   ├── routes/
│   │   └── ...                        # Legal pages, health, avatars, password reset
│   ├── middleware/
│   │   └── ...                        # Request logging, compression, security headers
│   ├── utils/
│   │   ├── timing.js                  # Async timing utilities
│   │   ├── logger.js                  # Winston logger
│   │   ├── errors.js                  # Custom error classes
│   │   ├── profanityFilter.js         # UGC filter (chat, usernames, lobby names)
│   │   └── shutdown.js                # Graceful shutdown
│   ├── staticAssets.js                # Serves the built web client
│   └── database.js                    # MongoDB connection
├── docs/
│   ├── RULES.md                       # Complete game rules
│   ├── bot-strategy-guide.md          # Bot strategy reference
│   ├── ios-*.md, admin.md, avatars.md # iOS development and releases, admin, pictures
│   ├── BACKLOG.md                     # Known issues and ideas
│   ├── claude/                        # Detailed design notes
│   └── todos/                         # Early improvement plans (out of date)
├── scripts/
│   └── ...                            # Build tools (tokens, sounds, icons), admin and backup scripts, CI checks
├── sounds-src/                        # Source samples of the sound effects
├── .github/
│   └── workflows/
│       ├── ci.yml                    # GitHub Actions CI (Jest, Vitest, boot checks; the Android build when it changed)
│       └── apple.yml                 # The native app's macOS and iOS builds (pull requests that touch iOSClient/)
├── package.json
├── docker-compose.yml
└── .env.example
```

## Development

```bash
# Start the server; it restarts when a file changes (the web page is the last build)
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

# Web client with hot reload (port 5173; needs the server on port 3000)
npm run dev:client

# Build client
npm run build:client

# Regenerate the design tokens after editing client/tokens/tokens.json: the web's
# tokens.css / tokens.js and the iOS app's Generated/Theme.swift (the Android
# app's theme/BabTokens.kt is kept in step by hand)
# (tokens:check fails when a generated file is stale or a contrast pair fails)
npm run tokens

# Regenerate the schema, the web and iOS event names and the Swift snapshot after
# editing contract/src (contract:check fails when stale)
npm run contract:gen

# Rebuild the sound effects (macOS: afconvert, plus python3 with numpy) after
# editing scripts/build-sounds.py or sounds-src/: writes client/assets/sounds/
# and iOSClient/BABOnline/Resources/Sounds/ (sounds:check fails when stale)
npm run build:sounds
```

The web cards are drawn at runtime (`client/src/phaser/cards/`, a port of the
iOS `CardTextureGenerator`) into one atlas at the device pixel ratio; there is
no card art to build.

The server always listens on port 3000 (`http://localhost:3000`).

**Ambient bot activity**

- In production the server can run one bot-vs-bot game (spectatable from the main room) and seeds the global chat with bot-persona messages, so an app reviewer never lands in an empty room. Only the accounts below see either.
- Control with `AMBIENT_BOTS=true|false` (default: on in production, off in development).
- The bot chat lines are shown only to the accounts in `AMBIENT_CHAT_USERS` (comma list, ignoring case; default the review account; `*` everyone, `none` nobody); everyone else sees a humans-only main-room chat.
- The bot game follows the same list: only those accounts see it in the games list, can spectate it, or cause one to start (with nobody from the list signed in, no bot game runs).

## How to Play

1. **Sign up/Sign in** - Create an account (auto-logs in) or log in
2. **Main Room** - Chat with everyone, join or watch a game, or start one with **New Game** (Back Alley Bridge, Get Your Bid or a tournament). The "N online" button opens **Players**: who is online, and search for any player's profile
3. **Game Lobby** - Chat and click "Ready". A lobby holds up to 8 people: the first 4 to tap Ready play (3 in Get Your Bid) and the rest watch. The host can turn on **Rotate partners**, so repeat games with the same four players change the partners
   - Click "+ Add Bot" ("Add Bot" in the apps) to fill empty seats with bots, each a different character (in Get Your Bid they all play the same way)
   - Bot names are hidden in lobby and revealed at game start
   - Personalities: Mary (balanced), Sharon (conservative), Danny (calculated risk-taker), Mike (overconfident), Zach (adaptive)
   - Click "✕" next to a bot to remove it before it is ready; bots ready up by themselves once the lobby is full and someone taps Ready
4. **Draw Phase** - Everyone draws a card: the two highest are partners and the highest deals first (in Get Your Bid there are no partners). In a tournament, or after the first game with Rotate partners, the teams are already set and the draw decides seats and who deals first
5. **Bidding** - Bid on how many tricks your team will take
6. **Play** - Take turns playing cards, following suit when possible
7. **Score** - Points come from your bids and the tricks you took. The score bar opens a **Scorecard** of every hand
8. **Play again** - After a casual game, **Return to Lobby** takes the same group back to their lobby

### Voice, advice and history

- **Voice chat** works in game lobbies, at the table and in tournament lobbies whenever another person is there. You start muted until you first tap the mic.
- **Advice**: on your turn, tap the lightbulb or type `/help` to see what our strongest bot would do. You get 3 free uses a game (unlimited if bots were added to the game). From the 4th use, or with the tutorial on, a win counts as a bot game for you.
- **Tutorial**: tips and advice on your turns; after the 2-card hand, only for the trickier choices. It starts by itself in a new account's first game (not at a tournament table); the tutorial button or `/tutorial` turns it on or off. Get Your Bid has no advice or tutorial.
- **Game History** (in your account page): read back your finished games card by card, if they started with four people (games from before this feature are not listed).

### Mid-Game Commands

Type these in the game log chat input (autocomplete appears when you type `/`):

| Command | Effect |
|---------|--------|
| `/help` | Suggests a bid or a card on your turn, with a reason. Only you (and anyone watching your hand) see it; the table sees that you asked. |
| `/tutorial` | Turns the tutorial on or off (the table is told). |
| `/lazy` | A bot plays for you until you come back. You stay and watch your seat. |
| `/active` | Take back control from the bot. |
| `/leave` | A bot takes your seat for good (no rejoin) and you go back to the main room (or, at a tournament table, the tournament). If no other player is at the table or can come back, the game ends instead (at a tournament table you then score your team's running score or 0, whichever is lower, for that round). |

### Spectating

Click **Spectate** on a game in progress in the main room. You see the tricks, bids, scores and chat, and can chat; in a casual game you can use voice too.

In a casual game you also watch one player's hand over their shoulder (read-only), with any advice they get. Tap another player's picture to switch, or **Table view** to see no hand. The table can see who is watching whose hand. Hands stay hidden at tournament tables. Type `/leave` to stop watching.

### Disconnection & Resignation

If a player disconnects, they have 60 seconds to return. After that, any remaining player can replace them with a bot; a replaced player who comes back watches their seat and can type `/active` to take it back.

The game ends early at once if every player leaves for good, and after 60 seconds if every player is disconnected. A casual game whose players can all still come back (for example you plus three bots) waits 15 minutes, unless bots were already playing every player's seat.

At a casual table with other people, a bot takes over for a player who sits on their turn for 90 seconds, until they type `/active`. Alone with bots you can take as long as you like to play a card. At a tournament table the other players get the "Replace with Bot" prompt instead, and it goes away as soon as the idle player acts.

### Bid timer

If you have not bid 10 seconds into your bidding turn, a 30-second timer starts: everyone at the table hears some "thinking music" and you see a countdown on your bid panel. When it runs out, you bid 0 (or 1 in Get Your Bid when 0 is your Forbidden Bid; "<name> ran out of time." in the game log); a bid at any time stops it. It applies in every game, casual and tournament, and only to players (bots bid at once). Running out twice in a row without bidding or playing a card yourself counts as idle: at a casual table a bot takes over your seat (type `/active` to return); at a tournament table the other players are offered to replace you. A solo game (you plus three bots) just bids 0 for you.

### Tournaments

Create a tournament from the main room to compete across 1 to 5 rounds (the host picks, 4 by default) of planned games:

1. Click **New Game → Tournament** — opens a tournament lobby (unbounded player count)
2. Other players click **Join** on the tournament listing in the main room (joining is only open before the tournament starts)
3. The host picks the number of rounds (1 to 5), all players ready up, then the host clicks **Begin Tournament**
4. Players are divided into tables of 4 (bots fill empty seats). Partners rotate, so you play with the same partner twice only when it can't be avoided, and everyone sees the pairings
5. Play a normal game — when it ends, click **Return to Tournament** to see the scoreboard
6. Ready up again for the next round; after 2 minutes the host can start without players who are not ready, who sit that round out
7. After the last round, the player with the highest cumulative score wins (ties produce co-winners)
8. Then **Cut for a buck**: everyone still connected draws a card each round and the lowest is out (suits don't count, ties all go out, a full tie redraws) until one player is left. It does not change who won the tournament (see [docs/RULES.md](docs/RULES.md))

Your round score is your team's final score in that round's game. If you miss a round, you score that round's lowest. If you disconnect after the tournament has begun, your scores are kept and you rejoin when you reconnect; before it begins, disconnecting takes you out, but you can join again. From the tournament lobby you can **Watch** the tables still playing. Final standings stay up for about 10 minutes, and profiles keep your tournament results.

### Stats: human games and bot games

The Leaderboard, Records and Profile pages count **human games** by default: no added bot, and no bot in place of a disconnected player, at the table at the end (a player who used `/lazy` still counts as human). A switch on each page shows **Bot games** (solo games, tournament tables with filler bots, games that end with a bot in place of a disconnected player, and your wins with more than 3 `/help` uses or the tutorial) or **All games** (both added up). The choice is remembered on your device. Get Your Bid games are not counted. The oldest bot games were never kept.

### Badges

Players earn **badges** for things that happen in human games (with one exception). A message tells you when a game earns you a new one, and profiles list the badges a player has earned, on the web and in the iOS and Android apps. The rest are a surprise: the game has no list of them, on purpose. To look at another player's, open their profile from the leaderboard, the **Players** search or a seat at the table.

A few badges can be awarded for games played before badges existed: `node scripts/backfill-badges.js` lists them, and `--apply` awards them after asking.

### Safety & Account Management

- The server masks profanity in all chat and lobby names, and refuses it in usernames.
- **Report or block any player** from their profile, or in the iOS and Android apps by long-pressing a chat message. Blocking hides that player's messages everywhere, on all your devices. Unblock from their profile, or in the apps under **Blocked Users** in your account settings.
- **Sign out, change password, delete account**: on the web, your profile page; in the iOS and Android apps, the gear button in the main room. Account deletion asks for your password, removes the account and stats at once, replaces your name in past games, and keeps the username reserved for 30 days. You can't delete it during a game or a tournament.
- Help and legal pages on the site: `/privacy`, `/terms`, `/support`, `/delete-account`.

### Admin

Admins get an **Admin** entry: on the web in the Account section of their profile, in the iOS and Android apps in the main room. It lists players (with password reset links, rename, sign out everywhere, delete), merges duplicate accounts, handles reports, and shows who is an admin and the audit log. How each action works, and how to make the first admin, is in [docs/admin.md](docs/admin.md).

### Card Rankings
- High Joker (highest)
- Low Joker
- A, K, Q, J, 10, 9, 8, 7, 6, 5, 4, 3, 2

The trump suit beats all other suits, and the jokers are always trump (if a joker is flipped, it is out of play and the other joker is the only trump). You must follow suit if you can, and can't lead trump until it is broken, unless your hand is all trump. When the High Joker is led, opponents must play their highest trump.

## Architecture

### Communication Flow
```
Web Client (Phaser/ES6)  ←→ Socket.IO ←→ Server (Node/Express) ←→ MongoDB
iOS Client (SwiftUI/SK)  ←→ Socket.IO ←↗
Android Client (Compose) ←→ Socket.IO ←↗
```

### Server Architecture

The server uses a modular architecture with clear separation of concerns:

- **GameManager** - Singleton managing the main room, lobbies, active games and tournaments
- **GameState** - Encapsulated state for each game instance (includes resignation, lazy mode, and spectator tracking)
- **TournamentState** - Per-tournament state managing players, rounds, scoring, and game distribution
- **Deck** - Card deck with Fisher-Yates shuffle
- **rules.js** - Pure functions for game logic (testable)
- **BotController / BotStrategy** - AI bot system: contract-aware card play (bore execution/defense, set denial), card-counting trick play, hand-size-aware bidding, card memory, a search of the possible deals when few cards are left, and in-game chat. Five personalities layer measured bid/play variations over the optimal "Mary" baseline; strategy changes are benchmarked with the simulation harness (`npm run sim`) against a frozen snapshot
- **Socket handlers** - Organized by domain (auth, main room, lobby, game, chat, profile, reconnect, tournament, voice, safety, admin)

### Web Client Architecture

The web client uses ES6 modules with Vite bundling and proper lifecycle management:

- **SocketManager** - Tracks listeners for cleanup (prevents memory leaks)
- **GameState** - The table's state, the only place it is changed; **ClientSession** tracks the current screen and **SeqGate** keeps the table's events in order
- **GameScene** - Main Phaser scene coordinating all game visuals
- **Phaser Managers** - Specialized managers for different game aspects:
  - CardManager, TrickManager, BidManager, DrawManager
  - OpponentManager, EffectsManager, LayoutManager
- **UIManager** - DOM element lifecycle management
- **Handler Modules** - Socket event handlers, one module per area

### iOS Client Architecture

The iOS client uses SwiftUI for UI and SpriteKit for the game canvas:

- **SwiftUI Views** - Screen navigation, overlays (bid, score, draw phase, game end, disconnect banner)
- **GameState / TableReducer** - Table events go through a pure reducer into published state
- **SpriteKit GameSKScene** - The table, redrawn from that state after every change (no Combine subscription to GameState)
- **SK Managers** - Draw one part of the table each, like the web client's Phaser managers (SKCardManager, SKTrickManager, etc.)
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

The most used events. The full list, with every payload, is in [contract/](contract/README.md) (`contract/events.schema.json`).

| Client → Server | Description |
|-----------------|-------------|
| `signUp` / `signIn` / `restoreSession` | Create an account / sign in / resume a saved session |
| `clientHello` | Say which client this is and what it supports |
| `createLobby` / `joinLobby` | Open a named lobby / join one from the main room |
| `playerReady` | Mark ready in lobby |
| `lobbyChat` | Send lobby chat message |
| `leaveLobby` | Leave lobby before game starts |
| `addBot` | Add bot player to lobby |
| `removeBot` | Remove bot from lobby |
| `draw` | Draw card during draw phase |
| `playerBid` | Submit bid |
| `playCard` | Play a card |
| `chatMessage` | Send in-game chat (also handles `/lazy`, `/active`, `/leave`, `/help`, `/tutorial`) |
| `rejoinGame` | Reconnect to game after disconnect |
| `forceResign` | Replace a disconnected player (or an idle one at a tournament table) with a bot |
| `joinAsSpectator` | Join an in-progress game as spectator |
| `getProfile` | Fetch user profile and stats (optional `{scope}`: `human` default, `bots`, `all`) |
| `updateProfilePic` / `uploadProfilePic` | Pick a stock picture / upload your own |
| `getLeaderboard` | Fetch leaderboard data (optional `{scope}`) |
| `getRecords` | Fetch game records (optional `{scope}`) |
| `getPlayerProfile` | Fetch another player's profile (`{username, scope?}`) |
| `createTournament` | Create a new tournament lobby |
| `joinTournament` | Join an existing tournament |
| `leaveTournament` | Leave a tournament |
| `tournamentReady` | Mark ready in tournament lobby |
| `setTournamentRounds` | Pick the number of rounds, 1 to 5 (host only, before Begin) |
| `beginTournament` | Start round 1 (host only) |
| `beginNextRound` | Start the next round (host only) |
| `returnToTournament` | Return to tournament lobby after game |
| `deleteAccount` | Permanently delete account (password re-confirm) |
| `reportUser` | Report a user (stored for review) |
| `blockUser` / `unblockUser` | Manage personal block list |
| `searchPlayers` | Search players by name |
| `getGameHistory` / `getGameDetail` | List finished games / read one back |
| `watchHand` | Watch a player's hand over their shoulder |
| `voiceOffer` / `voiceAnswer` / `voiceIceCandidate` | Set up a voice call |

| Server → Client | Description |
|-----------------|-------------|
| `lobbyCreated` | Joined lobby with player list |
| `playerReadyUpdate` | Player ready status changed |
| `lobbyMessage` | Lobby chat message received |
| `allPlayersReady` | Every seat is ready, the game is starting |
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
| `stateSnapshot` | The whole table, to catch up after a missed event |
| `resignationAvailable` | Disconnected player's grace period expired (or, with `idle: true`, an idle player at a tournament table) |
| `playerResigned` | Player replaced by bot |
| `playerLazyMode` | Player entered lazy mode (bot playing) |
| `bidClock` | The bid timer started (`running`, with the time left) or stopped (`reason`: bid, timeout, turn, controller) |
| `playerActiveMode` | Player took back control from bot |
| `spectatorJoined` | Spectator joined the game |
| `profileResponse` | User profile data |
| `badgesAwarded` | The badges you just earned (private, after a game) |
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
# Start the game and a MongoDB: http://localhost:3000
docker compose up -d

# View logs
docker compose logs -f app

# Stop services
docker compose down

# Rebuild after changes
docker compose up -d --build
```

## Credits

Sound effects: Casino Audio by Kenney (kenney.nl), CC0. The samples used are in
`sounds-src/kenney-casino-audio/` with the pack's License.txt; the chimes and
the bid timer's tune (an original composition) are synthesized by
`scripts/build-sounds.py`.

Web card font: a subset of Arvo Bold by Anton Koovit, SIL Open Font License 1.1
(`client/assets/fonts/OFL.txt`).
