# iOS development

The Xcode project, the tests, and two design notes. Setup is in the README; releasing in `docs/ios-releases.md`.

## iOS project layout

The committed `iOSClient/BABOnline.xcodeproj` is the only source of project configuration (signing team, bundle id, versions, entitlements, Info.plist keys, Swift packages). There is no XcodeGen or other generator. Change settings in Xcode or in `project.pbxproj`, and commit the result.

- `iOSClient/BABOnline/` is a **folder synchronized with the BABOnline target** (Xcode 16 `PBXFileSystemSynchronizedRootGroup`, project format `objectVersion = 77`). To add Swift files, folders or asset catalogs, put them under that folder. They are part of the app with no project-file edit.
- Every file in that folder becomes a target member by type. `.swift` files are compiled, and anything else (asset catalogs, JSON, images, even a stray `README.md`) is copied into the app bundle. To keep a file out of the target, put it outside `iOSClient/BABOnline/` (like `iOSClient/generate_icon.swift`), or untick its Target Membership in Xcode's File inspector. That adds it to the folder's exception set.
- `Info.plist` is in that exception set (`membershipExceptions` of the `PBXFileSystemSynchronizedBuildFileExceptionSet`); keep it there. It is used through `INFOPLIST_FILE`. `BABOnline.entitlements` is used through `CODE_SIGN_ENTITLEMENTS`; Xcode 27 keeps a `.entitlements` file out of the bundle on its own, and removed it from the set when "Update to recommended settings" ran (build 11; that archive has no entitlements file in the app).
- Swift packages: socket.io-client-swift (up to next major from 16.1.1) and stasel/WebRTC (exactly 140.0.0). `Package.resolved` is generated under `BABOnline.xcodeproj/project.xcworkspace/` and is not committed.

## Tests (BABOnlineTests)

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

## UI tests and screenshots (BABOnlineUITests)

- Debug builds have a fixture mode: `-uiFixture <name>` (a launch argument) seeds the app from `contract/fixtures/v2/<name>.json` (bundled into the Debug app only), or from the `UI_FIXTURE_SNAPSHOT` environment JSON, and never connects (no socket, no voice, avatars show initials).
- `game-end` adds a gameEnd (with each player's stats) to `hand-resolving`, `game-end-spectator` to `spectator-mid-hand`, `game-end-tournament` to `tournament-game` (`-uiNoEndStats YES`: a gameEnd without the stats, as from an older server); `main-room`, `game-lobby`, `game-lobby-bots` (two bots that are not ready; removeBot / addBot answered as the server would), `tournament-lobby` and `sign-in` show static screens; `-uiFold book|tabletop` simulates a Duo fold region.
- `-uiEffect rainbow|b|2b|3b|4b|ot|all` holds the table effects on screen (screenshots of the art).
- The main room's Stats sheet answers itself in fixture mode (`Debug/UIFixture+Stats.swift`, wire-shaped replies through the real decoding); `-uiStats ok|empty|error|rateLimited|silent|refreshFail|noPeriodGames` picks the replies (`silent` never answers: the 10 s timeout; `noPeriodGames` answers records as a server from before `periodGames`); Humans is answered as today's server does (no `scope` echo), Bots and All with their echo and their own numbers, and the Humans / Bots / All choice starts at Humans unless `-uiStatsKeepScope YES` (`-uiStatsHumanDelay <s>` answers Humans later).
- Release builds compile it out (`#if DEBUG`, and `EXCLUDED_SOURCE_FILE_NAMES = v2`).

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

- `LobbyControlsTests` checks the main room's and the lobbies' header controls: each exists once, and on the Duo (vertical bar) they are in the side column with no content control reaching into it; it also checks that the lobby chat is right of the players on regular width (iPad, open Duo) and under them on compact.
- `RotationTests` (iPad only) rotates mid-hand and checks the `table.layoutCheck` / `table.state` probes.
- `DraftRotationTests` types in the main-room chat and rotates; it skips on a window that cannot rotate (a phone, the closed Duo).
- `StatsUITests` opens the Stats sheet from `main-room` and checks the Leaderboard tab (the web's columns, sort and population row; the table on the iPad, the list on phones, the Duo and accessibility type sizes), the Records tab (the web's periods and labels; one period at a time on phones), the loading, empty, error, rate-limited and failed-refresh states, and the Humans / Bots / All control (one choice for both tabs, saved across launches, the empty Bots note, a late Humans reply staying on Humans).
- `PoseChangeTests` is opt-in (`TEST_RUNNER_BAB_POSE_CHANGE=1`): it lifts a card or selects a bid, then waits up to 120 s for you to fold or unfold the Duo in Device Hub and checks that the state survived.
- Screenshots are review material; keep them out of the repo.

## Design tokens (item 29)

- `iOSClient/BABOnline/Generated/Theme.swift` is generated from the web's `client/tokens/tokens.json` by `npm run tokens` (never hand-edit it): `Theme.Palette` (every color as a `ThemeColor` with `.color` / `.uiColor`), `TypeScale`, `Space`, `Radius`, `Weight`, `Elevation`, `Motion`, `hitTarget` and the tokens.json contrast pairs.
- Views and SpriteKit nodes use the semantic roles in `Extensions/Theme+Roles.swift` (`Theme.background`, `Theme.buttonBackground` + `buttonForeground`, `Theme.team(_:)` (absolute: team 1 = A, as the web), `Theme.SK.*` for nodes, `themeFont` for Dynamic Type), never a color literal; the felt is the web's radial gradient (`GameSKScene.feltTexture`).
- Every text-on-surface pair a role is used for is a tokens.json `contrast` entry (iOS-only ones say "iOS:"), checked by `tokens.test.js`, `tokens:check` and `ThemeTests` (which also checks Theme.swift against tokens.json).
- SpriteKit labels use Helvetica Neue (the first font.ui family SpriteKit can load by name).
- Off-grid paddings (2, 6, 10, 14 pt) that the table layout and bid band are sized around are still literals

## Chat times

- Every chat line keeps the server's time (`timestamp` on main room / lobby / tournament lines, `at` on snapshot log entries; a live table line has none and is stamped on arrival: `ChatMessage.serverDate`).
- The four chat lists show a Messages-style divider (`ChatTimeDivider`, `Utils/ChatTimestamps.swift`) above the first message and after a gap of more than 15 minutes: "Today 2:14 PM", "Yesterday 9:03 PM", a weekday within the week ("Mon 4:10 PM"), else "Nov 3, 4:10 PM" (with the year when it is not this year), in the user's locale and 12/24-hour setting; VoiceOver reads the full date.
- No per-message times
