# BAB Online

An online multiplayer trick-taking card game for the web, iPhone, iPad, Mac and Android. One Socket.IO server; the web client is Phaser 3, the Apple app (iPhone, iPad and Mac from one Xcode project) SwiftUI and SpriteKit, the Android app Kotlin and Jetpack Compose.

**Play it**: [babonline.io](https://babonline.io) in a browser on a computer or tablet, the [App Store](https://apps.apple.com/app/id6759510890) (iPhone, iPad, Mac), or [Google Play](https://play.google.com/store/apps/details?id=com.babonline.android). It's free.

## Game Overview

BAB (Back Alley Bridge) is a partnership trick-taking game where players bid on tricks and score points based on their performance. Players are divided into two teams (positions 1 & 3 vs positions 2 & 4) and play 13 hands. Bots can fill empty seats. There is also **Get Your Bid** (3 players, no teams) and tournaments of 1 to 5 rounds.

For complete game rules including bidding, scoring, and special mechanics, see [docs/RULES.md](docs/RULES.md).

## Tech Stack

| Layer | Technology |
|-------|------------|
| Web Client | Phaser 3.55.2, ES6 Modules, Socket.IO Client 4.8.1 |
| iOS and macOS Client | SwiftUI, SpriteKit, Socket.IO-Client-Swift 16, Combine, WebRTC (stasel/WebRTC); iOS 17 and later, macOS 26 and later |
| Android Client | Kotlin 2.1, Jetpack Compose, socket.io-client-java, WebRTC (stream-webrtc-android); Android 8.0 (API 26) and later |
| Build | Vite (web), Xcode 27.2+ (iOS and macOS), Gradle with JDK 17 (Android) |
| Backend | Node.js 26, Express.js 4.21.2, Socket.IO 4.8.1 |
| Voice | WebRTC peer to peer; Cloudflare Realtime (SFU) in tournament lobbies, Cloudflare TURN |
| Notifications | Apple Push Notification service (iPhone, iPad, Mac), Firebase Cloud Messaging (Android) |
| Database | MongoDB (native driver) — accounts and stats, game and tournament records, reports, admin data, and games in progress |
| Security | Content-Security-Policy and HSTS headers, Joi input validation, rate limits, bcryptjs |
| Testing | Vitest (web), Jest (server), XCTest and XCUITest (iOS and macOS), JUnit and Compose UI tests (Android) |
| Deployment | Railway.app |

## Getting Started

### Prerequisites
- Node.js 26 (`.nvmrc`)
- MongoDB (local or Atlas)
- Xcode 27.2+ (for the iPhone, iPad and Mac app; the Mac app runs on macOS 26 or later)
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

`iOSClient/BABOnline.xcodeproj` builds the iPhone and iPad app and the Mac app ("macOS Client" below) from one scheme, `BABOnline`. Open it in Xcode 27.2 or later, select an iPhone or iPad (iOS 17+), and build. A build in the simulator talks to `http://localhost:3000` (Debug: launch argument `-serverURL http://localhost:<port>` for another local server); on a device it talks to `https://babonline.io`. Command-line compile check (no signing):

```bash
xcodebuild -project iOSClient/BABOnline.xcodeproj -scheme BABOnline \
  -destination 'platform=iOS Simulator,name=<simulator>' -derivedDataPath /tmp/bab-dd \
  CODE_SIGNING_ALLOWED=NO build
```

The project layout, tests, screenshots and design notes are in [docs/ios-development.md](docs/ios-development.md). Releasing for iPhone, iPad and Mac (versions, upload, update gates, privacy manifest, what each build carried) is in [docs/ios-releases.md](docs/ios-releases.md).

### macOS Client

The Mac app is native SwiftUI and SpriteKit on the same targets as the iOS app: not a separate target, not Mac Catalyst, and not the iPad app running on a Mac. It needs macOS 26 or later. In Xcode, pick the `BABOnline` scheme and My Mac, and build. A Debug build talks to `http://localhost:3000` (launch argument `-serverURL http://localhost:<port>`, or Settings > Advanced, a Debug-only pane, for another local server) and has its own bundle id, `com.bab-online.BABOnline.dev`, so it shares no keychain entry or microphone permission with an installed copy; a Release build talks to `https://babonline.io`. Command-line compile check (no signing; an unsigned build can sign in but cannot keep the session):

```bash
xcodebuild -project iOSClient/BABOnline.xcodeproj -scheme BABOnline \
  -destination 'platform=macOS' -derivedDataPath /tmp/bab-dd \
  CODE_SIGNING_ALLOWED=NO build
```

- **Code**: every shared Swift file compiles for both platforms. Mac-only code is in whole-file `#if os(macOS)` files named `*+macOS.swift` (the platform seams are in `iOSClient/BABOnline/Platform/`) or in `#if os(macOS)` blocks. CI's `scripts/check-apple-platform.js` keeps UIKit and AppKit out of shared files.
- **Playing on a Mac**: a click plays a card (Settings > Table can make it click to lift, click again to play), and the table can be played by keyboard alone: arrows and Return or Space in the hand, a digit (or B for a bore) and Return to bid, M to mute. The menus hold the game's actions with shortcuts, for example New Game (⌘N), Ready (⌘R), Add Bot (⌘B), Review Won Tricks (⌘T), Exit Game (⌘⌫) and Show Chat (⌥⌘I). Settings (⌘,) has Profile, Account, Table, Sound & Voice and Notifications panes; Stats, Game History, Players and, for admins, Admin open in their own windows. The score sits in the window's toolbar (a click opens the scorecard), and hovering one of your team's won tricks shows its cards. When the app is not in front, the Dock icon bounces when the game needs you; notifications are optional.
- **Tests**: the unit tests also run on the Mac (`xcodebuild test ... -testPlan BABOnline -destination 'platform=macOS'`). The macOS UI tests (the `BABOnlineUI-macOS` test plan) move the real pointer and type on the real keyboard, so `iOSClient/scripts/mac-ui-tests.sh` refuses to run them outside a virtual machine. CI's `apple.yml` builds the Mac and iOS Simulator apps and runs the macOS unit tests on pull requests that touch the Apple app.
- **Releasing**: iPhone, iPad and Mac share one App Store record and the project's one version and build number (the server's update gate reads the Mac's build like the iOS app's). The Mac archive and upload are in [docs/ios-releases.md](docs/ios-releases.md), "The Mac".
- **Design notes**: `iOSClient/CLAUDE.md` ("macOS app") and `docs/claude/mac-app.md`, `mac-table.md`, `mac-lobbies.md` and `mac-testing.md`.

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
- **CI**: the `android` job builds and tests it when its inputs changed: `androidClient/`, `contract/` or the web files it reads (`scripts/ci-android-gate.sh`, `scripts/ci-android-*.sh`).
- **Notifications**: a build without Firebase settings works, with its notifications switch unavailable. `androidClient/RELEASE.md` says how to supply them; never commit them.
- **Releasing** (Google Play): `androidClient/RELEASE.md`. Pass `-PversionCode=<N>`, one higher for every upload (an upload build without it fails); the server's Android update gate reads it ([docs/ios-releases.md](docs/ios-releases.md), "Update gates"). Never change the `User-Agent`, the `bab_online_prefs` preferences or the Keystore alias: installed apps would be signed out or could no longer be recognised.

### Environment Variables

```bash
NODE_ENV=development
MONGO_URI=mongodb://localhost:27017
# Database name (optional, default babonline). A database in MONGO_URI's path is not used for data
DB_NAME=babonline
# Voice TURN (optional; both or neither; never logged). Unset = STUN only
CLOUDFLARE_TURN_KEY_ID=...
CLOUDFLARE_TURN_API_TOKEN=...
# Tournament voice through Cloudflare Realtime (optional; docs/claude/voice.md)
VOICE_SFU=tournament
CF_SFU_APP_ID=...
CF_SFU_APP_SECRET=...
# Game notifications to the apps (optional; unset = none sent; docs/claude/server-push.md)
APNS_KEY=...
APNS_KEY_ID=...
FCM_SERVICE_ACCOUNT=...
# Grade finished games for the skill rating in the background (on unless off)
BAB_RATING=on
```

Never commit a key. `.env` is git-ignored; production's values are Railway service variables.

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
│   │       ├── kit/, cut/             # Shared buttons, inputs, modals, toasts; the Cut for a buck ring
│   │       ├── components/            # GameLog, ScoreModal, Scorecard, GameNotes, AssistCard, Badges, LobbyNav, VoiceChatUI, ...
│   │       └── screens/               # SignIn, Register, MainRoom, lobbies, profile, leaderboard, records, player search, game history, admin
│   ├── styles/
│   │   └── *.css                      # tokens.css (generated), table, screens, kit, components
│   ├── assets/                        # Pictures, badges, fonts, icons, sounds (the cards are drawn in code)
│   ├── vite.config.js                 # Vite build configuration
│   ├── tokens/                        # Design tokens (tokens.json)
│   ├── index.html                     # The game page
│   └── reset.html                     # The password reset page
├── iOSClient/                         # The Apple app: iPhone, iPad and Mac
│   ├── BABOnline.xcodeproj            # One project and one app target for iOS and macOS
│   ├── BABOnline/                     # App sources (SwiftUI + SpriteKit); files named *+macOS.swift are Mac-only
│   │   ├── BABOnlineApp.swift         # App entry point: the main window, plus the Mac's Settings and other windows
│   │   ├── ContentView.swift          # Root view switch and the launch splash
│   │   ├── App/                       # App graph, app delegates, the Mac's menus and extra windows
│   │   ├── Platform/                  # Code that differs between iOS and macOS (*+iOS.swift, *+macOS.swift)
│   │   ├── Constants/                 # Card and layout constants; SocketEvents (generated)
│   │   ├── Extensions/, Utils/        # Small helpers, sounds, haptics
│   │   ├── Generated/                 # Theme and TableSnapshot (generated)
│   │   ├── Resources/                 # Images, the iOS and Mac app icons, sounds
│   │   ├── Rules/                     # Legal cards, bid totals, hand strength scale
│   │   ├── Voice/                     # Voice chat: direct calls and SFU
│   │   ├── Debug/                     # Fixture screens and probes for UI tests
│   │   ├── Models/                    # Cards, chat, lobbies, players, profiles, badges, records, tournaments
│   │   ├── Networking/
│   │   │   ├── SocketService.swift    # Socket.IO connection management
│   │   │   ├── Emitters/              # Auth, Chat, Game, Lobby, Tournament, Profile, Leaderboard, Voice, Safety emitters
│   │   │   └── Handlers/              # The matching socket handlers, plus Records and Admin
│   │   ├── State/                     # One state object per area; Table/ has the table reducer and its rules
│   │   ├── SpriteKit/
│   │   │   ├── GameSKScene.swift      # Main game scene (touch on iOS; click, hover and keys on the Mac)
│   │   │   ├── Managers/              # Card, Trick, Bid, Opponent, Effects managers
│   │   │   └── Nodes/                 # CardSprite, HandNode, TrickArea, BidBubble, etc.
│   │   └── Views/
│   │       ├── Admin/, Profile/       # Admin panel; profiles and game history (Admin and Game History are windows on the Mac)
│   │       ├── Auth/                  # SignInView, RegisterView
│   │       ├── Components/            # ConnectionStatusToast, SafetyMenus (report/block)
│   │       ├── Game/                  # GameContainerView, BidOverlay, DrawPhase, GameEnd, GameLog, ScoreBar
│   │       ├── GameLobby/             # GameLobbyView, LobbyChatView, LobbyPlayerRow
│   │       ├── MainRoom/              # Main room, chat, games list, players, stats, account settings
│   │       ├── Settings/, Stats/      # Mac only: the Settings window; the Stats window (leaderboard, records)
│   │       └── Tournament/            # Lobby, players, chat, scoreboard, pairings, results, Cut for a buck
│   ├── BABOnlineTests/, BABOnlineUITests/  # Unit and UI tests (test plans: BABOnline, BABOnlineUI, BABOnlineUI-macOS)
│   ├── macOS/                         # The Mac build's WebRTC bridging header
│   └── scripts/                       # Screenshot tools (iOS, Mac), the Mac UI test runner
├── androidClient/                     # Android client (Kotlin + Jetpack Compose)
│   ├── RELEASE.md                     # Google Play release steps
│   └── app/src/main/java/com/babonline/android/
│       ├── BabApplication.kt          # App graph: stores, socket, voice
│       ├── MainActivity.kt            # Root screen switch, sheets, update screen
│       ├── contract/                  # SocketEvents.kt
│       ├── model/                     # Card, table, room, profile, game history, admin models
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
│   │   ├── GameState.js               # One game's state and its phase machine
│   │   ├── SeatState.js               # Who controls each seat and whether its player is there
│   │   ├── GameManager.js             # Main room, lobbies, games and tournaments
│   │   ├── TournamentState.js         # Per-tournament state + round management
│   │   ├── rules.js                   # Pure game logic functions
│   │   ├── pacing.js                  # Table delays and bot think times
│   │   ├── ...                        # Scorecard, game history, badges, Cut for a buck, Get Your Bid
│   │   ├── assist/                    # Bid and play advice (/help) and the tutorial
│   │   ├── persist/                   # Saved live games, kept across a deploy
│   │   ├── rating/                    # Skill rating: grades finished games in the background
│   │   └── bot/                       # Bot player system
│   │       ├── BotPlayer.js           # Bot player class with card memory
│   │       ├── BotController.js       # Bot lifecycle and personality hooks
│   │       ├── BotStrategy.js         # AI strategy (contract-aware, card-counting)
│   │       ├── personalities.js       # Personality registry (bid + play styles)
│   │       ├── bidModel.js, playSearch.js  # Fitted bid tables; endgame card search
│   │       ├── playOut*.js            # Play-outs for the 12- and 13-card hands, in worker threads
│   │       ├── sim/                   # Bot-vs-bot simulation harness (npm run sim)
│   │       └── __tests__/             # Strategy tests + legality fuzz suite
│   ├── socket/
│   │   ├── index.js                   # Socket event routing
│   │   ├── authHandlers.js            # Auth events + account deletion
│   │   ├── mainRoomHandlers.js        # Main room & lobby browser
│   │   ├── queueHandlers.js           # Socket disconnects
│   │   ├── lobbyHandlers.js           # Game lobby events
│   │   ├── gameHandlers.js            # Game events
│   │   ├── seatLifecycle.js           # Seat changes: disconnect, rejoin, lazy, resign, leave
│   │   ├── reconnectHandlers.js       # Reconnection logic
│   │   ├── chatHandlers.js            # Chat events
│   │   ├── profileHandlers.js         # Profile, leaderboard and records events
│   │   ├── tournamentHandlers.js      # Tournament lifecycle events
│   │   ├── safetyHandlers.js          # Report / block / unblock users
│   │   ├── upgradeGate.js             # Update screen for old app builds
│   │   ├── validators.js              # Joi validation schemas
│   │   ├── errorHandler.js            # Handler wrappers
│   │   ├── rateLimiter.js             # Per-socket rate limiting
│   │   └── ...                        # Voice, hints, play again, bid timer, game history and notes, private lobbies, renaming, notifications, admin
│   ├── push/                          # Game notifications: who gets one, APNs and FCM senders
│   ├── voice/                         # Voice rooms, TURN credentials, SFU, Same room
│   ├── admin/                         # Admin panel and account tools
│   ├── avatar/                        # Profile pictures
│   ├── demo/                          # Ambient bot activity
│   ├── testUtils/                     # Test helpers
│   ├── routes/
│   │   └── ...                        # Legal and support pages, account deletion page, app links, health, avatars, password reset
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
│   ├── ios-*.md, admin.md, avatars.md # iOS development, App Store releases (iOS and Mac), admin, pictures
│   ├── BACKLOG.md                     # Known issues and ideas
│   ├── claude/                        # Detailed design notes, by area (server, web, iOS, Mac, voice)
│   └── todos/                         # Early improvement plans (out of date)
├── scripts/
│   └── ...                            # Build tools (tokens, sounds, icons, badges, avatars), admin and backup scripts, CI checks, live test harnesses
├── sounds-src/                        # Source samples of the sound effects
├── .github/
│   └── workflows/
│       ├── ci.yml                     # Every pull request and push to main: Jest, Vitest, source checks, boot checks; the Android build when its inputs changed
│       └── apple.yml                  # Pull requests that touch the Apple app: macOS and iOS builds, macOS unit tests (Mac UI tests on a manual run)
├── .railway/railway.ts                # Railway service settings (deploys wait for CI)
├── package.json
├── docker-compose.yml, Dockerfile.local  # Local server and MongoDB in Docker
└── .env.example
```

## Development

```bash
# Start the server; it restarts when a file changes (the web page is the last build)
npm run dev

# Start the server without the file watcher (production runs the same command
# with NODE_ENV=production)
npm start

# Run the server and contract tests (Jest; the few tests that need a real
# MongoDB skip when no local mongod answers)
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
# tokens.css / tokens.js and the Apple app's Generated/Theme.swift (iPhone, iPad
# and Mac; the Android app's theme/BabTokens.kt is kept in step by hand)
# (tokens:check fails when a generated file is stale or a contrast pair fails)
npm run tokens

# Regenerate the schema, the web and Swift event names and the Swift snapshot after
# editing contract/src (contract:check fails when stale; the Android app's Kotlin
# is kept in step by hand, see contract/README.md)
npm run contract:gen

# Rebuild the sound effects (macOS: afconvert, plus python3 with numpy) after
# editing scripts/build-sounds.py or sounds-src/: writes client/assets/sounds/
# and iOSClient/BABOnline/Resources/Sounds/ (sounds:check fails when stale; copy
# changed files to androidClient/app/src/main/assets/sounds/ by hand)
npm run build:sounds

# Race check: the chaos, tournament, hardening, pacing and restore suites with
# every pacing delay at 0 (CI runs it)
npm run test:race

# Longer contract run: 1500 chaos seeds plus the tournament, contract and
# restore suites (about 5 minutes)
npm run test:contract

# Re-record the game fixtures in contract/fixtures/ (v2, shoulder, pairings, cut)
# from real server games; the web, Apple and Android tests read them
npm run contract:fixtures

# Re-record the event logs the Apple app's unit tests replay
# (iOSClient/BABOnlineTests/Fixtures/events/)
npm run ios:fixtures

# Apple platform check (CI runs it): UIKit and iOS-only API only in code the Mac
# build skips, AppKit only in code the iOS build skips
node scripts/check-apple-platform.js
```

The web cards are drawn at runtime (`client/src/phaser/cards/`, a port of the
Apple app's `CardTextureGenerator`) into one atlas at the device pixel ratio; there is
no card art to build.

The server always listens on port 3000 (`http://localhost:3000`); the `PORT` variable does not change it.

**Ambient bot activity**

- In production the server can run one bot-vs-bot game (spectatable from the main room) and seeds the global chat with bot-persona messages, so an app reviewer never lands in an empty room. Only the accounts below see either.
- Control with `AMBIENT_BOTS=true|false` (default: on in production, off in development).
- The bot chat lines are shown only to the accounts in `AMBIENT_CHAT_USERS` (comma list, ignoring case; default the review account; `*` everyone, `none` nobody); everyone else sees a humans-only main-room chat. What those accounts write in the main room is shown only to them, and a game they start sends no notification (neither applies with `*` or `none`).
- The bot game follows the same list: only those accounts see it in the games list, can spectate it, or cause one to start (once nobody from the list has been in the main room or watching for 10 minutes, the running game plays to its end and no new one starts).

## How to Play

1. **Sign up/Sign in** - Create an account (auto-logs in) or log in
2. **Main Room** - Chat with everyone, join or watch a game, or start one with **New Game** (Back Alley Bridge, Get Your Bid or a tournament). The "N online" button opens **Players**: who is online, and search for any player's profile
3. **Game Lobby** - Chat and click "Ready". A lobby holds up to 8 people: the first 4 to tap Ready play (3 in Get Your Bid) and the rest watch. The host can turn on **Rotate partners**, so repeat games with the same four players change the partners
   - Click "+ Add Bot" ("Add Bot" in the apps) to fill empty seats with bots, each a different character (in Get Your Bid they all play the same way)
   - Bot names are hidden in lobby and revealed at game start
   - Personalities: Mary (balanced), Sharon (conservative), Danny (calculated risk-taker), Mike (overconfident), Zach (adaptive)
   - Click "✕" next to a bot to remove it before it is ready; bots ready up by themselves once the lobby is full and someone taps Ready
   - On the web the host can rename the lobby (the pencil beside its name) and turn on **Make lobby private**. A private lobby and its game are left out of the main room's lists. Others get in with the password the host types, through **Join private game** in the main room; once the game has started, that lets them watch it
   - On the web, the game and tournament lobby headers also have the main room's Leaderboard, Players ("N online") and profile buttons
4. **Draw Phase** - Everyone draws a card: the two highest are partners and the highest deals first (in Get Your Bid there are no partners). In a tournament, or after the first game with Rotate partners, the teams are already set and the draw decides seats and who deals first
5. **Bidding** - Bid on how many tricks your team will take
6. **Play** - Take turns playing cards, following suit when possible
   - On the web and the Mac a click plays a card. On iPhone, iPad and Android a tap lifts it and a second tap plays it (the Mac can work this way too: Settings > Table)
   - On the web and the Mac you can also play from the keyboard: a digit (or B for a bore) picks a bid and Return sends it, the arrow keys move along your hand and Return plays the card
   - The suits have four colors, so they are easy to tell apart: spades black, hearts red, diamonds blue, clubs green
   - On the web and the Mac, point at your team's won tricks to see them again (on the Mac also Game > Review Won Tricks, ⌘T)
7. **Score** - Points come from your bids and the tricks you took. The score bar opens a **Scorecard** of every hand
8. **Play again** - After a casual game, **Return to Lobby** takes the same group back to their lobby; people who were watching the game come along too, while the lobby has room

### Voice, advice and history

- **Voice chat** works in game lobbies, at the table and in tournament lobbies whenever another person is there. You start muted until you first tap the mic.
- **Same room**: if some of you sit together, voice chat can echo or squeal. Open the voice panel and turn on **Same room** for the people beside you: your devices stop playing each other's voices, and everyone else still hears you all.
- **Game notifications** (iPhone, iPad, Mac and Android): turn on **Notify me when someone starts a game** in the app's settings (on the Mac, Settings > Notifications). It is off by default, for this device only, and you get at most one every 5 minutes, only while you are not online. Private lobbies send none. **Send a test notification** checks that it works.
- **Advice**: on your turn, tap the lightbulb or type `/help` to see what our strongest bot would do. You get 3 free uses a game (unlimited if bots were added to the game). From the 4th use, or with the tutorial on, a win counts as a bot game for you.
- **Tutorial**: tips and advice on your turns; after the 2-card hand, only for the trickier choices. It starts by itself in a new account's first game (not at a tournament table); the tutorial button or `/tutorial` turns it on or off. Get Your Bid has no advice or tutorial.
- **Game History** (in your account page; on the Mac its own window, from View > Show Game History, ⌘Y, or Settings > Profile): read back your finished games card by card, if they started with four people (games from before this feature are not listed).
- **Game notes** (web): the players of a game kept in Game History can leave short notes on its results screen; the others see them as they are added, and Game History shows them below the game's scorecard.

### Mid-Game Commands

Type these in the game log chat input (autocomplete appears when you type `/`):

| Command | Effect |
|---------|--------|
| `/help` | Suggests a bid or a card on your turn, with a reason. Only you (and anyone watching your hand) see it; the table sees that you asked. |
| `/tutorial` | Turns the tutorial on or off (the table is told). |
| `/lazy` | A bot plays for you until you come back. You stay and watch your seat. |
| `/active` | Take back control from the bot. The **Take back control** button at your seat does the same. |
| `/leave` | A bot takes your seat for good (no rejoin) and you go back to the main room (or, at a tournament table, the tournament). If no other player is at the table or can come back, the game ends instead (at a tournament table you then score your team's running score or 0, whichever is lower, for that round). |

On the Mac the Game menu has Ask a Bot for Advice (⌘/), Tutorial, and Exit Game… (⌘⌫), which asks first and then does what `/leave` does.

### Spectating

Click **Spectate** on a game in progress in the main room. You see the tricks, bids, scores and chat, and can chat; in a casual game you can use voice too.

You also watch one player's hand over their shoulder (read-only), with any advice they get. Tap or click another player's picture to switch, or **Table view** to see no hand. The table can see who is watching whose hand. Type `/leave` to stop watching.

### Disconnection & Resignation

If a player disconnects, they have 60 seconds to return. After that, any remaining player can replace them with a bot; a replaced player who comes back watches their seat and can press **Take back control** (or type `/active`) to take it back.

The game ends early at once if every player leaves for good, and after 60 seconds if every player is disconnected. A casual game whose players can all still come back (for example you plus three bots) waits 15 minutes, unless bots were already playing every player's seat.

At a casual table with other people, a bot takes over for a player who sits on their turn for 90 seconds, until they press **Take back control** (or type `/active`). Alone with bots you can take as long as you like to play a card. At a tournament table the other players get the "Replace with Bot" prompt instead, and it goes away as soon as the idle player acts.

### Bid timer

If you have not bid 10 seconds into your bidding turn, a 30-second timer starts: everyone at the table hears some "thinking music" and you see a countdown on your bid panel. When it runs out, you bid 0 (or 1 in Get Your Bid when 0 is your Forbidden Bid; "<name> ran out of time." in the game log); a bid at any time stops it. It applies in every game, casual and tournament, and only to players (bots bid at once). Running out twice in a row without bidding or playing a card yourself counts as idle: at a casual table a bot takes over your seat (press **Take back control** to return); at a tournament table the other players are offered to replace you. A solo game (you plus three bots) just bids 0 for you.

### Tournaments

Create a tournament from the main room to compete across 1 to 5 rounds (the host picks, 4 by default) of planned games:

1. Click **New Game → Tournament** — opens a tournament lobby (unbounded player count)
2. Other players click **Join** on the tournament listing in the main room (joining is only open before the tournament starts)
3. The host picks the number of rounds (1 to 5) and can rename the tournament (the pencil beside its name; **Rename…** on the Mac); all players ready up, then the host clicks **Begin Tournament**
4. Players are divided into tables of 4 (bots fill empty seats). Partners rotate, so you play with the same partner twice only when it can't be avoided, and everyone sees the pairings
5. Play a normal game — when it ends, click **Return to Tournament** to see the scoreboard
6. Ready up again for the next round; after 2 minutes the host can start without players who are not ready, who sit that round out
7. After the last round, the player with the highest cumulative score wins (ties produce co-winners)
8. Then **Cut for a buck**: everyone still connected draws a card each round and the lowest is out (suits don't count, ties all go out, a full tie redraws) until one player is left. It does not change who won the tournament (see [docs/RULES.md](docs/RULES.md))

Your round score is your team's final score in that round's game. If you sit a round out, you score that round's lowest; if you arrive late, each round you missed gets a random score from the middle of that round (the best and worst 20% left out). If you disconnect after the tournament has begun, your scores are kept and you rejoin when you reconnect; before it begins, disconnecting takes you out, but you can join again. From the tournament lobby you can **Watch** the tables still playing. Final standings stay up for about 10 minutes, and profiles keep your tournament results.

### Stats, records and skill rating

**Stats** (the Leaderboard button on the web) has two views: the **Leaderboard**, which sorts by any column, and **Records**, with the best results of all time, this year and this month.

Stats and profiles count **all games** by default. The filter on the Stats page and the switch on a profile can show only:

- **Human games**: no added bot, and no bot in place of a disconnected player, at the table at the end. A player who used `/lazy` still counts as human.
- **Bot games**: solo games, tournament tables with filler bots, games that end with a bot in place of a disconnected player, and your wins with more than 3 `/help` uses or the tutorial.

The choice is remembered on your device. Get Your Bid games are not counted. The oldest bot games were never kept.

The leaderboard's **Rating** column measures how well you bid and play, not how often you win:

- Each bid and card you chose is compared with what the Mary bot, our strongest, would do from your seat, knowing only what you could see. The difference is how much it changed your team's chance to win.
- Good or bad cards, who won, and your partner's mistakes don't count.
- The Mary bot is 1500 by definition. "1464 ±41" means a rating of 1464, 95% sure to be within 41 points. Hover over a rating (web, Mac), tap it (iPad, or a tablet's browser) or open the player's row (iPhone, Android) to see what it means in games won.
- A first rating takes 30 games, with people or bots; until then the column says how many are left ("8 to go"). It is the same whichever games the filter shows.
- Moves a bot or the bid timer made for you, moves made after `/help` or with the tutorial on, Get Your Bid games, and games from before their cards were saved don't count.

How it is worked out, and how it was tested: [docs/claude/server-records.md](docs/claude/server-records.md), "Skill rating", and [server/game/bot/sim/README.md](server/game/bot/sim/README.md).

### Badges

Players earn **badges** for things that happen in human games (with two exceptions). A message tells you when a game earns you a new one, and profiles list the badges a player has earned, on the web and in the iOS, Mac and Android apps. The rest are a surprise: the game has no list of them, on purpose. To look at another player's, open their profile from the leaderboard, the **Players** search or a seat at the table.

A few badges can be awarded for games played before badges existed: `node scripts/backfill-badges.js` lists them, and `--apply` awards them after asking.

### Safety & Account Management

- The server masks profanity in all chat, game notes, and lobby and tournament names, and refuses it in usernames.
- **Report or block any player** from their profile, or in the iOS and Android apps by long-pressing a chat message (on the Mac, right-click a chat message or a player's seat). Blocking hides that player's messages everywhere, on all your devices. Unblock from their profile, or under **Blocked Players** in your profile's Settings on the web, or **Blocked Users** in the apps' account settings (on the Mac, Settings > Account).
- **Sign out, change password, delete account**: on the web, your profile's Settings view; in the iOS and Android apps, the gear button in the main room; on the Mac, Settings > Account (also the main room's gear, or ⌘,). Account deletion asks for your password, removes the account and stats at once, replaces your name in past games, and keeps the username reserved for 30 days. You can't delete it during a game or a tournament.
- Help and legal pages on the site: `/privacy`, `/terms`, `/support`, `/delete-account`.

### Admin

Admins get an **Admin** entry: on the web in their profile's Settings view (Account group), in the iOS, Mac and Android apps in the main room (on the Mac it opens an Admin window). It lists players (with password reset links, rename, sign out everywhere, delete), merges duplicate accounts, handles reports, and shows who is an admin and the audit log. How each action works, and how to make the first admin, is in [docs/admin.md](docs/admin.md).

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
Mac Client (SwiftUI/SK)  ←→ Socket.IO ←↗
Android Client (Compose) ←→ Socket.IO ←↗
```

### Server Architecture

The server uses a modular architecture with clear separation of concerns:

- **GameManager** - Singleton managing the main room, lobbies, active games and tournaments
- **GameState** - Encapsulated state for each game instance (includes resignation, lazy mode, and spectator tracking)
- **TournamentState** - Per-tournament state managing players, rounds, scoring, and game distribution
- **Deck** - Card deck with Fisher-Yates shuffle
- **rules.js** - Pure functions for game logic (testable)
- **BotController / BotStrategy** - AI bot system: contract-aware card play (bore execution/defense, set denial), card-counting trick play, hand-size-aware bidding, card memory, a search of the possible deals when few cards are left, play-outs of sampled deals on the 12- and 13-card hands (in worker threads), and in-game chat. Five personalities layer measured bid/play variations over the optimal "Mary" baseline; strategy changes are benchmarked with the simulation harness (`npm run sim`) against a frozen snapshot
- **Skill rating** (`game/rating/`) - A background worker replays each finished game and grades every bid and card a player chose against the Mary bot's
- **Game notifications** (`push/`) - A new lobby notifies the players who asked for it and are not online, through APNs and FCM
- **Socket handlers** - Organized by domain (auth, main room, lobby, play again, game, chat and /help, profile, game history, reconnect and snapshots, tournament, voice and SFU, notifications, safety, admin)
- **Live persistence** (`game/persist/`) - With `LIVE_PERSIST=write` or `on` (default `off`), live games and tournaments are saved to MongoDB while they run; with `on`, a server that stops for a deploy (or crashes) hands them over, and the next server picks them up and plays on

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

### Apple Client Architecture (iPhone, iPad and Mac)

One Xcode project and one multiplatform app target build the iPhone, iPad and Mac apps from the same sources: SwiftUI for the screens, SpriteKit for the table. The Mac app is a native macOS app (macOS 26 and later), not Mac Catalyst or the iPad app running on a Mac.

- **SwiftUI Views** - Screen navigation, overlays (bid, score, draw phase, game end, disconnect banner)
- **GameState / TableReducer** - Table events go through a pure reducer into published state
- **SpriteKit GameSKScene** - The table, redrawn from that state after every change (no Combine subscription to GameState)
- **SK Managers** - Draw one part of the table each, like the web client's Phaser managers (SKCardManager, SKTrickManager, etc.)
- **State Objects** - `@Published` properties on ObservableObject classes, made once by `AppGraph` and injected as `@EnvironmentObject` into every window
- **SocketService** - One Socket.IO connection per app; when the app comes back after the keep-alive (iOS) or after more than 30 s asleep or away (Mac), `resumeAfterKeepAlive()` keeps a connection that answers a round trip and otherwise builds a new one (`forceReconnect()`)
- **Emitters / Handlers** - Static emitter methods and handler classes matching the web client's socket event structure
- **Design tokens** - `Generated/Theme.swift` is generated from the web's `client/tokens/tokens.json` by `npm run tokens`; never edit it by hand ([docs/ios-development.md](docs/ios-development.md))
- **Platform seams** - Every shared file compiles for both systems. UIKit and AppKit stay in whole-file `Foo+iOS.swift` / `Foo+macOS.swift` files, `#if os(...)` branches, or `Platform/` (`AppPresence`, `KeepAlive`, `Pasteboard`, `TurnAttention`); CI checks this (`scripts/check-apple-platform.js`)

Mac only (the `+macOS.swift` files and `#if os(macOS)` code):

- **App shell** - One main window that uses the iPad's regular layouts, a menu bar with keyboard shortcuts (`BABCommands`), a Settings window (Profile, Account, Table, Sound & Voice, Notifications), and Stats, Game History, Players and Admin windows where iOS uses sheets (`MacAuxWindows`)
- **Table input** - Mouse clicks and hover on the same SpriteKit scene (by default a click plays a card, where iOS lifts it first and plays it on a second tap; Settings > Table can change it), a right-click seat menu, and keyboard play (arrows and Return or Space in the hand, a digit or B and Return to bid, M to mute)
- **Table window** - The score sits in the window toolbar, and the game log and chat in an inspector beside the table
- **Presence** - `AppPresence` follows sleep, the screen lock and user switching instead of the scene phase; App Nap is held off in a lobby, at a table or in voice (`AppNapGuard`); the Dock icon bounces (and, if turned on, a notification appears) when the game needs you and the app is not active
- **Voice** - Follows the Mac's default input and output devices (CoreAudio)
- **clientHello** - Says `client: "macos"` with the same caps as iOS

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
| `joinMainRoom` / `mainRoomChat` | Enter the main room (open lobbies, games in progress, who is online) / send main room chat |
| `createLobby` / `joinLobby` | Open a lobby (optional `name`; `mode: "gyb"` for Get Your Bid) / join one from the main room |
| `playerReady` / `playerUnready` | Mark ready / not ready in a lobby |
| `lobbyChat` | Send lobby chat message |
| `leaveLobby` | Leave lobby before game starts |
| `addBot` | Add bot player to lobby |
| `removeBot` | Remove bot from lobby |
| `draw` | Draw card during draw phase |
| `playerBid` | Submit bid |
| `playCard` | Play a card |
| `chatMessage` | Send in-game chat (also handles `/lazy`, `/active`, `/leave`, `/help`, `/tutorial`) |
| `rejoinGame` | Reconnect to game after disconnect |
| `requestSnapshot` | Ask for the whole table again (after a missed event or time away); answered by `stateSnapshot` |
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
| `tournamentReady` / `tournamentUnready` | Mark ready / not ready in the tournament lobby |
| `setTournamentRounds` | Pick the number of rounds, 1 to 5 (host only, before Begin) |
| `beginTournament` | Start round 1 (host only) |
| `beginNextRound` | Start the next round (host only) |
| `returnToTournament` | Return to tournament lobby after game |
| `tournamentChat` | Send tournament lobby chat |
| `cancelTournament` | End the tournament (host only) |
| `deleteAccount` | Permanently delete account (password re-confirm) |
| `reportUser` | Report a user (stored for review) |
| `blockUser` / `unblockUser` | Manage personal block list |
| `searchPlayers` | Search players by name |
| `getGameHistory` / `getGameDetail` | List finished games / read one back |
| `watchHand` | Watch a player's hand over their shoulder |
| `setPushDevice` / `testPush` | Turn game notifications on or off for this device / send it a test one |
| `voiceOffer` / `voiceAnswer` / `voiceIceCandidate` | Set up a direct voice call (tournament lobby voice uses the `sfu*` events) |

| Server → Client | Description |
|-----------------|-------------|
| `signInResponse` / `signUpResponse` / `restoreSessionResponse` | The result of signing in, signing up or restoring a session |
| `mainRoomJoined` | The main room: open lobbies, games in progress, tournaments, who is online, chat |
| `lobbiesUpdated` | The main room's lists changed |
| `lobbyCreated` | Joined lobby with player list |
| `playerReadyUpdate` | Player ready status changed |
| `lobbyMessage` | Lobby chat message received |
| `lobbyPlayerJoined` / `lobbyPlayerLeft` | Someone joined or left your lobby |
| `allPlayersReady` | Every seat is ready, the game is starting |
| `startDraw` | Draw phase begins |
| `playerDrew` | Player drew a card (visible to all) |
| `teamsAnnounced` | Teams announced after draw |
| `gameStart` | Game begins with hand dealt |
| `bidReceived` | Player bid received |
| `doneBidding` | Bidding finished; who leads the first trick |
| `cardPlayed` | Card was played |
| `actionRejected` | Your bid or play was refused (`reason`), with the table to roll back to |
| `trickComplete` | Trick finished |
| `handComplete` | Hand finished |
| `updateTurn` | Turn changed |
| `chatMessage` | An in-game chat line (players and spectators) |
| `gameLogEntry` | A line for the game log |
| `gameEnd` | Game finished with final scores |
| `abortGame` | The game was stopped before its end (`reason`) |
| `lobbyReturn` | After a casual game, the server put you back in a copy of its lobby (play again); the results stay up until you go back to it |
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
| `leaderboardResponse` | Leaderboard data, with each player's skill rating |
| `tournamentCreated` | Tournament created, show lobby |
| `tournamentJoined` | Joined tournament, show lobby |
| `tournamentSettingsUpdated` | The host changed the number of rounds or renamed the tournament (`{totalRounds, by, name?}`) |
| `tournamentRoundStart` | Round started, games being created |
| `tournamentGameAssignment` | Player assigned to a game |
| `tournamentGameComplete` | A game in the round finished |
| `tournamentRoundComplete` | All games in round finished |
| `tournamentComplete` | Tournament finished, final results (`winners[]` includes ties) |
| `tournamentCancelled` | The host ended the tournament |
| `pushDevice` / `testPushResult` | Whether notifications are on for this device / how the test went |
| `deleteAccountResponse` | Account deletion result |
| `reportUserResponse` | Report acknowledgement |
| `blockListUpdated` | Current block list after block/unblock |
| `serverError` | A request was refused or failed (`code`: rateLimit, validation, server, rejected) |
| `updateRequired` | This app build is too old: show the update screen (`{message, url}`) |
| `serverShutdown` | The server is restarting for a deploy; the client reconnects by itself |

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

The compose file also publishes MongoDB on port 27017 (stop a local mongod first) and runs the app with `NODE_ENV=development`.

## Credits

Sound effects: Casino Audio by Kenney (kenney.nl), CC0. The samples used are in
`sounds-src/kenney-casino-audio/` with the pack's License.txt; the chimes, the
game-end brass (the win fanfare and the losing trombone) and the bid timer's
tune (an original composition) are synthesized by `scripts/build-sounds.py`.

Web card font: a subset of Arvo Bold by Anton Koovit, SIL Open Font License 1.1
(`client/assets/fonts/OFL.txt`).
