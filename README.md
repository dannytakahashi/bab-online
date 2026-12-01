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

#### iOS project layout

The committed `iOSClient/BABOnline.xcodeproj` is the only source of project configuration (signing team, bundle id, versions, entitlements, Info.plist keys, Swift packages). There is no XcodeGen or other generator. Change settings in Xcode or in `project.pbxproj`, and commit the result.

- `iOSClient/BABOnline/` is a **folder synchronized with the BABOnline target** (Xcode 16 `PBXFileSystemSynchronizedRootGroup`, project format `objectVersion = 77`). To add Swift files, folders or asset catalogs, put them under that folder. They are part of the app with no project-file edit.
- Every file in that folder becomes a target member by type. `.swift` files are compiled, and anything else (asset catalogs, JSON, images, even a stray `README.md`) is copied into the app bundle. To keep a file out of the target, put it outside `iOSClient/BABOnline/` (like `iOSClient/generate_icon.swift`), or untick its Target Membership in Xcode's File inspector. That adds it to the folder's exception set.
- `Info.plist` is in that exception set (`membershipExceptions` of the `PBXFileSystemSynchronizedBuildFileExceptionSet`); keep it there. It is used through `INFOPLIST_FILE`. `BABOnline.entitlements` is used through `CODE_SIGN_ENTITLEMENTS`; Xcode 27 keeps a `.entitlements` file out of the bundle on its own, and removed it from the set when "Update to recommended settings" ran (build 11; that archive has no entitlements file in the app).
- Swift packages: socket.io-client-swift (up to next major from 16.1.1) and stasel/WebRTC (exactly 140.0.0). `Package.resolved` is generated under `BABOnline.xcodeproj/project.xcworkspace/` and is not committed.

#### Tests (BABOnlineTests)

`BABOnlineTests` is a unit-test bundle hosted in the app, in its own synchronized folder `iOSClient/BABOnlineTests/` (a new test file there needs no project edit). The shared scheme `BABOnline.xcodeproj/xcshareddata/xcschemes/BABOnline.xcscheme` runs it:

```bash
xcodebuild -project iOSClient/BABOnline.xcodeproj -scheme BABOnline \
  -destination 'platform=iOS Simulator,name=<simulator>' -derivedDataPath /tmp/bab-dd \
  CODE_SIGNING_ALLOWED=NO test
```

- Tests reach app code with `@testable import BAB_Online` (module name from the product name "BAB Online"). Only Debug sets `ENABLE_TESTABILITY = YES`, so tests run in Debug.
- Hosted tests launch the whole app. `AppGraph.setupSocket()` (`App/AppGraph.swift`, called from `BABOnlineApp`) returns early when `XCTestConfigurationFilePath` is set, so a test run never connects or signs in. `xcodebuild test` replaces the installed `com.bab-online.BABOnline` on the chosen simulator.
- Fixtures: the contract snapshot fixtures are bundled through a **folder reference** to `contract/fixtures/v2` (it keeps the `v2/` subdirectory: `Bundle(for:).url(forResource:withExtension:subdirectory: "v2")`). Files under `iOSClient/BABOnlineTests/` (e.g. the recorded event logs in `Fixtures/events/`, `npm run ios:fixtures`) are flattened into the bundle root, so **every fixture basename must be unique**; a duplicate fails the build with "Multiple commands produce".
- The UI-test bundle `BABOnlineUITests` was added the same way (a sibling synchronized folder, `TEST_TARGET_NAME = BABOnline`, a non-parallel Testable in the shared scheme). The scheme's Test action has two test plans (`iOSClient/BABOnline.xctestplan`, the default: unit tests only, so a plain `xcodebuild test` stays about 30 s; `iOSClient/BABOnlineUI.xctestplan`: the UI tests, run with `-testPlan BABOnlineUI`). A new test target goes into one of the plans.

#### UI tests and screenshots (BABOnlineUITests)

Debug builds have a fixture mode: `-uiFixture <name>` (a launch argument) seeds the app from `contract/fixtures/v2/<name>.json` (bundled into the Debug app only), or from the `UI_FIXTURE_SNAPSHOT` environment JSON, and never connects (no socket, no voice, avatars show initials). `game-end` adds a gameEnd (with each player's stats) to `hand-resolving`, `game-end-spectator` to `spectator-mid-hand`, `game-end-tournament` to `tournament-game` (`-uiNoEndStats YES`: a gameEnd without the stats, as from an older server); `main-room`, `game-lobby`, `game-lobby-bots` (two bots that are not ready; removeBot / addBot answered as the server would), `tournament-lobby` and `sign-in` show static screens; `-uiFold book|tabletop` simulates a Duo fold region. `-uiEffect rainbow|b|2b|3b|4b|ot|all` holds the table effects on screen (screenshots of the art). The main room's Stats sheet answers itself in fixture mode (`Debug/UIFixture+Stats.swift`, wire-shaped replies through the real decoding); `-uiStats ok|empty|error|rateLimited|silent|refreshFail|noPeriodGames` picks the replies (`silent` never answers: the 10 s timeout; `noPeriodGames` answers records as a server from before `periodGames`); Humans is answered as today's server does (no `scope` echo), Bots and All with their echo and their own numbers, and the Humans / Bots / All choice starts at Humans unless `-uiStatsKeepScope YES` (`-uiStatsHumanDelay <s>` answers Humans later). Release builds compile it out (`#if DEBUG`, and `EXCLUDED_SOURCE_FILE_NAMES = v2`).

`FixtureScreenshotTests` launches each fixture and keeps an XCUIScreen screenshot of every display, named `<pose>-<fixture>-screen<i>-<WxH>`; the pose comes from the app's `ui.pose` probe (466x678 `closed`, 669x951 `open-portrait`, 951x669 `open-landscape` on the iPhone Duo). The Duo's pose cannot be scripted: set it by hand in Device Hub (Xcode > Open Developer Tool > Device Hub, posture control), then run with the expected pose:

```bash
iOSClient/scripts/ios-screenshots.sh --status-bar <duo udid> set      # 9:41, full bars (App Store look)
TEST_RUNNER_BAB_POSE=closed xcodebuild -project iOSClient/BABOnline.xcodeproj -scheme BABOnline \
  -destination 'id=<duo udid>' -derivedDataPath /tmp/bab-dd CODE_SIGNING_ALLOWED=NO \
  test -testPlan BABOnlineUI -resultBundlePath /tmp/ui-closed.xcresult
iOSClient/scripts/ios-screenshots.sh --status-bar <duo udid> clear
iOSClient/scripts/ios-screenshots.sh /tmp/ui-closed.xcresult /tmp/shots/closed      # export + rename the attachments
iOSClient/scripts/ios-screenshots.sh --simctl <udid> /tmp/shots/raw trick-mid-lead3 bidding-mid   # no XCTest: simctl io of both displays (exact 2007 x 2853)
```

Fixture mode never opens a socket (every connect path, foreground and Settings included, checks `SocketService.connectionsDisabled`) and never starts voice or asks for the microphone (`VoiceChatManager.voiceDisabled`, also in Xcode previews), so a fresh simulator shows no permission alert.

`LobbyControlsTests` checks the main room's and the lobbies' header controls: each exists once, and on the Duo (vertical bar) they are in the side column with no content control reaching into it; it also checks that the lobby chat is right of the players on regular width (iPad, open Duo) and under them on compact. `RotationTests` (iPad only) rotates mid-hand and checks the `table.layoutCheck` / `table.state` probes. `DraftRotationTests` types in the main-room chat and rotates; it skips on a window that cannot rotate (a phone, the closed Duo). `StatsUITests` opens the Stats sheet from `main-room` and checks the Leaderboard tab (the web's columns, sort and population row; the table on the iPad, the list on phones, the Duo and accessibility type sizes), the Records tab (the web's periods and labels; one period at a time on phones), the loading, empty, error, rate-limited and failed-refresh states, and the Humans / Bots / All control (one choice for both tabs, saved across launches, the empty Bots note, a late Humans reply staying on Humans). `PoseChangeTests` is opt-in (`TEST_RUNNER_BAB_POSE_CHANGE=1`): it lifts a card or selects a bid, then waits up to 120 s for you to fold or unfold the Duo in Device Hub and checks that the state survived. Screenshots are review material; keep them out of the repo.

#### Releasing (App Store)

- **Version**: bump `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` (the build number, +1 for every upload, even of the same version) in the BABOnline target's Debug and Release configurations (Xcode: target > General > Identity, or `project.pbxproj`); the test targets are kept in step. History: 1.0.0 (1), 1.1.0 (2), 1.2.0 (6, released 2026-11-13; build 3 was uploaded but never submitted; build 4 was submitted and pulled from review; build 5 was uploaded and replaced by 6, which added the new app icon), 1.2.1 (7: removing lobby bots, game-end stats, the Stats sheet with Records and the four-suit empty lobby; the 1.2.0 train closed when 6 was released; uploaded to TestFlight), 1.2.1 (8: the web's red lattice back on the Draw for Deal deck, the faithful HI/LO jokers, the HI-joker app icon and the Stats sheet's Humans / Bots / All control; submitted for review 2026-11-14), 1.2.1 (9: a live connection is kept after a long background instead of rebuilt, and Records shows games played per period; released), 1.2.2 (10: web parity: profiles in the Account sheet with stock avatars, photo upload and other players' profiles, the admin panel, lobby and tournament lobby parity, table parity with opponent card backs, plus the table sounds, client error reports and the lobby / tournament re-entry after a reconnect; uploaded to TestFlight 2026-11-16, not submitted), 1.2.2 (11: build 10 plus "New Game" kept as a word in the main room header on phones and the AdminApi Swift 6 warnings fixed; submitted for review 2026-11-16, then pulled from review for build 12), 1.2.2 (12: replaces build 11 in review (still 1.2.2, owner 2026-11-16): family lobbies of up to 8 with the host's "Spectators can talk", the extras watching the game, and spectator voice with listen-only calls; play again: after a casual game a lobby started, the results stay up until Return to Lobby, which lands back in that lobby with voice kept, plus "Not back yet" / "Expected" rows and the host's "Don't wait"; a card sound for each card drawn for deal; card backs alternating red / blue by hand and the deal flying in from the deck, as on the web; sends the clientHello caps `casualSpectators` and `playAgain` and the c2s `setSpectatorsCanTalk`, `releaseLobbyHold`, `lobbyReturnSeen`; submitted for review, then pulled from review 2026-11-17 for build 13), 1.2.2 (13: replaced build 12 in review (still 1.2.2, owner 2026-11-17), released 2026-11-17, closing the 1.2.2 train: build 12 plus the card-back fans fixed on 390 pt phones' spectator view and the SE, a refreshed boot splash (the lamp, a hand of four aces, the logo settling where the sign-in's stands, handed off in one frame) and the sign-in and register in the web's style; no wire change; submitted for review 2026-11-17), 1.2.3 (14: uploaded to TestFlight 2026-11-18: teams labelled by their players' names on the score bar, the teams panel and game end (no "Your Team" / "Opponents" or Team 1 / 2) with each team's bore level after its own score; voice on the loudspeaker instead of the earpiece, with headphones and Bluetooth still taking over; a one-time tip that touching and holding the mic or headphones opens the voice panel; no wire change), 1.2.3 (15: uploaded to TestFlight 2026-11-18; still 1.2.3 (build 14 went only to TestFlight): build 14 plus the bid clock (after 10 s waiting on a bid an original waiting tune plays for the table and at its end the server bids 0; the bidder sees a countdown; reads the unsequenced s2c `bidClock` and the snapshot's optional `bidClock`), touching and holding the mic or headphones opening the voice panel only (no mute toggle / Tap to talk), and the loudspeaker safety net paced with route-churn reports (clientError `voiceRoute` / `voiceRouteChurn`), 1.2.3 (16: still 1.2.3: build 15 plus table sounds off the main thread (with voice on, every sound froze the table about 1 s on an iPhone Air; no AVAudioSession read while voice runs, AVAudioPlayer calls on a serial queue, clientError `soundStall`); no wire change; uploaded to TestFlight 2026-11-18), 1.2.3 (17: still 1.2.3: build 16 plus the voice defaults: the mic starts muted at every table and asks for microphone permission at the first unmute, spectators may always talk (the host's "Spectators can talk" toggle is gone), no voice while you are the only human at the table (it starts when another human sits or watches and stops about 30 s after the last one leaves; reads the unsequenced s2c `seatLeft`), and the lobby header shows only "Ready n/4"; never uploaded: the TestFlight build named 1.2.3 (17) (2026-11-19) is build 16's archive, which Organizer's default "Manage Version and Build Number" renumbered when 16 was refused as a duplicate, so App Store Connect then refused the real 17), 1.2.3 (18: the build 17 source with only the build number raised (709238a8, branch release/ios-1.2.3-b18-voice), uploaded to TestFlight 2026-11-19: the first upload of the voice defaults), 1.2.3 (19: still 1.2.3: build 18 plus /help at the table (a lightbulb on your turn opens a suggestion card with a gold ring on the suggested card or bid, "Why?" details and a footer with the free uses left; reads the private, unsequenced s2c `assistHint` and the snapshot's optional `viewer.assist`), the game log's fault rows (the server's stored `fault` lines on a faint red ground with a red bar, live and after a relaunch), and toast follow-ups (server errors in plain words; signed out, game ended and voice full toasts); uploaded to TestFlight 2026-11-19), 1.2.3 (20: still 1.2.3: build 19 plus the play-turn lightbulb kept off my seat row (HSI, my pips, the voice button) in one steady spot per hand, owner play-test 2026-11-19; no wire change; uploaded to TestFlight 2026-11-19), 1.2.3 (21: still 1.2.3: build 20 plus the tutorial (/tutorial, advice pushed on every own decision, rule tips one card at a time, auto-start in a new account's first game with Keep / Turn off and a "Tutorial on" chip, the fade-out after the 2-card hand; reads the private s2c `assistState`, `assistHint` source tutorial / kind tip and the snapshot's `viewer.assist.tutorial`; sends the clientHello cap `tutorial`) and a manual unmute kept for the app session (the play-again return no longer re-mutes); uploaded to TestFlight 2026-11-20), 1.2.3 (22: still 1.2.3: build 21 plus the HSI shown about 1 s after the deal and coloured red to yellow to green as on the web (#345; below about 90 a lighter red for contrast), and the live "<name> has a rainbow!" log row; no wire change; uploaded to TestFlight 2026-11-20), 1.2.3 (23: still 1.2.3: build 22 plus a four-colour deck, spades black, hearts red, diamonds blue, clubs green, on every card face, the splash, the score bar's trump and the empty lobby; on by default with no setting; the web keeps two colours; no wire change), 1.2.3 (24: still 1.2.3: build 23 plus the Records superlatives (Bag Boy, Lucky Duck, Cursed, "Some of my best friends are bots", "A little help from my friends", Anchor) under each period, read leniently from `recordsResponse.records.<period>.superlatives` and drawn generically by id; an older server's reply without it shows nothing), 1.2.3 (25: still 1.2.3: build 24 plus the main room's online list refreshing when a player leaves: `mainRoomPlayerLeft`, which the server already sent, is now applied like `mainRoomPlayerJoined` through `LobbySocketHandler.applyOnlineList`; no wire change), 1.2.3 (26: still 1.2.3: build 25 plus the tutorial's welcome shown once: its card only, no matching "Tutorial:" log row; no wire change), 1.2.3 (27: still 1.2.3: build 26 plus, on the iPhone Duo with its vertical bar (closed, open in landscape, book pose), /help's lightbulb and the tutorial's switch as bar items under the log's (the lightbulb there all game, greyed off my turn; no "Tutorial on" chip in the column); no wire change), 1.2.3 (28: still 1.2.3: build 27 plus the welcome tip's Keep / Turn off shown once, with its text in sight, in a short column, and its pinned header wrapping in the Duo's book pose; with the Duo's vertical bar the tutorial switch is there while off too (a tap sends /tutorial on) and the welcome is a log row, not a card; no wire change), 1.2.3 (29: still 1.2.3: build 28 plus, on iPhone and iPad, the tutorial's switch as a round graduation-cap button under the game log's button (beside it on a short screen), there all game on or off, replacing the "Tutorial on" chip, with the welcome a log row everywhere; turning the tutorial on (there or in the Duo's bar) first asks "Turn on the tutorial?" where it would make the game count as bot-assisted; and the draw for deal centred on the table pane with the iPhone Duo open, the docked log beside it rather than dimmed under it, off the hinge in book pose; no wire change), 1.2.3 (30: still 1.2.3: build 29 plus, with the iPhone Duo fully open, no docked log during the draw for deal (the draw takes the window and the log comes with the deal; in book pose the log keeps its page beside the draw); no wire change; uploaded to TestFlight and swapped into review 2026-11-21, released 2026-11-21, closing the 1.2.3 train), 1.2.3 (31: still 1.2.3: build 30 plus the over-the-shoulder spectator view: a spectator watches a player's hand, bids and the advice they get (tap a player's avatar to switch, Table view for the plain table), with a read-only mirrored bid sheet, the watched player's tip and advice as "<name>'s tip" / "<name>'s advice" cards, their chat at the bottom seat, the watcher's mic directly above its eye badge, the seat eye and badge rows showing who watches which hand, and no Replace with Bot offer for a viewer without a seat; sends the clientHello cap `shoulderView` and the c2s `watchHand`; reads `viewer.shoulder`, `watchHandRefused`, `gameStart.shoulder`, `assistHint.watched` and the private `spectatorsUpdated` `shoulder`; uploaded to TestFlight 2026-11-21), 1.2.4 (32: 1.2.3 (30) was released, so the version is 1.2.4: build 31 plus the watched player's chat bubble above the hand, clear of the /help column (it was drawn on the hand), and the read-only bid sheet's "Bidding" when "<name> is bidding" does not fit; no wire change; uploaded to TestFlight and submitted for review 2026-11-21), 1.2.4 (33: build 32 plus the spectator's eye by the watched hand only while someone else watches that hand too (#376, #377; no wire change; uploaded to TestFlight and swapped into the 1.2.4 review 2026-11-22), 1.2.4 (34: build 33 plus the sound volume slider going all the way to 0 (#380) and the help-stats wording for the on-a-win rule (#381); no wire change; uploaded to TestFlight and swapped into the 1.2.4 review 2026-11-22), 1.2.4 (35: build 34 plus the spectator badge glowing green while a spectator talks (#385) and, on the iPhone Duo with its vertical bar, the mic as a bar item that turns green while I talk (#386); no wire change; uploaded to TestFlight and swapped into the 1.2.4 review 2026-11-22), 1.2.4 (36: build 35 plus chat and bid bubbles as one VoiceOver element with the bubble's frame (#389); no wire change; uploaded to TestFlight and swapped into the 1.2.4 review 2026-11-22), 1.2.4 (37: build 36 plus the game end's fanfare for a win and sad trombone for a loss (#391); no wire change), 1.2.4 (38: build 37 plus the /help room notice drawn gold in the game log (#393); the additive `help` key on gameLogEntry and snapshot log items; uploaded to TestFlight and swapped into the 1.2.4 review 2026-11-23, in review since 2026-11-23), 1.2.5 (39: 1.2.4 (38) is in App Store review, so the version is 1.2.5: build 38 plus the avatar badges, a lightbulb while a player has used /help on their turn and a graduation cap while their tutorial is on, and the tutorial's log lines drawn like the /help notice in the cap's green (#395); the additive optional `seats[].askedHelp` / `seats[].tutorial` and `tutorial` on gameLogEntry and snapshot log items; released 2026-11-24), 1.2.6 (40: the 1.2.5 train closed when 39 was released: tournament voice in the tournament lobby and between rounds (the clientHello cap `tournamentVoice`), a table-mate's offer answered before the seating, voice's audio session claimed only for a call, a call's voice-processing unit ducking the table sounds only at the Min level, and distinct chat name colours as on the web), 1.2.7 (41: 1.2.6 (40) went into App Store review: the round pairings and "Partners so far" on the tournament screen, a tournament table's draw for first deal with the teams shown before it (the clientHello cap `tournamentPairings`), and the full-screen update screen for a gated build (s2c `updateRequired`)), 1.2.7 (42: still 1.2.7, 41's release run on the closed iPhone Duo: the cut's intro over the list too (title, deck shuffle and a cover over every row) and the badges UI tests scrolling a tile whole into the window; released), 1.2.8 (43: 1.2.7 (42) was released: the simpler tournament lobby, with one action button at the bottom (Ready, then Unready, and the host's Begin once it is allowed), the host's rounds in the header and Leave / Cancel Tournament / Stop Watching in a "…" menu; the native New Game menu (Back Alley Bridge or Get Your Bid); a vibration when my turn opens ("Vibrate on my turn" in the Account sheet, phones only); the first cut of the Leave wording; no wire change; uploaded to TestFlight 2026-11-26, not submitted), 1.2.8 (44: still 1.2.8, build 43 went only to TestFlight: the "…" menu's choices confirmed inside the menu itself (no popover), and Leave worded as the server behaves in each phase; no wire change; uploaded to TestFlight 2026-11-26, not submitted), 1.2.8 (45: still 1.2.8: build 44 plus the review nits: Leave worded for a lobby restored after a deploy and for the last connected member between rounds, the "…" menu's rows without icons, and "1 player" in the header count; no wire change; submitted for review 2026-11-26, then replaced in review by 46), 1.2.8 (46: still 1.2.8, swapped into review for 45 on 2026-11-27: the tournament lobby's controls in one level with a centred alert for each, the host's Leave and End Tournament as two icons ("Cancel Tournament" renamed End Tournament), Tournament as the third choice of the spade New Game menu, the trophy opening the leaderboard and records and the Stats icon removed; no wire change; replaced in review by 47), 1.2.8 (47: still 1.2.8, swapped into review for 46 on 2026-11-27: cut from 46's commit 1a947d83 on branch release/ios-1.2.8-b47 plus only the toast "The host ended the tournament" (was "Tournament has been cancelled by the host"), so it carries none of main's later iOS SFU voice code; no wire change; replaced in review by 48), 1.2.8 (48: still 1.2.8, swapped into review for 47 on 2026-11-27: 47's commit a4fa0d27 on branch release/ios-1.2.8-b48 plus only the main room trophy back in gold (#444; #438's review had made it white); no SFU code, no wire change; replaced in review by 49), 1.2.8 (49: still 1.2.8, swapped into review for 48 on 2026-11-27: 48's commit 12b75d51 on branch release/ios-1.2.8-b49 plus the tournament lobby's vertical bar like the game's (the mirrored Exit door in its own pill, End Tournament in a second, #447) and the main room trophy first in the bar's bottom pill, in white again (#448); no SFU code, no wire change; replaced in review by 50), 1.2.8 (50: still 1.2.8, swapped into review for 49 on 2026-11-27: 49's commit fb55650b on branch release/ios-1.2.8-b50 plus #451 (the Players sheet with search: who is online when empty, searchPlayers as you type; a leaderboard row's avatar opens the profile) and #453 (an unanswered session restore rebuilds the connection with a growing wait, so New Game no longer stays greyed out after a long background); no SFU code; wire: iOS now sends searchPlayers and reads searchPlayersResponse, both already served; replaced in review by 51), 1.2.8 (51: still 1.2.8, swapped into review for 50 on 2026-11-28: 50's commit 426563e2 on branch release/ios-1.2.8-b51 plus #454 (pictures in the Players sheet's online list: playerCards / playerCardsResponse, served since #454) and #452 (the tournament lobby's Leave is the game lobby's back chevron, End in its own pill); no SFU code; replaced in review by 52), 1.2.8 (52: still 1.2.8, swapped into review for 51 on 2026-11-28: 51's commit e43fb1ca on branch release/ios-1.2.8-b52 plus #455 (the scorecard: every hand's bids, tricks, faults and points, at game end and from the score bar; served since #455); no SFU code; replaced in review by 53), 1.2.8 (53: still 1.2.8, swapped into review for 52 on 2026-11-28: 52's commit 914e622a on branch release/ios-1.2.8-b53 plus a port of #457 without the SFU parts (one voice call per player after a reconnect: no echo after a deploy) and #460's test fix; no SFU code; replaced in review by 54), 1.2.8 (54: still 1.2.8, swapped into review for 53 on 2026-11-28: 53's commit 6482616d on branch release/ios-1.2.8-b54 plus #462 (my own name, row or avatar opens my profile as others see it, with no Report or Block); no SFU code; replaced in review by 55), 1.2.8 (55: still 1.2.8, swapped into review for 54 on 2026-11-28: 54's commit 178178af on branch release/ios-1.2.8-b55 plus #464 (the game lobby's Rotate partners switch and its draw copy; the cap list without SFU's sfuVoice); no SFU code; replaced in review by 56), 1.2.8 (56: still 1.2.8, swapped into review for 55 on 2026-11-28: 55's commit d7960ecd on branch release/ios-1.2.8-b56 plus #466 (the tournament lobby's bottom button stays in place; my own check is the ready toggle); no SFU code; replaced in review by 57), 1.2.8 (57: still 1.2.8, swapped into review for 56 on 2026-11-28: 56's commit 00ff4765 on branch release/ios-1.2.8-b57 plus #468 (the art of the Graduate, Teacher's Pet, Contrarian and Faultless badges; the rules are on the server); no SFU code; released 2026-11-29), 1.2.9 (58: cut from main for TestFlight on 2026-11-29: the tournament room on the Cloudflare SFU when the server's `VOICE_SFU=tournament` makes it one, the wide tournament lobby header at the largest text and Account's close button (#471); the SFU has not been tested on a device), 1.2.9 (59: Game History in the Account sheet, and a sign-in that works again after being signed out elsewhere (#485)), 1.2.9 (60: page-sized profile and Account sheets on the iPad, and a mid-game scorecard that opens at the hand in play (#488); released 2026-11-30). Never put literal versions in `Info.plist`: it reads `$(MARKETING_VERSION)` / `$(CURRENT_PROJECT_VERSION)`. `ReleaseMetadataTests` fails if the plist goes back to a literal "1.0" or the build number drops below 60 (`minimumBuild`), and checks that this history names the current build.
- **Upgrade gate**: the server (`server/socket/upgradeGate.js`) reads the build number from the handshake User-Agent (`BAB%20Online/<CFBundleVersion> ...`) and answers only builds below `MIN_IOS_BUILD` (58: 1.0.0 (1), 1.1.0 (2) and 1.2.0 (3) to 1.2.8 (57); raised from 3 to 41 once 1.2.7 was live, owner decision 2026-11-25, and to 58 once 1.2.9 (60) was live, owner decision 2026-11-30: everyone on 1.2.9 before `VOICE_SFU=tournament` goes on) with an update message ("Update required. Please update BAB Online in the App Store. You'll stay signed in." under the sign-in fields and as the main room's only chat line; builds 3 to 40 also as a toast over any screen, 41 to 57 as their full-screen update screen with an App Store button); build 58 and later are current (`upgradeGate.test.js` pins the 57/58 boundary). Raise `MIN_IOS_BUILD` only once the build that becomes the floor is live in the App Store (the `iOS app connected {build}` log line counts sockets per build), and re-check the gate's payloads against what the newly gated build reads (the upgradeGate.js header).
- **Android update gate** (owner 2026-12-01; the same file): an Android app whose User-Agent `BABOnlineAndroid/<versionName> (build <versionCode>)` carries a versionCode below `MIN_ANDROID_BUILD` (0: nothing is gated) gets the same treatment, with Google Play's link and text. The env `BAB_MIN_ANDROID_BUILD` raises it without a deploy; it must be a whole number at most 100 above the constant (a higher or malformed value is ignored with a warning at startup, so a typo gates nobody), so raise the constant now and then. `UPGRADE_GATE=off` turns both gates off. Raise it only once the build that becomes the floor is live in Google Play (`Android app connected {build, version}` counts sockets), and never before the app shows `updateRequired` on every screen; every upload needs a higher versionCode, and the User-Agent must not change.
- **Contract baseline** (on every upload, TestFlight or review): from the commit the archive was made from, `npm run contract:baseline -- --build <n>` (or `-- --build <n> --commit <sha>`) freezes what that build relies on in `contract/baselines/` (the contract it was cut from and what its Swift decodes); commit both files and add the build's row to `contract/baselines/README.md`, which also says when a baseline may be edited and how it is retired once `MIN_IOS_BUILD` gates the build. Builds 6 to 57 were frozen and are retired (`MIN_IOS_BUILD` 58 gates them); 1.2.9 (58), (59) and (60) are frozen from their release branches' commits, which they are archived from; `contract/__tests__/additiveOnly.test.js` fails a change that would break any of them and names the build.
- **Archive**: Xcode > scheme BABOnline > Any iOS Device (arm64) > Product > Archive (Release, automatic signing, team 9SYNY7K2HE), then Organizer > Distribute App > App Store Connect. Check first without signing: `xcodebuild -project iOSClient/BABOnline.xcodeproj -scheme BABOnline -configuration Release -destination 'generic/platform=iOS' -derivedDataPath /tmp/bab-dd -archivePath /tmp/BABOnline.xcarchive CODE_SIGNING_ALLOWED=NO archive`, then `/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "/tmp/BABOnline.xcarchive/Products/Applications/BAB Online.app/Info.plist"` (and `CFBundleVersion`). Expected noise: the AppIntents "Metadata extraction skipped" note at build and the missing WebRTC dSYM warning at upload. Without Xcode's window (from build 18, uploaded this way): `xcodebuild ... -archivePath <archive> -allowProvisioningUpdates archive`, then `xcodebuild -exportArchive -archivePath <archive> -exportOptionsPlist <plist> -exportPath <dir> -allowProvisioningUpdates` with ExportOptions `method` app-store-connect, `destination` upload, `teamID` 9SYNY7K2HE, `signingStyle` automatic and `manageAppVersionAndBuildNumber` false (required: xcodebuild and Organizer both default it to on); it signs with the keychain's Apple Distribution identity and uploads with the account signed in to Xcode (with it off, a build number App Store Connect already has is refused: "The bundle version must be higher"). Set it off in Organizer too (Distribute App > options: untick "Manage Version and Build Number"): left on, an archive whose number is taken is silently renumbered and uploaded, which is how build 16's archive went up as "17".
- **Export compliance**: `ITSAppUsesNonExemptEncryption = NO` in `Info.plist` (HTTPS and WebRTC's standard DTLS/SRTP only), so App Store Connect does not ask on each upload. Revisit it if the app ever adds its own cryptography.
- **Privacy manifest**: `iOSClient/BABOnline/PrivacyInfo.xcprivacy` (bundled at the app root by the synchronized folder). No tracking; collected data: User ID (the username, sign-in/sign-up/restoreSession), Other User Content (chat messages, report reasons and the reported message), Gameplay Content (bids, plays, game records), and from 1.2.2 (10) Crash Data and Other Diagnostic Data (`clientError` reports) and Photos or Videos (a profile picture the player uploads; SwiftUI PhotosPicker runs out of process, so the app never reads the photo library), all linked to the user, App Functionality only. Deploy survival (`LIVE_PERSIST`, docs/claude/server-infra.md Live game persistence) saves a game's or tournament's state and chat in MongoDB while it is in progress (deleted when it ends, at most a day later): data the manifest already declares (Other User Content, Gameplay Content), so neither the manifest nor the App Privacy answers change; the privacy policy says so under "Games in progress". Voice at tables and in game lobbies is peer to peer; the game server relays signaling only. Voice in a tournament's lobby may instead go through Cloudflare's SFU (`VOICE_SFU=tournament`, off by default; docs/claude/voice.md "SFU voice (server)"): Cloudflare receives the audio and forwards it live (encrypted on each leg, not end to end), and neither our server nor Cloudflare records it for us, so under Apple's definition (data kept longer than it takes to service the request in real time) it is still not collected Audio Data and the manifest and the App Privacy answers stay as they are; the privacy policy says who handles it under "Chat and Voice". The web client also gets short-lived Cloudflare Realtime TURN credentials from the server (`getVoiceIceServers`), so when a direct path fails its audio goes through Cloudflare's TURN relay, still as encrypted SRTP that nobody stores; iOS 1.1.0 is STUN only; iOS 1.2.0 fetches the same TURN credentials before each voice start (contract/V1_REMOVALS.md "iOS TURN"). For 1.2.2 (10) the App Privacy answers in App Store Connect must add Crash Data, Other Diagnostic Data and Photos or Videos (linked, App Functionality, no tracking) before it is submitted. One required-reason API in release code: `UserDefaults` (`NSPrivacyAccessedAPICategoryUserDefaults`, reason `CA92.1`: the app's own settings, read and written only by the app; today the Stats sheet's Humans / Bots / All choice `statsScope`, `State/LeaderboardState.swift`, and the table sounds' "soundEnabled" / "soundVolume" (next build; `ReleaseMetadataTests.testPrivacyManifestIsBundled` checks the entry); declared 2026-11-15, ships with the next iOS build: builds 8 and 9 already read `statsScope` without it, so watch for an ITMS-91053 notice on them) plus the `#if DEBUG` fixture mode and the Debug-only `-serverURL http://localhost:<port>` override (`Networking/ServerConfig.swift`). Any new required-reason API (file timestamps, disk space, system boot time, active keyboards) needs its entry before upload; WebRTC.framework and Starscream ship their own manifests. Update the manifest, and the App Privacy answers in App Store Connect, when the app starts sending new data or calls a required-reason API (UserDefaults, file timestamps, system boot time, disk space, active keyboards), including through a new package; Xcode's Organizer > Generate Privacy Report on the archive shows the combined result.
- **Usage strings**: `NSMicrophoneUsageDescription` (voice chat). `NSCameraUsageDescription` stays although the app never opens the camera: WebRTC.framework links `AVCaptureDevice`, and App Store Connect rejects an upload whose binary references camera APIs without the string. No background modes; the only entitlement is `webcredentials:babonline.io` (served by `/.well-known/apple-app-site-association`). The ATS exception (`NSAllowsLocalNetworking`, `localhost`) only affects simulator builds, which talk to `localhost:3000`.
- **TestFlight checks before submitting**: stay signed in across a force-quit and relaunch (Keychain token restore); the microphone prompt and voice on rejoining a game; one hand against staging for the pacing feel-check in server/CLAUDE.md, Pacing (bot cards 0.3-0.75 s apart, trick view 1.1 s, bot lead 0.6 s after the collect, next hand 1.0 s after the last trick, teams overlay readable).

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
- **Releasing** (Google Play): `androidClient/RELEASE.md`. Raise `versionCode` by 1 for every upload; the server's Android update gate reads it (see "Android update gate" above). Never change the `User-Agent`, the `bab_online_prefs` preferences or the Keystore alias: installed apps would be signed out or could no longer be recognised.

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

**Ambient bot activity**: in production the server can run one bot-vs-bot game (spectatable from the main room) and seeds the global chat with bot-persona messages, so the App Review demo account never lands in an empty room (both only for the accounts below). Control with `AMBIENT_BOTS=true|false` (default: on in production, off in development). The bot chat lines are shown only to the accounts in `AMBIENT_CHAT_USERS` (comma list, ignoring case; default `test1`, the App Review demo account; `*` everyone, `none` nobody); everyone else sees a humans-only main-room chat. The bot game follows the same list: only those accounts see it in the games list, can spectate it, or cause one to start (with nobody from the list signed in, no bot game runs).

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

Admins get an **Admin** entry: on the web in the Account section of their profile, in the iOS and Android apps in the main room. The panel has five tabs:

- **Players**: every account in one table, newest first (up to 500; above that a note says how many are not shown): name, created, last seen, games, admin, and for an old name what it points at ("into X" for a merged account, "renamed to X" for a rename). Click a column header to sort; type in **Filter by name** to narrow it as you type. Per player: **Reset link** (a one-time password link, see below) and a **More** menu: **Rename…**, **Make admin…**, then the destructive ones: **Sign out everywhere…** (revokes every saved session and signs out live connections, including the iOS app), **Remove admin…**, **Delete account…**. An old (merged or renamed) name offers only **Show X** and **Delete…**.
- **Merge**: find look-alike names, preview a merge of duplicate accounts (the same plan `scripts/merge-accounts.js` prints), type the kept account's name to confirm, apply. If anything changed since the preview, the merge is refused and you preview again.
- **Reports**: player reports, newest first; resolve or dismiss with a note; open the reported player.
- **Admins**: who is an admin; remove one. The last admin can never remove their own flag.
- **Audit**: every admin action (who, what, target, when, result), newest first.

Every admin request is checked against the database on the server (the menu entry is only display), and everything is written to the audit log. Destructive actions ask for confirmation.

**Deleting an account** (More → Delete account…) does what the player's own Delete account does: they are signed out everywhere, their stats, leaderboard row, pictures and saved sessions are deleted, their name shows as `[deleted]` in past games, they are removed from other players' block lists (a player's own Delete account keeps other players' blocks, so nobody can clear a block by deleting and signing up again with the same name), any open reset link is cancelled, and the old names merged into the account are deleted too. Reports by or about them are kept, marked "account deleted". The name becomes free for a new sign-up. You type the account's name to confirm. It is refused for an admin (remove their admin first), for yourself (use Delete account on your own profile) and for a player in a game, tournament or the draw (try again when it is over).

**Deleting an old name** (Delete… on a merged or renamed row) removes only that name: the account it points at keeps its games and stats (if the freed name is later signed up again and merged into the same account, its stats are added). It is refused for the old name of a rename that has not finished (finish it first). Signing in as the old name then no longer says which account to use, and anyone can sign up with it. Old names are kept by default so a player who signs in with one is told where their account went.

**Renaming an account** (More → Rename…): type the new name, then type it again to confirm. It follows the sign-up rules (3-20 letters, numbers, spaces and `_ - .`, starting with a letter or number) and must not be taken, ignoring capital letters, by any account or old name. The player is signed out everywhere (refused while they are in a game, tournament or the draw); they sign in again with the new name and the same password. Their games, stats, reports and block lists move to the new name. Any open reset link for them is cancelled. The old name stays behind, reserved, as a redirect: signing in with it and the account's password says "This account is now called X. Sign in as X." Nobody else is told the new name (a wrong password gets the usual "Invalid username or password!", a sign-up gets "That name is taken.", and the old name's profile is not found), so a player renamed to get away from someone is not found again through the old name. Games they played with others do show the new name. Delete the old name later to free it. You cannot rename your own account here (it would sign you out mid-way); ask another admin. If a rename stops partway (a database error), the message says to rename again with the same names; the account's row also shows **rename unfinished** with a **Finish rename** button that does that, and the old name cannot be deleted until it is finished.

**Password reset links.** No email is stored, so a reset is a link you text the player: **Reset link** shows `https://<host>/reset#…` once with a **Copy** button. It works once, for 24 hours; making a new link cancels the old one, and so do **Sign out everywhere** and `scripts/set-password.js` (use either if a link went to the wrong person). The player opens it (it works on phones), chooses a new password, and every device they were signed in on is signed out; they then sign in with the new password on the app or the website.

**Making yourself the first admin** (once; after that, use the panel). Against production, with `MONGO_URI` set as for the server, run the read-only listing first, check the `Database:` line, then apply:

```bash
node scripts/set-admin.js --list            # read-only: current admins
node scripts/set-admin.js YourName          # shows the admins, then asks you to type ADMIN
node scripts/set-admin.js YourName --remove # (asks you to type REMOVE)
```

Then sign in again on the website (or reload it) and the **Admin** entry appears.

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
- **Design tokens (item 29)** - `iOSClient/BABOnline/Generated/Theme.swift` is generated from the web's `client/tokens/tokens.json` by `npm run tokens` (never hand-edit it): `Theme.Palette` (every color as a `ThemeColor` with `.color` / `.uiColor`), `TypeScale`, `Space`, `Radius`, `Weight`, `Elevation`, `Motion`, `hitTarget` and the tokens.json contrast pairs. Views and SpriteKit nodes use the semantic roles in `Extensions/Theme+Roles.swift` (`Theme.background`, `Theme.buttonBackground` + `buttonForeground`, `Theme.team(_:)` (absolute: team 1 = A, as the web), `Theme.SK.*` for nodes, `themeFont` for Dynamic Type), never a color literal; the felt is the web's radial gradient (`GameSKScene.feltTexture`). Every text-on-surface pair a role is used for is a tokens.json `contrast` entry (iOS-only ones say "iOS:"), checked by `tokens.test.js`, `tokens:check` and `ThemeTests` (which also checks Theme.swift against tokens.json). SpriteKit labels use Helvetica Neue (the first font.ui family SpriteKit can load by name). Off-grid paddings (2, 6, 10, 14 pt) that the table layout and bid band are sized around are still literals
- **Chat times** - every chat line keeps the server's time (`timestamp` on main room / lobby / tournament lines, `at` on snapshot log entries; a live table line has none and is stamped on arrival: `ChatMessage.serverDate`). The four chat lists show a Messages-style divider (`ChatTimeDivider`, `Utils/ChatTimestamps.swift`) above the first message and after a gap of more than 15 minutes: "Today 2:14 PM", "Yesterday 9:03 PM", a weekday within the week ("Mon 4:10 PM"), else "Nov 3, 4:10 PM" (with the year when it is not this year), in the user's locale and 12/24-hour setting; VoiceOver reads the full date. No per-message times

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
