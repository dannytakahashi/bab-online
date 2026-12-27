# iOS client

Loads automatically when Claude reads a file under `iOSClient/` (iOS and the native macOS app share this project). It sits outside the `BABOnline/` synchronized folder, so it is never bundled into the app; never put notes in `BABOnline/`, since every file there ships.

Elsewhere: wire rules `contract/CLAUDE.md` (the upgrade gate: `contract/CLAUDE.md`, Upgrade gate); the Leave / "Exit game?" alert `server/CLAUDE.md`, Seats and presence (the `/leave` bullet); voice (`Voice/`, `IceServerStore.swift`) `docs/claude/voice.md`; spectator badge, spectator chat and the over-the-shoulder view `docs/claude/spectators.md`; the table store's design `docs/ios-table-store.md`; project layout and tests `docs/ios-development.md`; release steps `docs/ios-releases.md`. Never hand-edit `Generated/Theme.swift`: `npm run tokens` from `client/tokens/tokens.json` (CI checks it).

## Keeping this file current

- This file holds only what is true today and what every session needs before touching iOS or Mac code. Detail (identifiers, accessibility ids, constants, sizes, file and type names, tests, how a feature works) lives in the `docs/claude/ios-*.md` and `docs/claude/mac-*.md` files listed in "Where to read" at the end.
- Do not append per-PR notes, history, owner quotes, test-run logs or build-by-build notes here or in those docs: a PR's reasoning and verification go in its PR body.
- When behavior changes, edit the statement that describes it, in present tense; a new fact goes under its topic, not at the end.

## iOS project

- `iOSClient/BABOnline.xcodeproj` is the single source of truth; no XcodeGen, never regenerate it. Synchronized folders: a new .swift under `BABOnline/` needs no pbxproj edit; any other file there is bundled, so keep non-app files outside. `BABOnlineTests` files are flattened into the bundle: fixture basenames must be unique.
- One target builds iOS and macOS. The upgrade gate reads `CURRENT_PROJECT_VERSION` from the User-Agent (`MIN_IOS_BUILD`), so a Mac build number is never below the iOS app's. Freeze a contract baseline on every upload (`docs/ios-releases.md`).
- Platform rules: every `.swift` under `BABOnline/` and the test folders compiles for iOS and macOS: UIKit / AppKit / iOS-only SwiftUI only in an `#if os` branch the other platform skips, or the app's `Platform/`; `import UIKit` / `AppKit`, `UIApplication` and `NSApp` only in a whole-file `#if os(...)` file (`Foo+iOS.swift`, `Foo+macOS.swift`) (`node scripts/check-apple-platform.js`).
- Platform types and app state go through `Platform/` (`PlatformImage`, `DeviceClass`, `View+Platform`, `AppPresence`): shared code never reads `scenePhase` or `UIApplication` state for policy, it asks `AppPresence`. iOS-only features use `#if os(iOS)`, not runtime checks. Check each new `#available(iOS x, *)` against the macOS 26.0 floor; a size-class branch says what nil means.
- Recorded fixtures: a change to server event shapes, game-log text, bot decisions or RNG use fails `iosEventLogs.test.js` until `npm run ios:fixtures` re-records; then re-run the iOS tests, since only the replay tests show whether the client still matches. Never regenerate `BABOnlineTests/Fixtures/kept/kept-bots-s12.json` (the web's over-trump and seat-pip tests read it too); replace it only by hand with a recording that still has a B + 2B hand and an over-trump.
- New server fields are read optionally (absent = the older behavior), so an older server still works. Additive wire fields decode leniently: a bad value becomes nil or is dropped, never a decode failure.
- Copy and rules ported from the web (draw words `drawCopy.js`, pairings words `tournamentPairings.js`, illegal-play and reject reasons, chat name hues `generateDistinctColor`) stay word for word the web's; change both together (`DrawFirstDealTests` reads drawCopy.js).
- Error reports (`Networking/ErrorReporter.swift`) carry event names, coding paths and enum values only, never a value, a name or chat. A new data type in `PrivacyInfo.xcprivacy` needs matching App Store Connect privacy answers before that build ships (owner).
- Fixed-size table chrome puts `.latinLines()` on each `Text`, not on a stack (own English words and names only, never chat), or tall-script languages grow it.
- An iOS sheet closes or cancels by `SheetCloseButton` (the system xmark) in `.cancellationAction` (`fallbackTitle`: the words iOS 17-25 shows, "Cancel" where it backs out of a change, with a matching `accessibilityLabel`); an action that commits (save, apply) is `Button(role: .confirm)` (the system checkmark) or an icon Button, never the xmark. Never a text Close / Cancel / Done / OK in a toolbar: the closed Duo's vertical bar takes only icons, so a text item stays at the sheet's top left or right (owner; `sheet-close-in-the-bar` in `check-apple-rules.js`). Pushed pages go back by the system chevron.
- On the open Duo, `XCUIDevice.press(.home)` leaves the scene active; background in UI tests by activating Settings (`com.apple.Preferences`).

## iOS reconnect after a background

- Never recover by reconnecting an existing `SocketManager` (`reconnect()`, namespace leave + join): its uncancellable backoff loses the namespace connect. Recover with `SocketService.forceReconnect`, which retires the old manager (`retire(manager:socket:)`) and builds a new one (`makeConnection`). Sign-out, a server `forceLogout` (`reopenAfterServerSignOut`) and an unanswered restore use it too.
- Session gate: `isSessionReady` is false from every `.connect` (and any non-connected `statusChange`) until sign-in / sign-up / the restore succeeds (`noteSessionEstablished`). Main room New Game / Join / Spectate, lobby Ready / Add Bot / remove bot and tournament Ready / Begin / End wait for `canSendMainRoomActions` (`isSessionReady && !isForegroundProbing`) plus any re-entry in flight. Leave never waits; during a re-entry it is `LobbyRejoin.abandon` / `TournamentRejoin.abandon`.
- A `joinMainRoom` from a socket in a lobby runs the server's Leave flow: never send one unless leaving is meant. The restore routes by `RestoreRoute.of`; the lobbies re-join with `joinTournament` / `joinLobby` once per socket and no `joinMainRoom`, and a casual table in its draw (no server pointer before seating) with `rejoinGame` by its own id (`SeatRejoin`).
- A foreground after the keep-alive keeps a live connection: `resumeAfterKeepAlive` probes it with `requestSnapshot` (`fg-N`) and rebuilds only on a failed check. Remove probe handlers by id (`off(id:)`), never `off(event)`, which drops the router's `stateSnapshot` handler.
- An unanswered restore rebuilds the connection after a backing-off wait (`restoreAnswerWait` 5 s doubling to `restoreAnswerWaitCap` 30 s). Never make it a fixed wait: a slow server answers later than 5 s and every client would rebuild forever (#453).
- A `restoreSessionResponse` with `retryable: true` keeps the saved token and the screen and retries on the same socket (`RestoreRetry`); only other restore failures forget the token. A sign-in, sign-up or forceLogout stops a pending retry.

## iOS table

- Table state: `GameState` (@MainActor) is a store over the pure `State/Table/TableReducer` (seq gate, snapshot-only restore); `GameSKScene.apply(model:animations:)` renders `TableRenderModel` idempotently; `ActionCoordinator` sends bids and plays with a 5 s ack timeout (network liveness, never pacing). Design: `docs/ios-table-store.md`.
- Unsequenced events (`spectatorsUpdated`, `bidClock`, `seatLeft`, the private assist / shoulder replies) decode with seq nil, bypass the seq gate and must be registered in `GameSocketHandler.events`. An undecodable or unknown-version snapshot is `WireError.snapshot` (retried, then the table is `.unreadable`), never a delta failure.
- Table sounds (`TableEffect.sound`) fire only for live delta events, never for a snapshot, a snapshot carrier or a buffered `catchUp`; the bid tune follows `TableSlice.bidClock`, which a snapshot also sets. Animations such as the deal fly-in are cosmetic and never gate input or pacing. `SoundPlayer` never touches the audio session while voice owns it (`VoiceChatManager.ownsAudioSession`); otherwise it sets `.ambient` before a sound and skips the sound if that fails. Sounds are silent under XCTest and UI fixtures.
- The turn haptic fires only on the live edge (same as the turn sound), never from a snapshot or catch-up; phone only (`HapticSettings.isOffered`).
- Same room (`SameRoomSync`) turns a person down on this device only through the remote track's `isEnabled` (`VoiceChatManager.plays`); never write it into `PeerInfo.isMuted` or `savedMutes`. The house sits in the voice panel's rows (iOS sheet, Mac popover); the note and hint are `SameRoomToast` pills (`docs/claude/voice.md`, Same room).
- The mic button: a tap mutes or unmutes, a long press opens the voice panel only and never toggles mute (`VoiceMuteButton.longPressFired`). Voice rules (no voice alone, session mute, tournament voice, loudspeaker): `docs/claude/voice.md`.
- The mic in the Duo's vertical bar: where the bar shows the table's controls (`showsBarControls`) and the text is below AX1, my own mic (seat or spectator) is a bar item (`VoiceBarButton`, placed by `MicSpot.of` / `MicSpot.barHoldsMic`). At AX1-AX5 the felt keeps it: a hold on any bar item shows the Large Content Viewer and then fires the tap, so a hold would mute. A bar item gets no SwiftUI long press: tap mutes, hold opens the one-item "Voice panel…" menu. Bar items (~38 pt, sized by the system) are exempt from the 44 pt target checks; UI tests that hold a mic for the panel go through `Fixture.holdForVoicePanel`.
- A wide iPad window shows the Duo bar's controls in the app's own column (`.sideColumn`, `VerticalBarContext.drawsColumn`): a control added to the vertical bar goes in the column too. Detail: `docs/claude/ios-table.md`, The iPad's column of controls.
- `TableChrome.seatRowVoice` (does my seat's row reserve the voice slot) comes from the pose (`MicSpot.barHoldsMic`), never from whether voice is running, so the row keeps one shape all game; where it is true the layout stays value for value (`LayoutDigest`).
- /help (assist): the lightbulb shows only on my own turn at my own seat with no answer up or on its way. In a game with a native bot seat (`AssistRules.isFreeHelpGame`) never show a count or the words free / unlimited / bot-assisted, VoiceOver included (owner). A seat is `.bot` from `positionUpdate.nativeBot` (a server without it: every bot seat), never a lazy or resign bot (`.resignBot`); once the server has told the uses, its word wins over the seats.
- Tutorial: one tip card at a time; the welcome is no card on iOS (it becomes a private log row). The switch is there all game at my own seat (`GameState.showsAssistBarItem`): a corner button on iPhone / iPad, the last item of the Duo's bar and the iPad's column. Off -> on asks first where `TutorialRules.needsConfirm` (the game would become bot-assisted); on -> off and a typed /tutorial never ask.
- Toasts: every new toast is announced to VoiceOver once, from `SocketService.serverError`'s didSet (`ServerErrorNotice.announce`); a view must not announce a toast itself. serverError shows in the player's words (`NoticeText.serverError`), never the server's validator (Joi) text.
- Fault, /help, tutorial and spectator rows in the game log come from the server's lines (optional `fault` / `help` / `tutorial` tags, decoded leniently: a bad shape is a plain row; a stored spectator line is rebuilt by `ChatMessage.storedSpectatorLine`). Never compute them on the device: stored lines replay from every snapshot, so each shows once.
- Take back control: while a bot plays my seat (`TakeBackRules.shows`: role `.lazyWatcher` with a position, at the table) the bottom pill under my hand holds a "Take back control" button that sends exactly chatMessage `/active`, no other wire event; never type-a-command copy. Detail: `docs/claude/ios-table.md`, Take back control.
- Seat badges: rules in `State/Table/SeatBadges.swift`; never on my own seat.
- Over-the-shoulder view: `State/Table/Shoulder.swift` is the only sender of `watchHand`. A watcher's role stays `.spectator` and `holdsSeat` never includes it; play, bid and tutorial actions (`LocalAction.submitPlay` / `.submitBid`, `ActionCoordinator.tutorialOn` / `tutorialOff`) require `viewer.role == .seat`.
- Seat taps add no node and make none interactive (`TableInput`, `GameSKScene+Input.swift`).
- SpriteKit VoiceOver: a node group read as one element is a `SpokenGroupNode` (its frame is its children's drawn bounds), and its labels are `DrawnLabelNode`s that call `hideFromAccessibility()` (a plain SKLabelNode stays an element while VoiceOver is on); otherwise VoiceOver focuses a point and reads each SKLabelNode again.

## iOS score bar

- Label teams by player names ("ann/cat"), never Your Team / Opponents / Team 1 (owner).

## iOS scorecard

- `TableSlice.scorecard` nil means an older server: show no scorecard. A bot's "🤖 " appears only on its player column header (`Scorecard.plainName` everywhere else).
- `Scorecard.swift` (`LenientScorecardRow`) is a contract decode source: decode changes show in `contract/baselines`.

## iOS card art

- Card backs follow the web's `backFrameForHand` (`CardBackColour.forHand`: hand 1 red, then alternating; `CardBackColourTests`); standard faces are pinned by SHA-256 (`CardArtTests`): re-record the hashes deliberately.

## iOS family lobbies

- Lobbies hold up to 8; the first `LobbyState.seats` to Ready play (4; 3 in Get Your Bid), the rest watch and can always talk (no spectator-voice toggle and no `setSpectatorsCanTalk`, owner; `FamilyLobbyTests`). The header count ("Ready 2/4") is never truncated: `LobbyHeaderView` picks its layout by measured width, not `ViewThatFits` (its sizing passes leak frames).
- Play again: the score screen (`GameEndView`) stays until the person leaves it; `lobbyReturn` changes no screen (owner). Every lobby entry from it goes through `LobbyReturn.enter`, which sends `lobbyReturnSeen` (the server depends on it).
- GameScreen and GameEndView read `LobbyState` through `\.lobbyStateLink`, never `@EnvironmentObject`, so lobby events behind the results do not rebuild the table.
- Off a casual table voice survives only into the returned lobby (`LobbyReturn.keepsVoice`; mute carries as it was, owner); any other way off shuts it down.

## iOS lobbies and main room

- UI rule (owner, the web too): a menu only when it informs (choices of one kind that need descriptions); one action = one icon; a destructive action is confirmed by a centred alert. Main room: New Game (the spade `Menu`; its Tournament choice is the only way to create one) and the trophy only (`MainRoomControls.items`, `MainRoomControlsTests`).
- The table's "Exit game?" and the tournament lobby's Leave / End Tournament / Stop Watching go through `LeaveAlertPresenter` (centred UIKit alert), never `.confirmationDialog` (renders as an anchored popover) or SwiftUI `.alert` (close-then-reopen race with `.id`-rebuilt menus and bar-hosted toolbar content). The tournament lobby's keep buttons never say "Cancel" (`TournamentLobbyMenu.keepButton`: it would read as cancelling the tournament). "End Tournament" is words only: the wire event stays `cancelTournament`.
- Tournament lobby: ONE bottom action slot (`TournamentLobbySlot`), a fixed anchor sized to the tallest label of the phase; nothing is laid out under it and the caption sits above it. My own row's check in the player list is the button for my ready flag (owner). Never add a ready toggle under Begin.
- Leave / Stop Watching is the game lobby's back control (`LobbyBackButton`, `chevron.left`, never mirrored, leading side); the host's End Tournament is a separate `stop.circle` icon (never an xmark) on the trailing side in `Theme.error`, in its own bar pill (never a shared `ToolbarItemGroup`) (owner). End waits for `canSendTournamentActions`; Leave never waits. Every role: one tap on the icon, then the alert.
- Ready flips optimistically; a refused Ready must roll back (`LobbyState.readyRefusals`, `ReadyRefusal`). At regular width both lobby columns end at the keyboard's top so Ready stays above it.
- iPhones, the open Duo and the iPad in portrait show the main room's and lobbies' top controls as glass pills of symbols (`TopPills`, `TopBand`), the side column on its side: New Game right beside the others, never its words there (owner). A control added to the column goes there too. Detail: `docs/claude/ios-lobbies.md`, Top pills.
- Lobby parity with the web (tournament ready deadline, held seats, host hand-off, round details, scoreboard row): `docs/claude/ios-lobbies.md`, Lobby parity with the web.

## iOS rotate partners

- Only the host gets the switch; a member never sees one, only the line "Partners rotate each game." while it is on (owner: a read-only switch confused a player). The server turns the option off when the host role lands on a client without the `rotatePartners` cap.

## iOS Cut for a buck

- Without the `cutForABuck` cap (`CutForABuck.cap`) the server never runs the cut for this app (rules: `server/CLAUDE.md`, `contract/README.md` "Cut for a buck").
- "cut for a buck" is lowercase mid-sentence, capitalised only where a line or heading starts; no "just for bragging rights" line (owner).
- When the ring cannot fit (`CutRing.fits`) the list shows; the saved Ring/List choice is kept and the ring returns when it fits (owner).

## iOS Get Your Bid

- A client without the `getYourBid` cap (`GybRules.cap`) never sees Get Your Bid. Its tables have three seats and no partners: use the `seats:` overloads in `Positions` and pass `seats` to every scene manager; never assume four seats. No HSI, /help or tutorial switch there.
- A lazy or resigned seat is named by its owner (`PlayersSlice.ownerName`) in the score bar, lines, chips and results; the avatar keeps the bot (owner, #416).

## iOS boot splash and sign-in

- Splash and sign-in are one design: `LaunchBackground` is the splash's first frame, the splash's last frame is the sign-in without its card, and the splash logo sits on `AuthLogo`'s reported frame; change them together (`AuthSplashTests`, `testSplashLogoIsTheSignInsLogo`). The splash renders nothing into the card texture cache. The app is dark only.
- The plaque's jokers (`logo-jokers`, the web's `client/assets/logo-jokers.png`) are never replaced or redrawn (owner).
- Live UI tests find the auth fields by identifier = label ("Username", "Password", "Confirm Password") and tap "Create Account" by label.

## iOS Stats sheet

- The Humans scope sends `getLeaderboard` / `getRecords` with no payload (contract pins, old servers); only Bots / All send `{scope}`. The scope (`UserDefaults` "statsScope") is the only Stats choice kept on disk. Every reply field is optional (`StatsWire`); superlatives render generically, so a new server title needs no client release.

## iOS profiles

- Profile requests always name their `scope`; a success echoes it, a failure answers the oldest waiting request. Rate-limited profile requests come back as `serverError {code: rateLimit, handler}`, claimed silently by `SocketService.claimProfileServerError` (no toast).
- The picker sheet, photo upload and first `getProfile` live in `OwnProfileHost` on the Account List, never on a row (a row scrolled off is torn down with its modifiers).
- Avatar cache keys carry the picture's version (`avatarUrl`, `docs/avatars.md`): never purge an avatar cache.
- My own name in any list or chat menu opens my profile as others see it, with no Report or Block (owner).
- Passwords are sent trimmed with JS `trim()`'s set (`PasswordEntry.isTrimmed`, not `.whitespacesAndNewlines`); a checked password is resent once as typed, only on the wrong-password reply; Delete Account's is as typed. Copies matched to server text are held by `server/socket/__tests__/iosCopies.test.js`.
- `ProfileState.cache` is memory only; "Player not found" always beats it. Anything new that changes a player's stats, picture or name must invalidate it. Prefetch never asks for a bot and stays under `prefetchBudget` (server: 30 getPlayerProfile per 10 s).

## iOS badges

- The app holds no badge catalog: it draws only badges the server sent for a player who earned them (unearned ones stay a surprise; owner). Which games count is the server's alone.
- Badge art: the web's, in `Misc.xcassets/Badges` (`scripts/build-badges.py`; `badges.test.js` checks it); an id with no art shows its words in an empty frame.

## iOS game notifications

- "Notify me when someone starts a game" is a per-device switch, off by default; the permission prompt shows only when it is turned on (`GamePushSettings`). `on: false` goes out before a sign-out while the socket is still signed in. A tapped notification goes through `NewGameTaps` and joins only from the main room (`NewGameRoute`), and only once the app is in front and settled (a `joinMainRoom` after it would take the player out of the lobby). One notification center delegate per platform: iOS `AppDelegate`, Mac `MacNotificationClicks`; never add another. The main room asks once per device (`GamePushAsk`, `GamePushAskCard` at the top of the game list): Turn On is the switch's own path, Not Now or the switch ever on answers it for good; never the system's prompt at launch. Detail: `docs/claude/ios-screens.md`, Game notifications.

## iOS settings sheet

- The gear opens one sheet titled "Settings" (`AccountSettingsView`, iOS only). Five groups, always in this order, as on every client: me (the profile row, Game History), this device ("This iPhone" / "This iPad": Table sounds, volume, Vibrate on my turn, Notify me when someone starts a game), Account (Change Password, Blocked Users), About (the legal links), then Sign Out and Delete Account last.
- Profile, Change Password, Blocked Users and Delete Account are pushed pages (`AccountSettingsPages.swift`); no form opens inside the list. `OwnProfileHost` sits on the sheet's stack, never on a row or a page.
- Sign Out asks first ("Sign out?", a centred alert with a destructive Sign Out). The sheet has no Admin row: the main room's shield (`mainRoom.admin`) is the one Admin entry on every platform.
- The sound switch is "Table sounds" everywhere (`SoundCopy.switchName`: the sheet, the Mac's Sound & Voice pane, the table's speaker). Preference keys never change with the arrangement.
- Detail: `docs/claude/ios-screens.md`, Settings sheet.

## iOS game history

- Game History's only entry is the Settings sheet's row (the gear's sheet; the Mac: Settings > Profile's button and the View menu); no main-room button or bar icon (owner; `GameHistoryTests` checks). Own games only.

## iOS admin panel

- `AuthState.isAdmin` is display only; the server authorizes every admin request. Words, rules and confirmations match the web panel (`AdminRules.swift`).
- No admin data stays in memory behind a closed panel (`AdminState.close()`); a reset link is never logged or printed (`RedactingSocketLogger` redacts adminRequest / adminResponse).

## macOS app

### Code and project

- Native SwiftUI on the iOS targets and bundle id (BABOnline, BABOnlineTests, BABOnlineUITests are multiplatform); never Catalyst, Designed for iPad or a new target (owner). Mac-only build settings are quoted `[sdk=macosx*]` keys (`MACOSX_DEPLOYMENT_TARGET` 26.0 needs none), so iOS settings never change. Mac Debug is `com.bab-online.BABOnline.dev`.
- Mac-only code lives in whole-file `#if os(macOS)` `+macOS.swift` files (the `Platform/` seams) or `#if os(macOS)` bodies. Mac work never changes iOS behaviour, sheets, words, accessibility ids or tests, and Mac views reuse the iOS accessibility ids wherever the shared UI tests read them.
- Mac presence never uses `scenePhase`: a minimized or hidden window keeps sound, mic and socket. Time away on `continuousNow` (counts sleep), never `systemUptime` or DispatchTime.
- `MacAppCommands` sits on ContentView inside `.inject(graph)`: outside it the app traps at launch and no unit test sees it. Screens publish menu state with `.macCommands(...)`; disabled menu items grey, never hide.
- Seated, Cmd-Q / Cmd-W / the close button go through the in-game Leave (`SeatedLeave`); every quit sends the SFU leave first; close or quit on the next main-queue turn, never inside the table's onDisappear. Debug probes quit with `exit(0)`, since `NSApp.terminate` at a seat asks.
- In the Settings window, Sign Out and Delete Account stay disabled until the main room (`AccountActionsRule`): there they would skip the Leave flow's question.
- The Settings window has five panes that each say one thing: Profile, Account, Table, Sound & Voice, Notifications (`MacSettingsView.Pane`; the gear opens Profile). It has no tint of the app's own: the selected toolbar item and every control follow the system accent colour, and the pane symbols are monochrome outline SF Symbols. Both "Notify me when…" switches live in Notifications with one shared refused line.
- Every instruction the Mac shows or speaks says click, never tap, touch and hold, swipe or iPhone: a `#if os(macOS)` twin of the iOS string (`MacPointerWordsTests`).

### Windows, sheets and native controls

- Mac must look native: system controls, forms and tables, never web or iOS chrome. System text fields with no kit fill or edge; custom-faced buttons use `bareButtonStyle()`, composer send arrows `borderlessOnMac()`.
- Stats, Admin, Players and Game History are native `Window` scenes (`App/MacAuxWindows.swift`, `MacWindowID`; copy a sibling's modifiers): system Table / List / Form, no felt, no `Theme` colour, no Done; dark, never restored, closed on sign-out and with the main window. Players lives in the main room only (`MacAuxWindowRules.playersStaysOpen`: the server keeps the online list current only for main-room members).
- Every Mac window asks for the dark appearance (`MacAuxWindows`; `LobbySelectionTests.testEveryMacWindowIsDark`), else unstyled text is black on `Theme.background`. The Stats window has no `.navigationSubtitle` (XCUITest reads it joined to the title, so `Fixture.hasStats` fails; `MacStatsWindowTests`); the main and Admin windows do use one.
- Single-instance windows keep view state across a close: Game History resets its path and re-asks on every appearance while `GameHistoryState` is closed (`GameHistoryWindowRules.asks`).
- Mac Game History is native: SwiftUI `Table`s in a push NavigationStack (list -> game -> hand), no felt, chips, gold or team colours (`MacGameHistoryTests` checks). A click selects; double click, Return, the row chevron, toolbar Open Game / Open Hand and the context menu open. Mac UI tests open rows by double click / `activate`, never a bare `.tap()` on a `history.game.` row (a host test enforces it).
- Admin: open it only through `AdminState.open()`, then `openWindow` if `isPresented` (`MainRoomView.openAdmin`): window and panel state close each other. `AdminState.shownPlayers` stays the only sorter (Table `sortOrder` maps through `AdminPlayerComparator` onto `playerSort`); admin lists are SwiftUI `Table`s on the window background, never felt; never an editable field in a Table cell (AppKit focus bug); status lines sit in a bottom `safeAreaInset` so rows never move under the pointer.
- The admin reset link stays only in `AdminState.resetLink`, is never logged, closes only by Done, and is copied only through `Pasteboard.copySecret` (concealed type, current host only, cleared at expiry); Cmd-C in its sheet is the Copy button.
- `LeaderboardSort` is the only leaderboard sorter; the Mac Table's `sortOrder` maps onto it (`LeaderboardComparator`). 20-character names (the username limit) fit the Admin and Leaderboard tables at the default window size beside the open profile tray; keep `MacAdminTableColumnsTests` / `MacStatsWindowTests` passing when changing a column or window size. Cut names truncate in the middle with the full name as a tooltip.
- No `.inspector` on the Mac: every tray (profiles, chat) is `.macTray(isPresented:width:)` (`Views/Components/MacTray+macOS.swift`) so the list beside it never shifts; `MacTrayShiftTests` fails on `.inspector(isPresented:` (owner).
- A profile beside a list (Players, Admin > Players, Leaderboard) is a `MacTray` 320 pt wide; a single click on a player's row opens the closed profile tray, Hide Profile sets the selection aside (`MacProfileInspectorRules`, owner). A seat, the watching pill or a lobby card opens a popover, a chat line a sheet (`MacProfileEntry`). `PlayerProfileView` stays the one controller; each open profile has its own slot (`ProfileState.viewedBy`), and a report / block answer shows only where it was sent (`ProfileSheets.feedbackOwner`). On the Mac only sheets count in `ProfileSheets`.
- Seat Report / Block only on another person's seat (never mine, a bot's, or one a lazy / resign bot plays).
- Mac sheets: a sheet with a List takes `sheetSizedOnMac()` (else it collapses); one iOS closes by a swipe takes `sheetClosableOnMac(identifier:)`; Done uses `ToolbarItemPlacement.sheetDone`; `NavigationStack`, never `NavigationView` (a sidebar split on the Mac). Sheets with text fields are a stack or a `.formStyle(.columns)` Form, never a List. A destructive button is never the default button; Return runs it only once the typed name matches; nothing closes a sheet while its request is in flight.
- Mac Lists: no text field inside one (clicks stop starting edits once a table has the focus; use a stack or Form such as `AdminForm` / `AdminMergeForm`, or a toolbar field); page with `onShownOnMac` (`ListRowShown.swift`), not a row's `onAppear` (it runs for rows far past the edge).
- Mac controls: a spoken slider is `SpokenSlider` (a SwiftUI `Slider` ignores `.accessibilityValue`); search in a sheet is `MacSearchField` with an action, not `.searchable` (title-row field; Return would hit the sheet's Done); a group's value needs `exposesValueOnMac()`.
- A view cannot read an environment value set by a modifier on its own body (it reads above it: nil). Read it in a child view (`AccountPaneHeader` reads `importOwnPicture` below `OwnProfileHost`).
- A Mac popover that sizes from its window reads the anchor's own window, never the key window (the popover's own once it is up).

### Sign-in

- Mac sign-in / register fields are `MacAuthTextField` (`Views/Auth/AuthField+macOS.swift`), never SwiftUI TextField / SecureField (AutoFill would show text with an empty binding); its focus and key rules: `docs/claude/mac-app.md`, Sign-in fields and keys.

### Table, keys and chat

- A click plays a card on the Mac; iOS keeps lift-then-confirm (owner; `HandNode.ActivationPolicy.platformDefault`). The hover lift uses its own `"hover"` action key, never `CardAnimations.liftKey`.
- Bare table keys are read only while the table's window is key and no text field, sheet or popover has the keys; Command / Control / Option go to the menus. While a text field has the keys the table's bare keys are text (`MacKeyFocus.keysFree`): "m" never mutes, a digit never bids; Return / Cmd-Delete shortcuts drop (`MacKeyFocus.isEditingText`). Esc in the field gives the keys back.
- The Mac table must stay playable by keyboard alone (`MacKeyboardPlayUITests`): `TableKeyboard.routeHandKey` hands hand keys to the SKView when no control has the keys (`leavesKeysToTable`), never with Cmd/Ctrl/Opt or while a field, sheet or popover has them; Return goes to TableKeys while a bid is highlighted (`routesToHand`).
- The "Exit game?" alert and the tournament lobby's Leave / End / Stop Watching alerts confirm with Cmd-Delete (`LeaveAlertPresenter.confirmKey`, the HIG's destructive key; owner), Escape keeps, Return never confirms; `holdsBack` swallows a held or doubled Cmd-Delete within `armDelay` so Exit Game's own key never opens and confirms in one press.
- One way out per screen, in the same words on button, toolbar and menu: Game > Exit Game… (Cmd-Delete) at the table; in lobbies that slot reads Leave Lobby / Leave Tournament… / Stop Watching… / the results' Return to Main Room. End Tournament… is its own item. Under game results, Exit and the menu run the card's return action ("Return to Lobby" / "Return to Tournament"), never the "Exit game?" alert or `/leave`.
- Toolbar score (`ScoreToolbarContent`): one type size for the whole item, never a per-side shrink or `minimumScaleFactor`; the two sides mirror each other. Move the score only through `MacScorePlacement` (clear room after it inside its one principal item): never `.offset` (glass, hit area and popover anchor stay behind), never a second principal item (froze the width). Its tooltip is the AppKit `ScoreToolTip`, never `.help` (AppKit gives `.help` to the whole item).
- Trick review and the scorecard are native NSPopovers, never drawn on the felt; the trick review popover never becomes key or takes clicks (the table window stays key, so hover and table keys keep working).
- Mac game end (`GameEndPlacement`): results cover the table pane only; toolbar, mic and chat inspector stay. That chat is read-only ("Chat is closed") because the server retires the game at gameEnd and drops its chat; keep it closed unless the server keeps a finished game's chat (owner).
- Mac chat is one View > Show Chat / Hide Chat (⌥⌘I) on every screen with an inspector, in the toolbar toggle's words; there is no Game Log command or Cmd-L. A chat the player opens takes the cursor (`MacChatFocus.shared.toggled(open:)`); a chat shown by itself (launch, remembered choice, window grown back) never does. Every chat field carries `.macChatField()`.
- The Mac voice panel is a popover (`.voicePanelPopoverHost`), never a sheet (`VoicePanelSheet` is iOS's), and never takes the table's keys (digits, arrows, Return still play; Esc closes it first). Mic anchors stay registered for the probe NSView's life (make to dismantle), not onAppear / onDisappear. UI tests click the toolbar mic's chevron (never hold) and pick the window's "Voice Panel…" item, not the menu bar's.

### Main room and lobbies

- The main room toolbar (`MainRoomView.macToolbar`) shows only while `appState.screen == .mainRoom` (ContentView's 0.3 s crossfade would show two screens' toolbars). Leading: exactly New Game and the trophy; no Tournament or Stats button, no avatar (owner: a menu only when it informs, one action = one icon).
- The main room's game list is `MacLobbyList`, a SwiftUI `List(selection:)` with the native `contextMenu(forSelectionType:menu:primaryAction:)` for Return / double click (`LobbySelection.primaryAction`); never a sortable table or sidebar (owner), and no app gesture that reads clicks (a double-click recognizer delayed Join ~0.35 s). Row buttons are `.bordered`, never `.borderedProminent`, and drop a click run's second click (`MacClickCount`).
- The Mac main room's list / empty state turns animations off except the chat tray's slide (`Transaction.macTraySlide`): else it zooms in from the window's corner, and with the tray's slide blocked the suits jump. The main room chat is a `MacTray` that slides as one piece: never add an animation-blocking guard inside it.
- Mac game and tournament lobbies are native grouped Forms (`MacGameLobbyForm`, `MacTournamentLobbyForm`); every iOS rule, id and label stays on the Mac. Lobby name = window title; Leave / End / mic sit in the window toolbar, only while that screen shows. Ready sits right under the content, never full width or at the window's bottom; Ready / Unready is ONE Button, the default action only as Ready. The ready count stays in the Players header (`lobby.count`): the window subtitle has no accessibility element.
- Lobby events carry no pictures: Mac lobbies ask for cards (`playerCards`, `LobbyPictureRequests`). A profile opens from the row's trailing ⓘ or context menu, never from the picture or name (owner: native style).
- Mac attention (Dock bounce, "!" badge, notifications) stands for one `AttentionNeed` (turn, game start, cut draw): a need that closes without me clears all three; a bot taking my seat posts "A bot is playing for you." Every notification goes through `TurnNotifications.post(title:)` (id `bab.turn`). Keep the keys `macBouncesOnTurn` / `macNotifiesOnTurn`. Send every c2s cut draw through `TournamentEmitter.cutForABuckDraw` (it ends my away strikes: `GameAttentionWatcher.cutDrawSent`). These words are in-app only, never App Store text.

### Mac tests and agent launches

- Never run macOS XCUITest (`BABOnlineUI-macOS.xctestplan`, `iOSClient/scripts/mac-ui-tests.sh`) on the owner's Mac: it drives the real cursor and keyboard. Only the tart VM `bab-mac-ui`, a GitHub runner, or one run the owner OKs in chat. The macOS unit plan runs in the VM too (owner: host runs flash windows).
- Every XCTestCase class in `BABOnlineUITests` starts `setUpWithError` with `try MacUIGuard.require(…)` (`scripts/check-apple-platform.js` enforces it); only `BABOnlineUI-macOS.xctestplan` enables them, never the scheme's default plan. One xcodebuild per tart guest at a time: two runs launch the same bundle id and fail at random clicks and `isHittable`.
- Port rule: a Debug Mac build defaults to `localhost:3000` (the owner's dev server). Every agent launch passes `-serverURL http://localhost:<38xxx>` to its own server (`BAB_LIVE_PORT` / `BAB_LIVE_DB` with a private mongod, as the iOS live harnesses); never port 3000 or 27017.
- In the VM the app and `TEST_RUNNER_BAB_LIVE_SERVER` use `http://localhost:<port>` (TCP forwarders to the host), never 192.168.64.1: the Debug app ignores a non-localhost `-serverURL`. Never type a password in the VM.
- Launch the app in the background (`open -g`) and read it through the DEBUG probes (`-uiProbeDump`, `-uiSnapshotTo`); a fallback capture takes only its own window (`screencapture -l <id>`), never the screen. Never resize the owner's windows.
- An unsigned or ad-hoc signed test host has no keychain entitlement: the app signs in without staying signed in.

## Where to read

The `docs/claude/` files below never load on their own: open the one whose hook matches the code you touch.

| Topic | Read | Hook |
| --- | --- | --- |
| iOS behavior documented in other files | `docs/claude/ios-project.md`, iOS behavior documented in other files | `Generated/Theme.swift` (`npm run tokens`), the Leave alert (`LeaveAlertPresenter`, `LeaveOutcome`, `LeaveAlertFlow`), `Voice/`, spectators, the upgrade gate |
| Xcode project, versions and tests | `docs/claude/ios-project.md`, Xcode project, versions and tests | synchronized folders, `membershipExceptions`, `MARKETING_VERSION` / `CURRENT_PROJECT_VERSION`, `MIN_IOS_BUILD`, `npm run contract:baseline`, `ReleaseMetadataTests`, `XCTestConfigurationFilePath`, `npm run ios:fixtures`, `kept-bots-s12.json`, dSYM |
| Platform rules | `docs/claude/ios-project.md`, Platform rules | `check-apple-platform.js` (`applePlatformRule.test.js`), `+iOS` / `+macOS` files, `PlatformImage`, `DeviceClass`, `View+Platform`, `AppPresence` (`handleScenePhase`, `mayPlaySound`), `AppGraph`, `inject(_:)` |
| Connection rebuild (forceReconnect) | `docs/claude/ios-reconnect.md`, Connection rebuild (forceReconnect) | `SocketService.forceReconnect`, `retire(manager:socket:)`, `makeConnection`, Socket.IO-Client-Swift backoff, `reopenAfterServerSignOut`, `forceLogout` |
| Session gate and restore | `docs/claude/ios-reconnect.md`, Session gate and restore | `isSessionReady`, `noteSessionEstablished`, `canSendMainRoomActions`, `restoreAnswerWait` / `restoreAnswerWaitCap`, `restoreSent`, `RestoreRetry`, `retryable` |
| Foreground probe (keeping a live connection) | `docs/claude/ios-reconnect.md`, Foreground probe (keeping a live connection) | `resumeAfterKeepAlive`, `isForegroundProbing`, `fg-N` `requestSnapshot`, `off(id:)`, keep-alive |
| Lobby re-entry after a reconnect | `docs/claude/ios-reconnect.md`, Lobby re-entry after a reconnect | `RestoreRoute.of`, `LobbyRejoin`, `TournamentRejoin`, `joinLobby` / `joinTournament` after a restore, `abandon` |
| Client error reports | `docs/claude/ios-reconnect.md`, Client error reports | `Networking/ErrorReporter.swift`, c2s `clientError` kinds, `flushDelay` |
| Live resume harness (opt-in tests) | `docs/claude/ios-reconnect.md`, Live resume harness (opt-in tests) | `scripts/ios-live-resume-harness.sh`, `TEST_RUNNER_BAB_LIVE_SERVER`, Live* resume tests |
| The table store and snapshots | `docs/claude/ios-table.md`, The table store and snapshots | `GameState`, `TableReducer`, `TableRenderModel`, `WireError.snapshot`, `snapshotFailed`, `.unreadable`, idle offer, bid chips, chat commands, fans |
| Deal, draw, sounds and haptics | `docs/claude/ios-table.md`, Deal, draw, sounds and haptics | `GameSKScene.dealIn`, `startDraw.teams`, `DrawCopy`, `TableEffect.sound`, `SoundPlayer`, `bidClock` / `TableSlice.bidClock`, `HapticSettings` |
| Voice on the table | `docs/claude/ios-table.md`, Voice on the table | `VoiceMuteButton.longPressFired`, the mic in the Duo's vertical bar (`MicSpot`, `VoiceBarButton`, `showsBarControls`), `TableChrome.seatRowVoice`, `SeatRowVoiceSlotTests`, voice panel detents, speaking eye |
| /help and the tutorial | `docs/claude/ios-table.md`, /help and the tutorial | `assistHint`, `AssistRules.isFreeHelpGame`, `positionUpdate.nativeBot`, `TutorialRules` (`State/Table/Tutorial.swift`), `needsConfirm`, `showsAssistBarItem`, tip cards |
| Game log rows and seat badges | `docs/claude/ios-table.md`, Game log rows and seat badges | `fault` / `help` / `tutorial` tags, `ChatMessage.storedSpectatorLine`, `State/Table/SeatBadges.swift` |
| Over-the-shoulder view | `docs/claude/ios-table.md`, Over-the-shoulder view | `State/Table/Shoulder.swift`, `watchHand`, `viewer.shoulder`, `holdsSeat` |
| Touch, keyboard and VoiceOver on the table | `docs/claude/ios-table.md`, Touch, keyboard and VoiceOver on the table | `SpokenGroupNode`, `hideFromAccessibility()`, chat keyboard dismissal, `TableInput`, `GameSKScene+Input.swift`, seat tap, `TrickReviewLayer+iOS.swift`, the iPad's column (`SideColumn+iOS.swift`) |
| Score bar, scorecard and card art | `docs/claude/ios-table.md`, Score bar, scorecard and card art | `State/Table/Scorecard.swift` (`ScorecardRow`, `Scorecard.model`), `CardTextureGenerator.swift`, `CardBackColour`, `CardArtTests`, team names, bore levels, `.latinLines()` |
| Lobby parity with the web | `docs/claude/ios-lobbies.md`, Lobby parity with the web | `TournamentState.readyDeadlinePassed`, held seats, host hand-off toasts, round details, the joiner's scoreboard row, `LobbyParityTests`, chat name hues (`generateDistinctColor`) |
| Family lobbies and play again | `docs/claude/ios-lobbies.md`, Family lobbies and play again | `casualSpectators` / `playAgain` caps, `LobbyState.seats`, `LobbyHeaderView`, `GameEndView`, `LobbyReturn.enter`, `lobbyReturnSeen`, `\.lobbyStateLink`, `LobbyReturn.keepsVoice` |
| Main room and tournament lobby controls | `docs/claude/ios-lobbies.md`, Main room and tournament lobby controls | `MainRoomControls.items`, `TournamentLobbySlot`, `LobbyBackButton`, End Tournament (`cancelTournament`), `LeaveAlertPresenter`, `ReadyRefusal` |
| Tournaments: rounds, pairings, scoring | `docs/claude/ios-lobbies.md`, Tournaments: rounds, pairings, scoring | `setTournamentRounds`, `TournamentRounds`, `TournamentRoundPairings.list`, `TournamentState.pairings`, ready deadline, host idle |
| Rotate partners (iOS lobby and draw) | `docs/claude/ios-lobbies.md`, Rotate partners (iOS lobby and draw) | `rotatePartners` cap, `RotateSwitchPending`, `RotatePartnersCopy`, `DrawCopy.rotated` |
| Cut for a buck | `docs/claude/ios-lobbies.md`, Cut for a buck | `CutForABuck.cap`, `CutRing.fits`, `CutCopy`, `CutScreenModel`, Ring / List |
| Sign-in, account and passwords | `docs/claude/ios-screens.md`, Sign-in, account and passwords | `SplashTimeline`, `LaunchBackground`, `AuthLogo`, `AuthSplashTests`, Change Password, `PasswordEntry.isTrimmed`, `UpdateRequired` |
| Toasts and notices | `docs/claude/ios-screens.md`, Toasts and notices | `NoticeText`, `ServerErrorNotice.announce`, `SocketService.serverError`, `blockListUpdated` `silent`, `SafetyState` |
| Profiles | `docs/claude/ios-screens.md`, Profiles | `ProfileState` (`cache`, `prefetchBudget`), `OwnProfileHost`, `OwnProfileSections`, `PlayerProfileView`, `claimProfileServerError`, `PlayersSheet`, `PlayerSearchState`, Tournaments section |
| Stats sheet (Leaderboard, Records, scope) | `docs/claude/ios-screens.md`, Stats sheet (Leaderboard, Records, scope) | `StatsView`, `LeaderboardView`, `RecordsView`, `LeaderboardState` (`StatsScope`), `LeaderboardSort`, "statsScope", `StatsWire` |
| Badges | `docs/claude/ios-screens.md`, Badges | `Models/Badge.swift`, `State/BadgeAwards.swift`, `badgesAwarded`, `Misc.xcassets/Badges`, `scripts/build-badges.py` |
| Game history | `docs/claude/ios-screens.md`, Game history | `State/GameHistory.swift`, `GameHistoryState`, `Views/Profile/GameHistoryViews.swift`, `getGameHistory` / `getGameDetail`, `GameHistoryTests` |
| Game notifications | `docs/claude/ios-screens.md`, Game notifications | `GamePushSettings`, `NewGameTaps`, `NewGameRoute`, `NewGameRefusal`, `setPushDevice` / `pushDevice`, `newGamePush` cap, `-fakePushToken`, aps entitlements |
| Games widget (Home and Lock Screen, Mac) | `docs/claude/ios-widget.md`, Games widget | `BABOnlineWidget/`, `GamesWidget/`, `GamesWidgetReloader`, `GamesLink`, `AuthState.shareWithWidget`, `keychain-access-groups` |
| Get Your Bid | `docs/claude/ios-screens.md`, Get Your Bid | `GybRules.cap`, `seats:` overloads in `Positions`, `PlayersSlice.ownerName`, the Forbidden Bid |
| Admin panel | `docs/claude/ios-screens.md`, Admin panel | `AuthState.isAdmin`, `AdminApi`, `AdminState` (`open()`, `close()`, `resetLink`), `AdminRules.swift`, `RedactingSocketLogger`, `-uiAdmin` fixtures |
| Project, platform seams and the app shell | `docs/claude/mac-app.md`, Project, platform seams and the app shell | `[sdk=macosx*]` settings, `com.bab-online.BABOnline.dev`, `MacAppDelegate`, `AppPresence+macOS`, `AppNapGuard`, `continuousNow`, `SeatedLeave` |
| Menus, keys and titles | `docs/claude/mac-app.md`, Menus, keys and titles | `MacAppCommands`, `.macCommands(...)`, `BABCommands`, `CommandsEnablement`, `macTooltip`, `MacPointerWordsTests`, Show Chat (⌥⌘I), `MacChatFocus`, Exit Game… |
| Settings window and account | `docs/claude/mac-app.md`, Settings window and account | `MacSettingsView`, `AccountPane`, `AccountActionsRule`, `AccountPaneHeader`, `importOwnPicture`, `.fileImporter` |
| Stats window | `docs/claude/mac-app.md`, Stats window | `MacWindowID.stats`, `StatsWindow+macOS.swift`, `stats.tabs`, `stats.scope`, `LeaderboardComparator` |
| Admin window | `docs/claude/mac-app.md`, Admin window | `MacWindowID.admin`, `AdminWindow+macOS.swift`, `AdminTab`, `AdminPlayerComparator`, `AdminResetLinkMacSheet`, `Pasteboard.copySecret`, `AdminSheets+macOS.swift`, `MacAdminTableColumnsTests` |
| Game History window | `docs/claude/mac-app.md`, Game History window | `MacWindowID.gameHistory`, `GameHistoryWindowView`, `GameHistoryTable+macOS.swift`, `GameHistoryPages+macOS.swift`, `GameHistoryWindowRules`, `MacGameHistoryTests` |
| Native controls on the Mac | `docs/claude/mac-app.md`, Native controls on the Mac | `BABTextFieldStyle`, `bareButtonStyle()`, `MacTray` / `.macTray`, `MacProfileInspectorRules`, `sheetSizedOnMac()`, `sheetClosableOnMac`, `SpokenSlider`, `MacSearchField`, `onShownOnMac` |
| Sign-in fields and keys | `docs/claude/mac-app.md`, Sign-in fields and keys | `MacAuthTextField` (`AuthField+macOS.swift`), AutoFill, `afterUsernameFill`, `MacAuthKeys.onReturn`, `AuthKeys+macOS.swift` |
| Voice and attention | `docs/claude/mac-app.md`, Voice and attention | `.voicePanelPopoverHost`, `VoicePanelPopover+macOS.swift`, `AttentionNeed`, `TurnNotifications.post`, `GameAttentionWatcher`, `macBouncesOnTurn` |
| Input: mouse, hover and keys | `docs/claude/mac-table.md`, Input: mouse, hover and keys | `HandNode.ActivationPolicy`, `"hover"` action key, `HandKeyboard`, `TableKeys`, `TableKeyboard.routeHandKey`, `MacKeyFocus`, `MacKeyboardPlayUITests`, `SeatMenuEntry.safety` |
| Table window: toolbar, size and inspector | `docs/claude/mac-table.md`, Table window: toolbar, size and inspector | `TableChrome.maxTablePane`, `zoomCeiling` (`TableZoomCeiling.swift`), `GameInspector+macOS.swift`, table toolbar items |
| Toolbar score and scorecard | `docs/claude/mac-table.md`, Toolbar score and scorecard | `ScoreToolbarContent`, `MacScorePlacement`, `ScoreToolTip`, `ScorecardPopover+macOS.swift` |
| Trick review (won-trick popover) | `docs/claude/mac-table.md`, Trick review (won-trick popover) | `ScoreSlice.wonTricks`, `State/Table/TrickReview.swift`, `TrickReviewCard+macOS.swift`, `GameSKScene+TrickReview+macOS.swift` |
| Game end: results over the table pane | `docs/claude/mac-table.md`, Game end: results over the table pane | `GameEndPlacement`, `GameEnd+macOS.swift`, "Chat is closed" |
| Main room | `docs/claude/mac-lobbies.md`, Main room | `MainRoomView.macToolbar`, `MacLobbyList`, `LobbySelection.primaryAction`, `MacClickCount`, `.transaction`, `LobbyPlayersPopover` |
| Chat trays | `docs/claude/mac-lobbies.md`, Chat trays | `MacTrayRules.chatWidth`, `macMainRoomInspectorClosed`, `lobby.inspector` / `tournament.inspector`, unread `.badge` |
| Game and tournament lobbies | `docs/claude/mac-lobbies.md`, Game and tournament lobbies | `MacGameLobbyForm` (`GameLobbyForm+macOS.swift`), `MacTournamentLobbyForm`, `lobby.count`, `LobbyPictureRequests`, `playerCards` |
| Players and profiles | `docs/claude/mac-lobbies.md`, Players and profiles | `MacWindowID.players`, `PlayersWindowRules`, `MacAuxWindowRules.playersStaysOpen`, `MacPlayerProfileForm`, `MacProfilePopover`, `MacProfileEntry`, `ProfileState.viewedBy` |
| Builds and CI (apple.yml) | `docs/claude/mac-testing.md`, Builds and CI (apple.yml) | `xcodebuild` for macOS / iOS Simulator, `apple.yml` triggers, `runs-on: xcode-27`, `mac_ui` input, `-AppleLanguages (en)`, Mac App Store upload and signing |
| macOS UI tests: the VM, the guard and the plan | `docs/claude/mac-testing.md`, macOS UI tests: the VM, the guard and the plan | tart VM `bab-mac-ui`, `MacUIGuard.require`, `kern.hv_vmm_present`, `--i-am-at-the-keyboard`, `Fixture.macLaunchArguments`, TCP forwarders, plan skips |
| Agent launches and DEBUG probes | `docs/claude/mac-testing.md`, Agent launches and DEBUG probes | `ServerConfig` (`localhost:3000`), `-serverURL`, `-uiProbeDump`, `-uiSnapshotTo`, `-uiMenuDump`, `-uiOpenWindow`, `screencapture -l`, `Fixture.isMac` |
| Tests for the shell, windows and settings | `docs/claude/mac-testing.md`, Tests for the shell, windows and settings | `MacInputTests`, `MacInspectorTests`, `MacSettingsWindowTests`, `MacAccountPaneTests`, `MacStatsWindowTests`, `MacAdminTableColumnsTests`, attention tests |
| Tests for the table, lobbies and main room | `docs/claude/mac-testing.md`, Tests for the table, lobbies and main room | inspector UI tests, chat command / leave-item tests, game end tests, `LobbySelectionTests`, main room list and chat tray tests, native lobby fixtures, voice panel popover tests |
