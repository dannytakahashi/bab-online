# iOS table: reducer, render model, acked actions (roadmap item 23)

Status of roadmap items 21, 22 and 23 for the iOS app (not yet in the App
Store; the shipped build is cc9059f). The wire is unchanged by this work.

## Shape

```
socket event ──> GameSocketHandler.handle(event:payload:)   (Chat / Voice / Lobby / Tournament / Auth / SocketService .error route theirs)
                 └─ ServerEvent.decode  ([Any] → JSONSerialization → JSONDecoder; Networking/Wire)
                 └─ GameState.apply(.server(ev))            (@MainActor store, State/GameState.swift)
                      └─ TableReducer.reduce(&TableState, event) -> [TableEffect]   (pure, State/Table)
                           seq gate (contract/README.md R1-R5) · snapshots are the only restore path (R5)
                      └─ commit the changed slices: table, scores, players, log (@Published)
                      └─ GameSKScene.apply(model: TableRenderModel(state), animations:)   (synchronous)
                      └─ ioRequests → ActionCoordinator (requestSnapshot, ack timers, haptics, sounds → TableSoundCues → SoundPlayer)
taps / bid overlay ──> ActionCoordinator.play / .bid ──> .local(.submitPlay/.submitBid) + emit, 5 s ack timeout
```

- `GamePhase`: none, waiting, draw(DrawState), bidding(turn, bids),
  playing(trick in play order, lead, turn, bids), handResolving(bids,
  outcome), ended(data). `MyTurnState` (waiting / choosing / submitted) is
  derived from the phase and the one pending submission; a submission never
  edits the hand (the render model hides the card), so a rollback just drops
  `pending`.
- `TableSnapshot` is generated from `$defs.snapshotV2`
  (`contract/swift/snapshotSwift.js`, part of `npm run contract:gen`).
- The scene renders the model idempotently; animations carry `dealSeq` /
  `TrickKey`. Tests swap `InstantAnimator` for `LiveAnimator`.

## Won tricks (the Mac's trick review, 2026-12-05)

`ScoreSlice.wonTricks` keeps the current deal's completed tricks (`WonTrick`: its number in
the hand, the winner, its cards in play order with who played each; `State/Table/TrickReview.swift`),
for the Mac's trick review (docs/claude/mac-table.md, "Trick review (won-trick popover)"); iOS stores them and
shows nothing new. No wire change: every source was already sent.

- Live: `trickComplete` appends the trick in play (`keepWonTrick`, numbered by the tricks kept so far, never two under one number even when a snapshot's `trick.number` disagrees with its history; `trickNo` only while the deal's tricks are unknown),
  always, so each pile's icons (TrickHistoryNode, from `scores.tricks` / `tricksByPosition`)
  and the stored tricks stay in step; buffered catch-up applies them as live events.
- Snapshot: `trickHistory [{winner, lead, cards}]` (cards in play order from `lead`); a Get Your
  Bid table's padded snapshot has none, its carrier's `gyb.trickHistory` (three cards) sets them
  (`applyGybSnapshot`). A history that does not add up to the snapshot's counts per pile (team
  counts at four seats, `tricksByPosition` at three) or names a seat the table has not sets
  `wonTricksUnknown`: nothing is reviewable until the next deal (never a trick on the wrong
  icon). A same-game Get Your Bid snapshot without a carrier keeps none and marks them unknown
  once a trick was won.
- Cleared by `gameStart` (the next deal; the hand's end keeps them, as the piles stay up), a
  new game (`startDraw` after the end, `.fresh`), `.reset` (leaving) and any other game's
  snapshot.
- `TrickReview` (pure) says which row each trick sits on (`row(winner:view:seats:)`), which the
  viewer may look at (`mayReview`: a seat or lazy owner its own team's pile, a Get Your Bid seat
  its own, a pure spectator all, a watcher over the shoulder the watched seat's team's), the
  `Signature` that closes an open review, and the words (`label` "Trick 3, won by hal", `value`
  the cards with names).
- Tests: `TrickReviewTests` (incl. every recorded game, Get Your Bid included: after every event
  each row's tricks equal the counts the piles draw, and at every checkpoint the stored tricks
  are the server's trickHistory).

## Tests

`iOSClient/BABOnlineTests` (shared scheme, `xcodebuild ... test`):

- Recorded event logs (`npm run ios:fixtures` = `simulate.js --record-ios
  <dir>`, drift-checked in `npm test` by `iosEventLogs.test.js`). Deviation
  from the roadmap wording ("an instrumented `npm run sim`"): the bot sim
  never touches handlers or io, so it has no wire to record; `--record-ios`
  runs scripted real-handler games instead (`server/testUtils/iosScenarios.js`:
  memoryDb, fake timers, seeded RNG, the exact iOS payloads) and simulates
  nothing; the sim's own output is unchanged without the flag. Five games:
  1 human + 3 bots (two seeds: spectator join, rejoin mid-trick), 4 humans
  (spectator mid-draw, redeal, bore, every reject kind, rejoin mid-bid,
  /lazy, /active, resign), presence (two resignable seats + a rejoin that
  replays them, a lazy owner's drop / lazy rejoin / /active, two resigns) and
  a tournament (rounds 1 and 2, a spectator via spectateTournamentGame).
  Checkpoints are dense (every step that changed a viewer's log: draw, bot
  turns, trick resolving, presence) in the draw and in each scenario's
  scripted hands, elsewhere at the main seat's turns and every handComplete,
  which keeps the fixtures at ~8 MB. They use the real BotStrategy, so a bot
  or RNG change needs a re-record and then `xcodebuild test`.
- Done-when (a): reducer and handler replays (the handler one through every
  handler's table route and ActionCoordinator, the clock following the
  recording) match the server snapshot at every checkpoint (~2,900) and the
  final one. The projection (`Support/TableProjection.swift`) lists what it
  leaves out and why: notably the log, whose live lines are the client's
  strings (as the App Store build) while a snapshot carries the server's.
- Done-when (b): the live-replay node tree equals a fresh render of the
  server snapshot at every checkpoint, and after every recorded event a no-op
  re-render changes nothing with nothing left in transient and no collect
  open; `testLiveAnimationsConverge` runs LiveAnimator in a window and fails
  (skips only when a probe action shows SpriteKit does not tick).
- Done-when (c): recorded rejects and timeouts restore the card.
- The contract v2 fixtures (folder reference `v2/`): strict decode, mapping,
  idempotent render.

## Table layout (roadmap item 25)

`SpriteKit/TableLayout.swift` is a pure function (CoreGraphics only) of the
scene size and `TableChrome`, which GameContainerView measures:

- `safeArea`: the table pane's insets (the SpriteView ignores the safe area,
  so the scene size is the pane size plus these insets),
- `topBar`: the measured ScoreBar height, `cornerButton`: max(Leave, Log),
  placed `topBar + 8` below the safe top (an obstacle at both top corners);
  `.zero` where Leave / Log are in the vertical bar (below),
- `bottomBar`: the lazy / spectator pill + 12 padding,
- `fold`: the active division region in scene coordinates (item 27),
- `occlusions`: system UI over the app (`GeometryProxy.reservedRegions`,
  iOS 27.1 SDK); a full-height strip on a side edge (the iPad Air reports a
  32 pt one on the left in landscape) widens that side's inset, and the
  Leave / Log button moves in by the same amount (`occludedLeft/Right`);
  any other occlusion joins the corner obstacle on its side with its part
  inside the top quarter.

Algorithm (first written as the reference model `layout_ref.py`, a planning
tool kept outside the repo; the golden values in TableLayoutTests are frozen
from it and TableLayout.swift is the source of truth since item 27): the
bottom bar is honoured first and dropped only when nothing fits with it
(then the pill overlays the bottom of a read-only hand); for the hand scale
s = 1.0, 0.95 ... 0.80 and the trick scale k = 1.0 ... 0.70 (0.60 in a
tabletop split) the first pair that fits wins. The hand sits 12 pt (or bar
+ 6) above the safe bottom, its overlap is min(35s, (safe width - 16 - 100s)
/ (n - 1)), so 13 cards fit at 375 pt; a window too narrow for an 18s step
(320 pt Slide Over) takes a smaller s first.
Zoom (owner, 2026-11-12, "grow to fit"; `TableLayout.zoom`): a pane at least
700 pt on its short side (`zoomMinSide`: every iPad full screen, a large split
or Stage Manager window; never a phone or the Duo) tries zoom 1.4, 1.35 ...
1.05: the same solve on the pane and chrome divided by the zoom, kept when it
is still zoom 1's table there (s = 1, the same k, seat mode, seat-row form,
bottom pill and fold handling, and the disconnect banner's clear spot where
zoom 1 has one: `zoomBannerReserve` 60 pt always, and while a taller banner
shows (`TableChrome.banner`, measured: two players + the timeout row 123.5 pt)
that banner, so the zoom steps down while it is up; banner rects are 420 pt,
i.e. 420 / zoom scene units, wide). The zoom is chosen for the pane with the
chrome that changes during a game at its tallest (`zoomChrome`: score bar
>= `zoomTopBar` 110, it measures 71 / 81 / 90 pt; corner buttons >= 80 x 51;
a bottom pill, while one shows, >= 56), then the measured chrome is solved at
it, so the table keeps its size through a game (verifier F2: cc2bb72 went
1.20 -> 1.15 -> 1.10 on an iPad 11 landscape as the bar changed); only a role
change (a spectator's or lazy player's pill) or a banner taller than the
reserve moves it. `TableLayout.init` is memoized (`LayoutCache`, 128 entries).
The scene takes SwiftUI's chrome from every view pass (`GameSKScene.takeChrome`:
the latest of a burst, on the next main-queue turn) as well as from
`onChange(of: chrome)`, which SwiftUI drops when it fires twice in a frame (the
presence-mixed fixture kept the score bar's first, wrapped 109.5 pt and a 109 pt
banner in the scene: the "109 pt" bar of the cc2bb72 probes). The disconnect
banner is placed from the pane's layout of the same pass (it sits in the table
layer's GeometryReader, under the log drawer).
The outputs are scene units; GameSKScene
draws through an `SKCameraNode` scaled 1 / zoom (none at zoom 1), so cards,
seats, names, bubbles, pips, history and the 8 pt gaps grow together, and
`window(_:)` maps scene rects to pane points for SwiftUI (the bid panel's
cells, HSI's slot and the voice button grow with it; their type stays Dynamic
Type). Measured: iPad 13 1.4 both ways, iPad 11 / Air 11 1.4 portrait and
1.1 / 1.05 landscape (the worst-case score bar and the banner reserve), mini
1.4 portrait and 1 landscape, a half split 1; with presence-mixed's 123.5 pt
banner up, iPad 11 portrait 1.25, mini portrait 1.15, iPad 13 landscape 1
(zoom 1 is the only scale with room for it there), iPad 13 portrait 1.4. Every pane under 700 pt lays out value for value as
before (`TableZoomTests`' LayoutDigest, pinned from main 6aab8f5). Scene text
is drawn for the device's largest zoom and scaled back (`drawForTableZoom`),
so the camera never upscales a label.
The bid band (340 x 140, centered) is reserved above the lifted hand even
while the panel is hidden. The trick cluster (cards 80k x 116k, offsets
from the card size) is centered between the floor (lifted hand + 6, or the
tabletop fold + 6) and the partner (below the top bar and the corner
buttons); side seats sit at the table radius in a "row" (beside the
cluster) or "raised" (above the side cards) mode; the history goes left of
my trick slot (Q2), room for my seat's row right of it (Q3, `accessory`: a
124 x 48 row or an 84 x 76 stack, kept clear of the right seat's bid bubble;
the row itself is `seatRow`, see "My seat's row" under iOS 1.2.0), my bid
bubble left of my slot. A book fold puts the cluster on the wider page and keeps the seats off
the hinge, a spectator's bottom seat included (it sits under the cluster);
a seated player's 13-card hand and the bid band are wider than a page and
span the hinge. A tabletop fold puts the table above it (the cluster rises
until the history and HSI / voice fit under the side cards) and the hand
and bid band below it; on the open Duo in landscape (951 x 669, or the
572 x 669 pane beside the side panel) that takes s 0.85-0.9 and k 0.6-0.65,
and with the largest ScoreBar (84 pt) or a hinge over ~20 pt the fold is
ignored instead. When nothing fits (windows under ~660-720 pt tall at narrow
widths, 320x568, 678x466, an iPad Stage Manager window around 700 x 500) the
layout is `isDegraded`: s = 0.8, k = 0.7, positions clamped into the safe
rect, and parts may overlap.

Exempt pairs (never on screen together; `TableInvariantTests` proves the
facts over every recorded log): the bid band vs the trick cards, history,
accessory and my bid bubble (the panel shows only with an empty trick and
history); every bid bubble vs the history; the other seats' bid bubbles vs
trick cards other than my provisional one.

Relayout (`GameSKScene.relayout(animated:)`): `didChangeSize` and every
chrome change build a new layout and every manager's `apply(layout:)` moves
the existing nodes: seats, hand cards (a running move is re-aimed, a lift
or lower in flight is cut short, a lifted card stays lifted), trick cards
and their scale, history place and spacing, bid bubbles (a pop keeps
going), chat bubbles and effects in the transient layer; then the latest
model re-renders (the game-over table too). Size changes are instant; a
fold-only change glides with the scene animator. Trick collects and
handsDestroyed fades in flight finish at their old target (<= 0.4 s,
fading); the collect gate is untouched. A redeal's handsDestroyed moves the
hand sprites into the transient layer at their on-screen place and size
(converted from the scaled hand node) and fades them there. An unchanged
layout is a no-op,
so the two relayouts of a rotation (size, then chrome) are idempotent.
Every layer stays at the scene origin; the hand node carries the hand
scale (`handSlots` are local units), trick sprites are 100 x 145 at 0.8k
(an adopted hand sprite keeps its world scale and scales to it), and
SceneDump tags a scaled container (`scale=`).

Tests: `TableLayoutTests` (frozen golden values; no intersections in
TableLayout's own rect model at the seven item sizes plus the SE / Duo at
zero insets, the docked inner landscape and the measured Duo / iPad chrome,
topBar 70 / 84, the pill; the folds the app really hands TableLayout, seated
and spectating: tabletop and undocked book at 669 x 951, tabletop at 951 x
669 and 572 x 669 (a book fold at 951 x 669 is always docked, so it is not
a TableLayout case); occlusions; hand fit; fuzz 320...1400),
`SceneLayoutTests` (real node frames: a 13-card bid turn with lifts, trick
with hand, spectator, a lazy player's hand with the pill, chats from every
seat, all at the listed sizes plus the measured chrome; the reachable folds
with every seat, a spectator's bottom one included, trick cards and bid
bubbles off the fold and, in tabletop, the hand and bid band below it; the
handsDestroyed fade in place; the bid panel <= 340 x 140 and ScoreBar <= 84
at capped Dynamic Type), `SceneResizeTests` (resize mid-replay equals a
fresh render, the in-flight iPad rotation, transient, game end),
`TableInvariantTests`.

### Leave / Log in the vertical bar (iOS 27.1)

Where the system shows the vertical bar (the Duo's side column with the status
bar: closed, open in landscape, book pose) Leave and the game log toggle are
standard toolbar items (`.topBarLeading` / `.topBarTrailing`) that the system
lays out in that column under the status bar (and folds into its overflow menu
when Live Activities need the room); the corner buttons are not drawn there and
`chrome.cornerButton` is `.zero`, so the table uses the corners. Everywhere else
(open portrait, other phones, the iPad, iOS < 27.1) nothing changes: corner
buttons, no navigation bar. Detection: `EnvironmentValues.toolbarVerticalEdge`
(nil where the system never places a vertical bar; UIKit's
`traitCollection.verticalBarEdge`), not the window size; `ui.pose` ends with
`vbar trailing|-`. `GameContainerView` is `VerticalBarHost`
(`Views/Components/VerticalBarHost.swift`: an iOS 27.1 `NavigationStack` +
`toolbarVerticalEdge`) around `GameScreen`, which owns all the state and adds the
toolbar; the stack wraps the game on every iOS 27.1 device, with the bar hidden
where no vertical bar is used, so a fold never rebuilds the screen. Two UIKit
details: the hidden navigation bar still sits 24 pt down in vertical-bar mode
(zero height) and would end the content's top safe area there, and it takes its
full height for the first pass after launch, so the screen ignores the
container's top safe area and re-adds the window's top inset (measured outside
the stack; `verticalBarChrome`); and the stack lays its root out once at zero
size (the ScoreBar wraps to 120-170 pt there), so the table pane measures
nothing until it has a size. The vertical bar draws a toolbar badge only when it
builds the item, so the Log item's identity follows the unread count. During the
draw both items are disabled (the corner buttons sat under the draw overlay).

The main room and the two lobbies use the same host (each view is a
`VerticalBarHost` around a private `…Screen` that owns the state). In the
vertical bar: the main room's header row is not drawn and its controls are
toolbar items, New Game / Tournament / Stats (`.topBarLeading`, tinted like the
header) and Online / Account settings (`.topBarTrailing`); the online count moves
to the chat header, because the vertical bar lays out symbols only (a text or a
custom-view label lands outside the column, seen with the 27.2 SDK) and a badge
reads as an alert. The game and tournament lobbies' "‹ Leave" is the leading
toolbar item and the title leads the header row; Ready, Begin, Cancel and Add Bot
stay in the content (the tournament's Leave is disabled under the results
overlay, which covered the header button). Elsewhere these screens are
pixel-identical to before. Their dividers and the lobby list's rows paint their
backgrounds only up and down (`ignoresSafeAreaEdges: .vertical`), so nothing
runs under the status column. `LobbyControlsTests` (UI plan) checks that each
control exists once, sits in the column when `ui.pose` reports a vertical bar
(and that one is reported in `TEST_RUNNER_BAB_POSE` closed / open-landscape),
that no content button reaches into the column, and that Stats opens the
leaderboard.

### Lobby chat on the right (regular width)

Owner decision 2026-11-09: on regular width (`horizontalSizeClass == .regular`:
the iPad in both orientations, the open Duo in every pose, which reports
regular/regular) both lobbies put the chat in a right-hand column, as the main
room does; compact (other phones, the closed Duo) is pixel-identical to before.
Game lobby: one `ScrollView` and one `AnyLayout` (`VStackLayout` compact,
`LobbySplitLayout` wide) over the same three children (header + players + Add
Bot, chat, Ready), so a size-class change keeps the chat field's identity, focus
and draft; wide = the header, players and Add Bot at the top of the left 55%,
Ready at its bottom, the chat (with a "Chat" row as tall as the header) filling
the right column. Tournament lobby: two branches (the draft lives in
`TournamentState`); wide = header, player list (the rest of the height,
scrolls) and the buttons on the left; on the right the scoreboard and the
active tables when there are any, sized to their content, then the chat with a
240 pt minimum: when both no longer fit (8 players and two tables in landscape
with the keyboard up) the standings scroll in what is left. Both use
`CappedAboveChat` (content above a chat that fills the rest, capped so the
chat keeps its minimum, scrolling inside the cap). While more of it is below
the cap (iOS 18+, `onScrollGeometryChange`) its bottom 32 pt fade out toward
the chat, and its scroll indicator flashes when it appears, so a cut-off row
(8 players on a phone or the closed Duo: "ora" half under the chat, already
so at 5f81865) reads as a list that scrolls rather than a broken layout;
scrolled to the end, nothing fades (`TournamentListReachTests` scrolls every
row fully into view).

Compact tournament lobby (owner follow-up 2026-11-09; phones, the closed Duo):
the chat is pinned and always on screen, as in the game lobby. Header, then
the players, scoreboard and active tables in one ScrollView sized to its
content, then `TournamentChatView` filling the rest (its field never below the
fold, its messages no longer nested in an outer ScrollView), then the buttons.
Rule: the chat keeps `min(220, 0.55 × H)`, H = the height between the header
and the buttons (closed Duo / iPhone 17 / 17e portrait: 220 pt, the players
above it scroll; at accessibility sizes ~150-200 pt); with few players and no
standings the top takes its natural height and the chat the rest. When H would
be under 200 pt (a short compact window, accessibility sizes with the host's
three buttons) the buttons scroll with the players instead of staying pinned,
so the field keeps its room. Compact iPhones stay portrait (`AppDelegate`
mask), so a landscape phone is not a compact case here. Keyboard (compact):
the screen's GeometryReader ignores the keyboard and a clear view in the
ZStack (compact only: in the wide layout it changed the system chrome's
pixels) measures the room above it; the chat is padded so its field sits on
the keyboard's top, the top section shrinks, and the keyboard covers the
buttons (as Messages does; tap outside or drag the messages to dismiss it).
Keyboard: in the wide layouts only the chat column makes room
for it (game lobby: the layout ignores the keyboard and the chat is padded by
the measured overlap; tournament: the left column ignores it), so typing never
moves the players or Ready. Book pose (a vertical division with both pages at
least 240 pt, `FoldReader.bookHinge`; the Duo partially open in landscape:
455.5 pt left page, 40 pt hinge): the left column ends at the hinge and the
right one starts after it, with no rule between them (the hinge divides them),
so no content spans the hinge, as on the table; otherwise the split is 55%
(the main room still splits at 55% in book pose). `HingeTick` re-reads the fold
at the same window size. Fixtures `tournament-round` (round 3 in play:
scoreboard, two active tables) and `tournament-between` (round 2 complete).
`LobbyControlsTests.test…ChatPlacement` asserts the chat field is right of the
player list on regular width (and that the iPad reports it) and under it on
compact (the tournament's player list may run on, scrolled and clipped, under
the pinned chat: it must start above the field and leave it hittable); on regular width it relaunches with `-uiFold book` and asserts the
players end before the synthetic hinge and the chat field starts after it.
`LobbyControlsTests.testTournamentChatFieldOnScreen` (`tournament-round`, 8
players and the standings) asserts the chat field is inside the window and the
safe area and hittable without scrolling, then types and asserts it is still
hittable, above the software keyboard when one shows (the simulator panel can
attach a hardware keyboard, as on the closed Duo here; the iPhone 17 shows the
software one) and keeps the draft. Neither UI-plan destination shows a
software keyboard in the window (closed Duo: hardware keyboard, the software
one parked below the window; iPad: wide layout, no
keyboard padding), so the plan alone never exercises the compact keyboard
padding (`visibleHeight` / `.padding(.bottom, keyboard - buttonsHeight)`). The
verification recipe for lobby or keyboard changes adds this one test on an
iPhone 17: `xcodebuild test -testPlan BABOnlineUI -destination 'id=<iPhone 17>'
-only-testing:BABOnlineUITests/LobbyControlsTests/testTournamentChatFieldOnScreen`
(there, zeroing that padding fails it: the field is left under the keyboard;
without a software keyboard the test records a "keyboard-overlap check
skipped" activity instead).

## Fixture mode and Duo poses (roadmap items 26, 27)

Fixture mode (Debug only): `-uiFixture <name>` seeds the app from a v2
snapshot (or `UI_FIXTURE_SNAPSHOT`), or shows a static screen (`main-room`,
`game-lobby`, `tournament-lobby`, `sign-in`); `game-end` adds a gameEnd
(also `game-end-spectator`, `game-end-tournament`; `-uiNoEndStats YES`
leaves out the per-player stats). GameEndView shows the web score modal's
stats (gameEnd `playerStats`: Player, Bids, Tricks, Faults, Avg HSI; one
VoiceOver element per player; stacked at accessibility text sizes or where
the five columns do not fit; none when the payload has no `playerStats`):
`GameEndStatsTests`, `GameEndStatsUITests` (it scrolls the results' own scroll view, never
`app.swipeUp()`: on the open Duo XCUIApplication's frame is the portrait 669x951 while the
window is landscape 951x669, and an app-relative swipe there never scrolls the results, so
Return to Lobby looked unreachable at AX5 although a person's swipe reaches it). A UI test that
scrolls a sheet or list swipes `app.windows.firstMatch` for the same reason (the reveal helpers in
`ProfileUITests`, `TournamentExtrasUITests`, `BadgesUITests`, `AdminPanelUITests`, `SoundToggleUITests`,
`AuthScreensUITests`, `FamilyLobbyUITests`; `app.swipeUp()` dragged sideways there).
`game-lobby-bots` is the game lobby with two bots that are not ready (my seat
ready): there removeBot and addBot change the list the way the server answers
them (`UIFixture.emulateLobby`: a removal keeps the humans ready, server #248)
and show in the `fixture.sent` probe as `removeBot:<id>` / `addBot`
(`LobbyRemoveBotTests`). `-uiLobbyRejoin YES` there holds the moment a
restore's lobby re-entry is unanswered (Ready, the remove controls and the
chat's Send wait, Leave goes to the main room; `SessionPendingTests`).
No socket on any path (`SocketService.connectionsDisabled`: launch,
foreground, Settings), no voice and no microphone prompt
(`VoiceChatManager.voiceDisabled`, every start path, also in Xcode
previews), avatars show initials, the sign-in screen shows the connected
form. `-uiFold book|tabletop` fakes a 20 pt division at the window center
(the composition only, not the API; `-uiFoldAt <f>` moves it f of the window off
centre, book + right, tabletop + down: a phone's window ignores the centred fold,
so `testOnAFoldTheDealKeepsOffTheHinge` moves it to where the layout keeps it); `-uiEffect rainbow|b|2b|3b|4b|ot|all` holds
the effects on the table. Accessibility probes: `ui.pose` ("WxH
t/l/b/r topBar N fold F occlusions N sc H/V vbar E", the window's size
classes and the vertical bar edge), `table.layoutCheck` ("ok" when every stable node is inside
the safe rect), `table.state` (lifted card, refreshed on a tap too; hand and
trick counts; the scene's didMove count). The UI tests are their own test
plan (`-testPlan BABOnlineUI`); the default plan is unit tests only. README
"UI tests and screenshots" has the commands.

Measured in fixture mode (Xcode 27.2 simulators, `ui.pose` and the
`[Layout]` line):

| Device / pose | Window | Insets t/l/b/r | ScoreBar | Leave/Log | Layout |
|---|---|---|---|---|---|
| iPhone Duo, closed | 466 x 678 | 0 / 0 / 34 / 84 | 75.3 | 79.7 x 50.3 | s 1, k 0.85, raised |
| iPad Air 11-inch (M4), portrait | 820 x 1180 | 32 / 0 / 20 / 0 | 75.5 | 80 x 50.5 | s 1, k 1, row |
| iPad Air 11-inch (M4), landscape | 1180 x 820 | 32 / 0 / 20 / 0 | 75.5 | 80 x 50.5 | s 1, k 1, row |

The closed Duo reports no top inset and an 84 pt trailing inset for the
whole height (the clock / Wi-Fi cluster on the right edge): the table and the
ScoreBar stay left of it. (The Leave / Log column of this table was measured
before they moved into the vertical bar; the closed Duo now lays out with
corner 0 x 0: s 1, k 1, raised.) `reservedRegions(kind:
.occlusion)` is empty there, so `chrome.occlusions` stays empty (the code
path merges an occlusion in the top quarter into the corner obstacle). The
rows are in TableLayoutTests. The open poses (669 x 951, 951 x 669) are
covered by the layout tests with assumed insets (24/0/20/0 and 0/59/21/59);
their real insets still have to be read from `ui.pose` (below).

Orientation: a phone whose display is at least 600 pt on its short side
(the open Duo's 669 x 951) turns to landscape; every other phone, the closed
Duo (466 x 678) included, stays portrait; the iPad turns freely
(`AppDelegate.mask`). The rule reads the display, not the size classes: the
short side is the same in both orientations, so the mask cannot flip back
after the rotation it allowed (a size-class rule would, if the open Duo's
landscape window reports compact height). Folds (27-4), whichever way the
Duo's hinge turns out to run: tabletop (a horizontal division, in portrait
or in landscape) puts the table above it and the hand and bid panel below
it (ignored when the window is too short to split, e.g. the closed Duo);
in landscape the side panel stays and the table pane gets the same split.
Book (a vertical division) docks the game log on the right page from the
hinge (the table takes the left page) and the scene never spans it, when the
right page is at least 240 pt and the left one 375 pt (the open Duo in landscape); otherwise (open
portrait, ~325 pt pages) the table spans both pages with its cluster and
every seat on the wider page, or ignores the fold when that would crowd the
seats. The open Duo in landscape without a fold docks the log as a 320 pt
side panel (the Log button collapses it); the iPad keeps the drawer.

Pose procedure (the Duo's pose cannot be scripted: the iOS 27.2 SDK has no
posture API in XCTest, `simctl` has no posture command, and powering the
outer display off with `simctl io ... screenConfig` leaves the app in the
closed pose): open Device Hub, pick the iPhone Duo, use its posture control
(closed; open portrait / landscape; partially open for tabletop and book),
then run `TEST_RUNNER_BAB_POSE=<closed|open-portrait|open-landscape>
xcodebuild ... test -testPlan BABOnlineUI -resultBundlePath <r>` and
`iOSClient/scripts/ios-screenshots.sh <r> <dir>` (screen 0 is the outer
1398 x 2034 display, screen 1 the inner 2006 x 2852; `--simctl` gives the
exact 2007 x 2853). `TEST_RUNNER_BAB_POSE_CHANGE=1` runs PoseChangeTests,
which wait 120 s for a fold or unfold with a lifted card / a selected bid.
Device Hub's posture buttons (Closed / Partially Open / Open) answer
background accessibility presses, so an agent with a Device Hub grant can run
this without taking over the screen. Orientation: `XCUIDevice.orientation`
does not turn the Duo's window (DraftRotationTests skips there); the
simulator's own rotate (Device Hub "Rotate", or the iOS Simulator tool's
quarter turn) does.

Recorded 2026-11-09 (iOS 27.2 simulator), `ui.pose` as
window, insets top/left/bottom/right, size classes:

| Pose | Window | Insets | Fold (`[Regions] division`, proxy-local) | Size classes |
|------|--------|--------|------------------------------------------|--------------|
| Closed | 466 x 678 | 0/0/34/84 (status column on the right) | none | compact/regular |
| Open portrait | 669 x 951 | 82/0/34/0 | none | regular/regular |
| Open landscape | 951 x 669 | 0/0/34/84 | none (side log panel on the right, table pane 546 x 669) | regular/regular |
| Partially open, portrait | 669 x 951 | 82/0/34/0 | (0, 373.5, 669, 40): horizontal hinge, 40 pt, centred -> tabletop | regular/regular |
| Partially open, landscape | 951 x 669 | 0/0/34/84 | vertical hinge -> book (table on the left page, 455.5 x 669; log on the right page) | regular/regular |

Open portrait cannot be ruled out by the app: on the inner display iOS 27.2
ignores a landscape-only `supportedInterfaceOrientationsFor` mask (the window
stays portrait) and refuses `requestGeometryUpdate` with UISceneErrorDomain 101
"The current windowing mode does not allow for programmatic changes to interface
orientation" (tried 2026-11-09). In open portrait iOS reserves an 82 pt band
across the top for the status bar and reports no frame for the clock (status bar
frame 2 pt tall, no active occlusion region), so the score bar stays below it,
as the home screen's icons do. The band shows the felt: the score bar's
background stays inside the safe area on every device (owner decision 2026-11-09),
so system zones (status band, Dynamic Island, the Duo's vertical bar) read as table.

Results: the BABOnlineUI plan passes in closed, open-portrait and
open-landscape (21 run, 0 failures; skips: the 2 opt-in PoseChangeTests,
RotationTests (iPad only) and DraftRotationTests (see above));
PoseChangeTests passes (open landscape -> closed mid-bid keeps the selected
bid, closed -> open mid-trick keeps the lifted card); live on a local server:
draft survives rotation and fold, bid selection survives rotation, a lifted
card survives fold and unfold, the trick collects across a fold.

## Card textures, effect art, avatars (roadmap item 28)

- Card faces (`CardTextureGenerator`): one texture per face, drawn at the largest
  on-screen card (`TableLayout.maxCardPoints`, 100 x 145 pt: the hand at s = 1;
  trick sprites are 0.8k) times the screen scale, 8-bit sRGB: 300 x 435 px
  (522,000 bytes) on 3x, 200 x 290 on 2x; 54 faces = 28.19 MB on 3x, 12.53 MB on 2x (measured by
  `AssetEfficiencyTests`; the pre-aea0ebb renderer drew 900 x 1305 px, 4.7 MB each).
  Linear filtering, no mipmaps (the smallest static card is 0.48 of the texture;
  `usesMipmaps` changed nothing in SpriteKit on the 27.2 simulator). The 54 faces
  are rendered off the main thread when a game lobby, tournament lobby or the game
  screen shows (`prewarm()`, once per process); the lock-guarded cache keeps the
  first texture stored for a card, and a face not yet prewarmed renders on demand.
  Since the table zoom (2026-11-12) a device that is not a phone renders for its
  largest zoom (`CardTextureGenerator.textureZoom` 1.4: 280 x 406 px on a 2x iPad,
  54 faces = 24.55 MB); a phone's stay 1:1 at zoom 1 (300 x 435 on 3x, unchanged).
  Avatar circles render at the same factor.
  Until 1.2.2 no table sprite used the card back (the draw for deal is SwiftUI; 1.2.2's
  opponent fans draw it at their own size, `CardFanNode.backTexture(_:)`): since 1.2.1 it
  is the web's red lattice, rendered at the draw card's own size
  (`cardBackImage(width:colour:)`, 1:1, hinted for that density), which `prewarm()` renders
  for the key window's draw size; `cardBackTexture(colour:)` (unused) draws the same lattice.
  From 1.2.2 (12) the back alternates red / blue by hand as the web's (`CardBackColour.forHand`
  = cardFaces.js `backFrameForHand`: no hand, the draw and odd hands red, even hands blue,
  card.backRed / card.backBlue via `Theme.CardBack.ink(_:)`; the blue back is the red one's
  drawing in the other ink). The draw's deck and face-down slots are always `.draw` (red:
  before hand 1, the web's handNo 0); the fans take `TableRenderModel.back`, the deal's
  `handNo` (HandSequence, which a zero-bid redeal keeps, so the switch comes with the next
  hand's deal; a rejoin or spectator join reads the snapshot's `deal.handNo`), and
  `CardFanNode.update(count:colour:)` retextures its sprites when only the colour changes.
  iOS draws no other back (no face-down trump, no face-down won tricks), so the web's
  whisk rule (a sprite keeps the back it was drawn with) has nothing to apply to: the fans
  are empty between the last trick and the next deal. One fan texture per colour per
  process (the blue one renders when a table first reaches hand 2, on the main thread, a
  few milliseconds). Tests: `CardBackColourTests` (the rule on the web's inputs, the model,
  every recorded game from its first deal counted the web's way, the scene's fans live,
  rejoined and spectating), `CardArtTests.testBlueBackIsTheRedOneInTheBlueInk`,
  `TableParityUITests.testTheCardBacksAreTheHandsColour` (`-uiHandNo <n>`, probe
  `table.extras` `back=red|blue`).
- Effects: the rainbow, bore and OT sprites keep their art's aspect inside their
  box (128 x 118, 80 x 80, 120 x 120). No larger art exists (client/assets has the
  same PNGs): b/2b/3b/4b/ot are registered as 3x (their pixels are ~3x the box),
  rainbow1 (128 x 118 px at 128 x 118 pt) stays 1x and is still upscaled.
  Cards.xcassets (56 unused 64 x 64 PNGs) is gone; the launch screen uses
  LaunchBackground (4af29fa).
- Avatars (`AvatarTextureCache`): one pre-cut circular texture per picture (no
  SKCropNode), one fetch per stock picture however many seats or games ask, a
  generation token drops loads for a picture the seat no longer shows, one avatar
  sprite per seat. Opponent seats are built once per layout and reload only when
  the picture changes (item 23).

## iOS 1.2.0 (build 6, live 2026-11-13): the release after 1.1.0 (roadmap 29 track)

Version: `MARKETING_VERSION` 1.2.0, `CURRENT_PROJECT_VERSION` 5 at the
release source (92d0c75); the App Store build is 6 (build 5 + the new app
icon, approved and live 2026-11-13); 1.2.1 follows (build 7 on TestFlight,
build 8 next; Info.plist
reads them; `ReleaseMetadataTests` pins build >= `minimumBuild`). Build 3
was uploaded but never submitted; build 4 adds the owner's two changes from
the screenshots (2026-11-12: my pips in my seat's row, HSI in the bid panel;
below) and was pulled from review; build 5 keeps them, and 6, the release,
adds only the icon. The upgrade gate gated builds < 3 (1.0.0 and 1.1.0;
MIN_IOS_BUILD 3, the gate PR #234, once 1.2.0 was live); since 1.2.9 is live
it gates every build < 58 (MIN_IOS_BUILD 58; 41 since 1.2.7), these 1.2.0 and 1.2.1 builds
included (`upgradeGate.test.js` "1.2.x build %i is gated now"). It works against today's server and against
the server after the V1 removals: `cardPlayed` is read as `trumpBroken ?? trump`, chat
routes on `isSpectator` (`type` only for an older server), and the server's
failures arrive as `error` and/or `serverError`.

- **Spectators** (`contract/V1_REMOVALS.md` "iOS spectator badge"):
  `spectatorsUpdated` decodes to `ServerEvent.spectators` with seq nil, so the
  gate applies it at once (also while a gap is buffered) and never moves
  `lastSeq`; a list for another gameId is dropped. `PlayersSlice.watching`
  (`WatchingList`) comes from the event and from every snapshot's `watching`;
  `spectatorCount` keeps the socket-count meaning. The badge is SwiftUI
  (`SpectatorBadgeView`, eye.fill + count, a 44 pt target, hidden at 0,
  "99+" past 99, VoiceOver "2 people watching" with the real count; its text
  stops growing at Dynamic Type .large, where "99+" still fits the layout's
  60 x 44 pt `spectatorBadgeSize` (`SpectatorBadgeFitTests` hosts the view at
  every text size; a wider rect no longer keeps clear on a 375 x 667 phone),
  and a long press shows the Large Content Viewer; a tap opens a popover: names with avatars,
  "(you)", scrolling past 8 rows, "and N more" past the server's 50) placed at
  `TableLayout.spectatorBadge(spectating:)` (`TableLayout+Spectators.swift`, a
  pure function of the solved layout; it does not move anything else):
  seated, right of my seat's row, else above it at the right edge (both 8 pt
  from the row), else the
  nearest clear spot along the edges; spectating (no hand), the bottom-right
  corner above the pill. It keeps clear of the hand, my seat's row (by 8 pt),
  the trick cards, every seat (glow, name, bid bubble), the history and the
  corner buttons; on a packed table (375 x 667 at zero insets) it may cover
  a bid bubble or the history, never the rest; the bid band is exempt: like
  my seat's row, the badge hides while my bid panel shows. A spectator's chat (`isSpectator`, with or without a
  position: a watching owner's line has none) is
  `TableAnimation.spectatorChatBubble` -> `SKChatBubbleManager.showSpectator`:
  "Name: text" in a green bubble (`spectatorFill`, white text, at most 200 pt
  wide) above the badge (else beside or below it, else higher up its edge,
  else the clear spot nearest the first; `spectatorBubbleCenter`; seated,
  never over the bid band, which the panel would cover; on a phone it may
  cover an empty trick slot, as a seat's chat bubble can, never a seat, the
  hand, HSI / voice, the badge itself or the bottom pill's strip
  (`bottomBarRect`: "Spectating / Exit", the lazy pill; a long line on the
  Pro Max sat under it before 1.2.0 (3)); a seat's chat bubble's last resort
  also stays above that strip), one at a time, the seats' lifetime and two
  lines (`SKChatBubbleManager.fitTwoLines`: SKLabelNode wraps past
  `numberOfLines`, so a longer text drops words and ends in "…"; "two lines"
  is measured with two unwrapped lines of the message's own glyphs
  (`twoLineHeight`), since a line with an emoji is taller than a text line:
  13 pt, two text lines 32 pt, two emoji lines 45 pt, three text lines 47),
  shown even
  before the coalesced list makes the badge appear; players' lines keep their
  seat bubble. Debug: `-uiChat "lou|text;2|text"` holds spectator / seat
  lines on a fixture table for screenshots.
- **Replay**: the harnesses no longer skip spectatorsUpdated and the
  projection compares `watching`, except while a spectatorsUpdated reaches
  the viewer within 1 s of the checkpoint (`RecordedGame.watchingInFlight`:
  the server coalesces 250 ms and fills a joiner's picture in after its
  lookup, while a snapshot shows the list at once).
- **Voice TURN** (V1_REMOVALS "iOS TURN"): `Voice/IceServerStore.swift`.
  `VoiceChatManager.initialize` asks in parallel with the microphone prompt and
  buffers peers / offers until the answer (<= 4 s, else STUN) is in;
  `rtcConfiguration(_:)` maps the entries to `RTCIceServer(urlStrings:username:credential:)`.
  Recovery per peer (`VoiceRecovery`): `RTCIceConnectionState.failed` or no
  connection within 20 s -> one restart (lower socket id refreshes the ICE
  servers and offers on a new connection; the other refreshes and waits 15 s),
  then `PeerInfo.isUnavailable` ("voice unavailable" in the voice panel); a
  later offer from the peer retries. The DEBUG log prints only "ICE servers:
  TURN (n servers)" / "STUN only"; `IceServerEntry`'s descriptions leave the
  credential out. End-to-end audio cannot be checked in the simulator.
- **Voice peers without socket ids**: the speaking glow finds the seat by the
  peer's username (`TableRenderModel.seat(forVoicePeer:username:)`: a seat's
  owner, so a lazy seat's bot still glows for its owner), the seat socket id
  only as a fallback; `closePeer` turns the glow off before it forgets the
  username.
- **`serverError`**: SocketService listens to it next to `clientEvent: .error`;
  `ServerErrorDeduper` drops the other channel's copy (same handler, or the
  same message without one, within 1.5 s), so a failure shows one toast and
  runs `routeTableError` once; a repeat on the same channel is a new failure.
  `WirePayload.ServerError` decodes both shapes (`type` / `code`).
- **`clientHello`** (`Networking/ServerConfig.swift` `ClientHello`): `{client:
  'ios', version, build, caps: ['avatarUrl']}` on every connect, before
  restoreSession. From then on custom pictures come as URLs:
  `Opponent.pictureKey` is the seat's `avatarUrl` (positionUpdate.avatarUrls,
  gameStart.avatarUrls, playerActiveMode.avatarUrl, the snapshot seat's, a
  rejoin carrier's `avatarUrls` as a hint, or the one held for that username),
  else the stock number / inline picture, which is also the fallback when the
  URL fails (`OpponentHandNode.fallbackPic`). `AvatarTextureCache` loads
  `/avatar/<name>?v=` paths through `AvatarLoading.load(path:)`
  (`HTTPAvatarLoader`: same origin only, URLSession's shared cache; the
  versioned URL is immutable) with one fetch per version.
- **Resign offer**: the reducer clears it on the offered seat's
  `playerReconnected` and `playerActiveMode`, on any `playerResigned`, when a
  new `resignationAvailable` moves it, and on every snapshot (rebuilt from
  `seats[].offered`; a standing idle offer is carried, see below);
  `GameState.resignationAvailable` also hides an offer
  whose seat is no longer resignable. The server's idle-seat offer at a
  tournament table (2026-11-15) is the same private `resignationAvailable`
  (plus `idle: true`) for a seat that never disconnected. 1.2.0 through 1.2.1
  ignore `idle` and mark the seat resignable, so they show "<name>
  disconnected — waiting for reconnection..." over "<name> timed out" +
  Replace with Bot; 1.2.2 reads it ("iOS 1.2.2: table parity with the web"
  below). The server withdraws it with `playerReconnected` for that seat and
  asks again every 90 s while the seat stays idle.
- **Live checks**: Debug builds take `-serverURL http://localhost:<port>`
  (`ServerConfig`, localhost / 127.0.0.1 origins only) for the socket and the
  avatar URLs, so the simulator can talk to a local server that is not on 3000.

- **Per-player trick pips** (owner 2026-11-11; web #215 parity):
  `State/Table/SeatPips.swift` is the projection: each seat its OWN bid as
  slots and its own tricks won (past the bid: gold "over" dots; a 0 bid no
  slots until it wins one), a bore seat (B to 4B) the hand size filled with
  the TEAM's tricks and outlined in the bore chip's red (both rings when both
  partners bore), nothing while bidding or before both partners have bid; a
  seat whose own count is unknown shows its team's tricks out of the team
  total. Counts: `ScoreSlice.tricksByPosition` (`[Int?]`), +1 per
  trickComplete winner; a snapshot's `tricksByPosition` when its team's two
  seats add up to the team's count, else the trickHistory winners when all
  of that team's tricks have one, else nil (`TableReducer.seatTricks`, the
  web's `_seatTricksFor`), so a relaunch, a rejoin and a spectator see the
  same counts. Drawn by `SeatPipsNode`: on each avatar's ring (dots at
  radius 25 inside the 60 x 60 glow rect, so the layout is unchanged) as a
  horseshoe open at the bottom, where the name is (1.2.0 (3): a bore's full
  circle covered "kim" on the Pro Max): the dots and the bore's red arc span
  129 degrees each side of the top (`seatArcHalfSpan`), so nothing reaches
  below `seatPipFloor` (-19 pt; a name's ink starts at -20 at most, an
  accented capital), 45 degrees apart or closer, centred on the top and
  filled clockwise from the left end; and, for my own seat (no avatar), a
  pill of one row up to 7, else two balanced rows (8: 4 + 4, 13: 7 + 6;
  `myPipRows`) in a 56 x 20 box at `TableLayout.myPips`, the first item of
  my seat's row just above my hand (build 4; see "My seat's row" below; in
  build 3 the box sat where my bid bubble was, left of my trick slot); the
  pill sits against its neighbour in the box (`myPipsCenter`). My pips show
  once my bubble is gone. VoiceOver: an invisible element per seat whose
  bid counts, over its footprint ("Ann: 2 of 3 tricks", "Bo: 0 of 1 trick",
  "Cy: Bid 0, no tricks" (a 0 bid draws no slots: `spokenPips`), "Your
  tricks: Team 7 of 10, bore"; identifiers `pips.<position>` / `pips.mine`).
  The drawing nodes (dots, box, bore outline, the history's icons, slots and
  borders) carry a `role` in userData, never a `name`: SpriteKit lists every
  named node in the accessibility tree under its name (about 35 raw
  "pip.3" / "history.team.slot.2" elements per table before 1.2.0 (3)).
  The same rule for the rest of the scene (SpriteKit reads a node with no
  accessibilityLabel by its name): the layers, seats, avatar pictures and
  glows have roles too (`seat.left`, `avatar.image`, `glow.turn`; lookups and
  SceneDump read `name ?? role`), and every node that keeps a name for
  lookups speaks (`SKNode.speak`): cards their `displayName` ("Queen of
  Clubs"; my hand's are buttons, dimmed while illegal, selected while lifted,
  and VoiceOver's double tap lifts then plays, `accessibilityActivate`), a
  seat's name label the whole name, chat bubbles the whole message, bid
  bubbles "Bid 3", effects "Rainbow" / "Double bore" / "Over trump".
  `PolishAccessibilityTests.testEveryNamedNodeReadsAsWhatItShows` walks a
  busy scene; `TableAccessibilityTests` fails on any dotted / underscored or
  layer-name label in the XCUITest tree.
  Colors: Theme.SK `pipBox` / `pipEmpty` / team / `pipOver` (gold) /
  `pipBore` (danger.solid).
- **Bores count as the whole hand** wherever a bid total is shown
  (`Rules/BidTotals.swift`, the web's `rules/bids.js`; capped at the hand):
  the seat pips, the score bar's "Tricks: 2/7" (the team's tricks of its bid
  total once bidding is over; one line, shrinking to 75 % on a 375 pt phone)
  and the trick history's bid border (`TrickHistoryNode`: per row the bid's
  unwon slots as dim boxes and a border in danger.text until the team has its
  total, then success; the web's TrickManager piles). iOS had no bid total
  before (the score bar showed the bids as "3/B" only, the history only the
  won tricks).
- **Restart notice** (owner 2026-11-11, roadmap #17; `State/RestartNotice.swift`):
  the server sends `serverShutdown {message}` about 1 s before it closes every
  socket on every deploy. `SocketService.handleServerShutdown` (registered in
  `SocketService.connect`, next to the serverError listener) records what the
  player would lose (`RestartNotice.place`: a seat (the draw and a lazy seat
  included), spectating, a lobby, a tournament lobby, a tournament game; the
  main room, sign-in, a finished casual game (watched or played: the
  spectator's GameEndView too) and a complete tournament (its results, or
  the last game's end) lose nothing) and the
  ConnectionStatusToast reads "Restarting for an update…" (VoiceOver
  announcement) until the socket is back (a `.reconnectAttempt` counts as the
  drop: Socket.IO-Client-Swift sends no `.disconnect` when the server closes
  the connection and reconnects by itself; 8 s with neither drops the toast).
  After the reconnect the restore paths report: `lost` (restoreSession with
  no activeGameId / activeTournamentId, a failed restore, signIn to the main
  room, rejoinFailed, a `not_in_game` stateSnapshot, tournamentLeft, the
  refused lobby re-entry) or `survived` (rejoinSuccess, a spectator's full
  state, tournamentJoined, the re-entry's lobbyCreated). From the next build
  after 1.2.1 build 9 a restore with no game while the game lobby is on
  screen sends joinLobby instead of going to the main room (`RestoreRoute`,
  `docs/claude/ios-reconnect.md` "Lobby re-entry after a reconnect"), so the lobby's
  `lost` waits for that answer. The
  first `lost` within 2 minutes shows ONE alert ("Server restarted": "Your
  game ended because the server restarted for an update. It won't count
  toward your stats." / "The game you were watching ended ..." / "Your lobby
  closed ..." / "Your tournament ended ..."); later paths show nothing, and
  nothing shows when nothing was lost. The stats sentence holds: stats and
  gameRecords are written only after `gameEnd` (gameHandlers.js
  `recordGameStats`), never on abort or shutdown (`RestartNoticeTests` reads
  the server source). In memory only (the process outlives the restart;
  persisting would put UserDefaults, a required-reason API, into release
  code), so a relaunch inside the window shows nothing.
- **Socket log**: Debug builds no longer set Socket.IO `.log(true)` (it printed
  every payload: the TURN username and credential of voiceIceServers, the
  sign-in / restore payloads). `-socketLog YES` installs
  `Networking/RedactingSocketLogger.swift`, which replaces everything from a
  line's first `[` / `{` with `<redacted>` when the line is about
  voiceIceServers, signIn, signUp or restoreSession or mentions a credential,
  password or token. Release builds never install it (and read no
  UserDefaults for it).
- **VoiceOver** (pre-submission audit): chat Send buttons read "Send" (not
  "Arrow Up Circle"), the table's exit button shows "Exit" and reads "Exit game" for a
  seat and a spectator alike (since 2026-11-12; 1.2.0 says "Leave"), the log drawer's close "Close game log", the voice buttons
  "Mute microphone" / "Unmute microphone" / "Mute <name>"; ready indicators
  "Ready" / "Not ready", medals "1st" to "3rd"; decorative symbols are hidden
  (`AccessibilityLabelSourceTests` fails on an icon-only Button without an
  accessibilityLabel).
- **Disconnect banner**: `TableLayout.disconnectBanner(height:spectating:)`
  (`TableLayout+Banner.swift`) gives the highest full-width strip clear of
  every seat, the trick cards, the history, the hand, my seat's row (pips, HSI, voice),
  the bid band, the badge and the corner buttons: a wide window (the iPad)
  shows the banner there, off the avatars. A phone has no such strip (the
  partner sits right above the cluster, the side seats and the cluster fill
  every row below), so the banner keeps its old place under the corner
  buttons, over the partner: making room would shrink the table for a
  transient banner.

- **My seat's row** (build 4, owner 2026-11-12: "the pip counter for your
  own hand, it might be nicer to have it next to your hand"): everything about
  my own seat reads as one group just above my hand, on the right of my trick
  slot: my pips, then HSI, then the voice button (`TableLayout+SeatRow.swift`,
  `TableLayout.seatRow`, derived from the solved layout without moving
  anything else). It starts 8 pt right of my trick slot and 8 pt above my
  lifted hand (in a tabletop pose below the fold, with the hand), and keeps
  8 pt (`seatRowGap`) from the trick cards, the piles as drawn, every other
  seat (glow, name, bid bubble, chat bubbles), the corner buttons, the fold
  and the safe area; the spectator badge, a spectator's chat bubble, my own
  chat bubble (a lazy owner still chats from my seat, over the pill) and my
  rainbow keep 8 pt from it (`TableLayout.clearOfSeatRow`: the least move
  down, left or up). Every slot is reserved at its largest (13 pips 56 x 20,
  "HSI 999.9" 74 x 20, the 44 pt button), so nothing moves when the pips
  appear or HSI changes. Forms, the first that fits: `.row` pips | HSI | voice
  (186 x 44: the iPad, the open Duo, its landscape and docked-log panes);
  `.compact` my pips over HSI with the button beside the column (122 x 44:
  every phone, the closed Duo, a book page); `.narrow` HSI over pips | voice
  (104 x 68: a short iPad Slide Over window); `.stacked` voice, HSI, pips in
  one column (74 x 92). The pill sits in its box against its neighbour
  (beside HSI or the button, or on top of HSI). My pips stay a SpriteKit node
  (`GameSKScene.myPipsNode`, `role` drawing nodes as before); HSI and the
  button are SwiftUI (`GameContainerView.seatRow`; in `.row` / `.compact` an
  HStack, the button following HSI's slot, `SeatRowHSISlot`, fixed at 74 pt
  wide so the button never moves between "HSI 96.2" and "HSI 119.2", nor
  with no HSI). The "Your tricks" VoiceOver element is over the box. On the
  Duo with its vertical bar my mic is the bar's item and the row reserves
  no button slot (below); `SeatRowUITests` measures "on the right" against
  the table pane, which ends where the docked log (`gameLog.docked`) starts.
  The row hides on my bid turn (the panel covers its spot) and the voice
  button with it, as before; a spectator has no row (their table is
  unchanged, pinned by `SeatRowTests.testSpectatorTableUnchanged`).
  `-uiVoice YES` (fixture mode) shows the button for screenshots.
  Without the voice slot (owner 2026-12-02, for build 65): where my mic is a
  vertical bar item (the iPhone Duo closed, open in landscape, book pose,
  below the accessibility text sizes; `TableChrome.seatRowVoice` false, from
  `MicSpot.barHoldsMic`, the pose and never the voice state) each form drops
  the button and its spacing (`.row` pips | HSI 136 x 20, the others pips
  over HSI 74 x 44), so pips and HSI sit 8 pt above my lifted hand there
  too; `SeatRow.voice` is then an empty rect at HSI's trailing edge
  (`hasVoice` false). docs/claude/ios-table.md, "My seat's row without a voice
  slot"; tests `SeatRowVoiceSlotTests`.
- **HSI in the bid panel** (build 4, owner 2026-11-12: "there's no HSI shown
  on iOS" while bidding, because the row hides then): `BidOverlayView` shows
  my HSI in its bottom row, centred in the gap between the bore button and
  Submit, as `HSIBadge(style: .panel)` (the same "HSI 119.2" text in 11 pt
  mono, text.secondary, without the box: the panel is the surface and a box
  would read as a button). It is an overlay of the gap (`hsiFitsRow`: 8 pt
  each side), so it never moves or shrinks a bid button or Submit; where the
  gap is too narrow it moves to a header line above the grid (no size today
  needs it). Only with a value for my seat, never for a spectator
  (`GameState.myHSI`). VoiceOver reads both "Hand strength index 119.2"
  (`HSIBadge.spoken`; identifiers `hsi` and `bidOverlay.hsi`).

Tests: `BABOnlineTests/Release12Tests.swift`, `ReleaseMetadataTests`,
`SeatRowTests` (build 4: the row's form, place, order and 8 pt clearances at
every device, pose, fold and a window sweep; every pip state drawn on the
scene; the spectator table pinned; HSI text and the panel rule),
`BABOnlineUITests/SeatRowUITests` (the row's frames on a live table, HSI in
the bid panel between the bore button and Submit for B / 2B / 3B / 4B,
Submit where it is without HSI, Dynamic Type xxLarge),
`ServerEventDecodingTests` (spectatorsUpdated decodes strictly, with no seq),
`SceneRenderTests.testChatBubbleAppearsInTransient`; the follow-up:
`SeatPipsTests` (the recorded games replayed into a live scene: seated with a
bore, rejoin with B + 2B, a spectator, every viewer in the store, a reload mid
bore hand, unknown counts), `Release12FollowupTests.swift` (`MyPipsLayoutTests`
at every listed size and Duo pose, `RestartNoticeTests`,
`SocketLogRedactionTests`, `AccessibilityLabelSourceTests`).

## Snapshots this build cannot show (next build, after 1.2.1 build 9)

Before: an undecodable event asked for one resync (`resyncNeeded`, `gap-N`);
when the `stateSnapshot` reply failed to decode the same way it was one more
`resyncNeeded`, which `requestResync` ignored because `resyncId` was still
set. Every later seq event buffered behind the gap, nothing asked again, and
the player sat on a frozen table; release builds logged nothing.

Now (no wire change, server unchanged):

- `ServerEvent.decode` sets a snapshot carrier (`snapshotCarriers`:
  stateSnapshot, rejoinSuccess, restorePlayerState, spectatorJoined,
  actionRejected) apart from a delta: `WireError.snapshot(event, requestId,
  SnapshotProblem)` when its `snapshot` has `v` other than 2 (checked on the
  raw dictionary before decoding, as the web's `snapshotV2.js`; a missing or
  boolean `v` is not 2), fails to decode inside `snapshot` (an error in the
  carrier's own fields stays a delta failure), or decodes with an unknown
  `stage`. `requestId` is read from the raw payload.
- `GameState.apply(serverEvent:)` sends it to `.snapshotFailed`
  (`TableReducer.snapshotFailed`): the waiting resync ends, and the snapshot
  is asked for again as `snap-N` after `SnapshotRetryPolicy.delay` (1 s, then
  3 s; `.retrySnapshot`, scheduled by ActionCoordinator past its in-flight
  debounce and dropped if anything else resynced meanwhile), at most
  `maxRetries` (2) times; `TableSlice.snapshotTrouble` is `.retrying(n)`.
  The next failure makes it `.unreadable`: no more requests from retries,
  gaps (no buffering either) or undecodable deltas, buffered events and a
  pending play / bid are dropped (`cancelAck`). Any snapshot that applies
  (`applySnapshot`: fresh state) clears it and the count, e.g. the restore's
  rejoin after a reconnect. A `not_in_game` answer to any request ends
  `.retrying`, and GameSocketHandler then leaves the table as leftGame does
  (`leaveTable`: reset, main room or back to the tournament), unless a
  gameEnd landed meanwhile (GameEndView leads out): the table may never have
  applied (a rejoin from the main room), and the server has no game for us.
  A requestSnapshot error while retrying counts as one more failure
  (`snapshotFailed`), so it never says "reloading" with nothing asked.
  leftGame resets the table as always (unsequenced, so it applies); a seq'd
  abortGame behind a failed snapshot is dropped or buffered by the gate, so
  the handler resets the table itself. Either way no retry or count outlives
  the game. `applySnapshot`'s own unknown-stage path counts the same way.
- `UnreadableTableView` covers the table (GameContainerView) while
  `snapshotTrouble` is not `.none`: "Reloading the table…" with Leave Game
  during the retries; then "Update BAB Online" / "This version of the app
  can't show this table. Update BAB Online from the App Store." with Open the
  App Store (`AppStoreLink`, id 6759510890, the web phone gate's
  `APP_STORE_URL`) and Leave Game. No dismiss; VoiceOver stays in it
  (`.isModal`). Leave is confirmed with the Leave alert (LeaveAlertPresenter)
  and LeaveOutcome's hedged `.unsure` message, since the exact outcome reads
  seats this table may not have and leaving can end the game for everyone (a
  pure spectator just exits). Then `/leave`; if after 3 s
  (`UnreadableTableLeave.fallback`) the app is still on the game screen and
  no snapshot or reset has landed (`sceneResets`), it leaves itself
  (`GameSocketHandler.leaveTable`). A leftGame arriving later, with no table
  and off the game screen, does not navigate again (no second joinMainRoom,
  never out of the tournament screen).
- A rejoinSuccess / restorePlayerState / spectatorJoined whose snapshot cannot
  be shown still opens the game screen (`GameSocketHandler.enteringCarriers`),
  so the player sees the message instead of a main room while seated.
- Release log (`TableLog`, os `Logger`, subsystem = bundle id, category
  `table`): every decode failure as event + `DecodeTrace.describe` (kind and
  coding path, e.g. `keyNotFound snapshot.trickHistory`, `typeMismatch Int at
  snapshot.seats[1].position`; never a payload value) or the snapshot problem
  with its requestId, and one fault when the table turns unreadable.

Not done: lenient (defaulted) decoding of additive snapshot fields in the
generated Swift. The only non-optional fields added after the first
snapshot-reading build (1.1.0) are `trickHistory` and `watching`, and 1.2.0
(live) and 1.2.1 decode them as required already (Generated/TableSnapshot.swift
is unchanged since 92d0c75), so making this build lenient would not let a
server drop them while those builds are in use; it would need a non-schema
marker and a hand-written `init(from:)` per struct in the generator, and would
hide a server omission behind a default table. A field added from now on is
listed in `obj`'s `optional` (the generator makes it Optional, as
`Seat.avatarUrl`); the server-side baseline guard is the primary protection.

Tests: `UnreadableSnapshotTests` (undecodable stateSnapshot -> two retries with
backoff -> unreadable, no requests after; v 3 the same, and checked before
decoding; unknown stage; a rejoin into one opens the game screen; a good
snapshot after a bad one, and after unreadable, recovers; not_in_game ends the
retrying and leaves the table, also after an unshown rejoin and to another
request, but not over a gameEnd; a refused retry counts; leftGame and a gapped
abortGame clear the retries; a late leftGame does not navigate; the Leave
message; the pending play is dropped; delta failures still resync at once and
debounce; a carrier field outside the snapshot is a delta failure; decode
paths; both view states drawn). Ships with the next iOS build (after 1.2.1
build 9).

## Table sounds (next build, after 1.2.1 build 9)

Owner 2026-11-15: tasteful sounds, on by default at a quiet volume, easy to
mute; fewer and quieter is better than more and louder. The same 12 files as
the web (11 one-shot sounds and the bid clock's tune, section "Bid clock"; `Resources/Sounds/*.m4a`, built by `npm run build:sounds`, copied to
the bundle root).

`TableEffect.sound(SoundKind)`, emitted by the reducer, run by
ActionCoordinator through `TableSoundCues` (when) into `SoundPlaying` (default
`SoundPlayer.shared`: whether); haptics are unchanged. The table's effects, in order of a reduce:

- `.animate(TableAnimation)`: the scene (GameSKScene, synchronously).
- `.requestSnapshot` / `.retrySnapshot` / `.cancelAck`: ActionCoordinator's
  resync debounce and ack timers.
- `.haptic(.error)`: a refused or unanswered action of mine.
- `.sound(SoundKind)`: one per live event below.
- `.bidClock(BidClockCue)`: the bid clock's tune (`BidClockTune`, section "Bid
  clock" below); unlike `.sound`, a snapshot may emit it and catch-up keeps it.
- `.notice` / `.infoNotice`: the toast over the table (a refusal; the bid
  clock's "Time ran out: you bid 0" in the info look).
- `.dropped` / `.gap`: DEBUG log and the tests.

| Live delta event | Sound | Who |
| --- | --- | --- |
| playerDrew, a new draw order (the draw for deal; owner 2026-11-16) | `draw`: a card take (card-1/2/3 in turn) at gain 0.8, its own throttle and rotation; draws that arrive together come `drawSpacing` (0.3 s, DrawPhaseView's flip stagger) apart | everyone |
| gameStart (each deal, a redeal too) | `deal` | everyone |
| cardPlayed | `card` (card-1/2/3 in turn), plus the `overTrump` accent when `TrickRules.isOverTrump` (gain 0.8, 90 ms after the card) | everyone |
| my own play (`.local(.submitPlay)` in PLAYING) | `card` at once: the card shows in its slot now (TableRenderModel); its echo cardPlayed is then quiet except for an over-trump's accent, which goes with the effect | the seat |
| my turn starts (MyTurnState into `.choosing`, bid or play) | `turn` | a seat (`role == .seat`): never a spectator or a lazy owner |
| trickComplete | `trickOurs` if the winner is on my team (position parity), else `trick` | `trickOurs` only for a seat holder (`holdsSeat`) |
| handComplete with a score | `made` if my team's tricks >= its bid total (`BidTotals`, a bore = the hand; server `calculateScore`), else `set` | a seat holder; a pure spectator hears `handEnd` (the made file at gain 0.6: no team, no verdict; the web's SPECTATOR_HAND_END_GAIN) |
| gameEnd | `gameEnd` | everyone |

Never a sound for what is state rather than news: a snapshot (`.snapshot`, and
every carrier: rejoinSuccess, restorePlayerState, spectatorJoined,
stateSnapshot, actionRejected, rejoinFailed: `ServerEvent.isSnapshotCarrier`),
and buffered events replayed after a resync's snapshot or when no snapshot
comes (`TableReducer.catchUp` drops their sounds, keeps everything else). The
turn cue is computed in `reduce` from the MyTurnState before and after, for a
live `.server` event only, so a restore onto my turn, a refused bid handed
back or an ack timeout's rollback is silent. A dropped (already applied) seq
changes nothing and is silent. A play the server then refuses has already
made its card sound (rare: the app sends only on its own turn).

When (`State/Table/TableSoundCues.swift`, the web's `tableSounds.js` timing):
the server sends handComplete, the next gameStart and its updateTurn in one
tick (the last hand: handComplete and gameEnd), and an updateTurn in the same
tick as the cardPlayed or trickComplete that passed the turn (events-humans-s13
seat 1: 351 times). So made / set plays at once and holds a deal or the game
end that comes within `afterHandEnd` (0.5 s) until then; my turn's chime is a
reminder (owner 2026-11-15, "only if the player doesn't play for 5s"):
`turnIdle` (5 s) after its event, counted from the end of `afterDeal` (0.5 s)
after a deal (or a held one), and dropped if MyTurnState is no longer
`.choosing` by then; each new turn cue and each deal restarts the wait; the
over-trump accent comes `overTrumpDelay` (90 ms) after the card; the draw for deal's cards come at least `drawSpacing` (0.3 s) apart, the first at once. A hand end is
heard as made, deal +0.5 s, and the chime +6.0 s only if the bid is still open. Whatever still waits is dropped when
the epoch moves (`GameState.sceneResets`, a snapshot; or the table's gameId).
Its timers run on their own clock (`soundClock`, not the ack clock the ack
tests count).

`SoundPlayer` (`Utils/SoundPlayer.swift`): `isEnabled` ("soundEnabled",
default on) and `volume` ("soundVolume", default 0.35, clamped 0...1) in
UserDefaults; nothing plays while muted, at volume 0 or while the app is not
`.active` (background, Control Center); the same `SoundKind` within 80 ms is
dropped (`throttle`; the wall clock, and a clock stepped back counts as outside
the window, so it never silences a sound); `SoundKind.gain` scales the volume
(overTrump 0.8, draw 0.8, handEnd 0.6); two AVAudioPlayers per file (`AudioPlayerPool`, created
on the first sound), a busy pair restarts its first. Audio session: see
`docs/claude/voice.md`, iOS sounds and voice. Under XCTest and in UI fixture
mode the shared player is silent and never touches the session.

UI: a speaker button ("Sound", value On / Off, id `sound`) in the game log's
header (`SoundToggleButton`: the drawer, the Duo's docked side panel and book
page), and a Sound switch with a volume slider in the Account sheet (ids
`settings.sound`, `settings.soundVolume`). The speaker has the toggle trait
(`.isToggle`; XCUITest lists it as a switch). Not on the felt (an owner
decision still open: the owner asked for "a speaker toggle on the table"): the
corner buttons are measured into `TableChrome.cornerButton` (both corners'
obstacle, the zoom's chrome), so a third button there, or a wider Log
cluster, would move every layout.

Tests: `SoundEffectsTests` (each live event's sound, each new draw once (not youDrew, a re-sent draw order or the teams), a mid-draw rejoin and buffered draws silent, draws arriving together spaced and dropped by a snapshot, the draw's quieter take, trick-ours parity for all
four winners, made / set with a bore, the over-trump accent on the card, my
own card at submit with a quiet echo (and my over-trump's accent on the echo),
the turn cue's edge, a refused bid and an ack timeout silent, a spectator's
sounds, every v2 fixture as every snapshot source and carrier silent with one
on my turn, buffered catch-up silent both ways, every recorded game through
the handlers (sounds only on their live events, snapshot carriers silent, a
spectator never hears turn / trick-ours / made / set but hears its hand end,
humans-s13 seat 1 hears all 364 cards (plus the one refused play) and 91
tricks, its own cards at submit), ActionCoordinator plays them, the cues'
timing (a hand end's one tick through the store: made, deal +0.5 s, chime
+1.0 s; the chime after the card that passed it and dropped when the choice
is gone; the game end after the last verdict; a redeal's chime after its
shuffle; the accent after the card; a snapshot drops what waits), the
player's default, mute and volume persisted and respected, inactive app,
throttle, a clock stepped back, take rotation, the gains, every file bundled,
the session policy with voice on, off and off again, a muted player never
touching the session, a failed category change skipping the sound);
`SoundToggleUITests` (the log header's speaker flips On / Off and is
remembered across launches; the Account sheet's switch and volume slider, and
the speaker shows what that switch set and its flip is the switch's
setting). Release code now reads UserDefaults
(this and the Stats scope), so `PrivacyInfo.xcprivacy` declares it (CA92.1,
docs/ios-releases.md "Privacy manifest"); the throttle's clock is the wall clock, not
`systemUptime` (another required-reason API).

Not verified: nobody has listened on a device (volume against voice chat, the
silent switch, the 48 ms AAC lead-in); with voice on the session is
playAndRecord / voiceChat, so sounds then ignore the silent switch and go
through voice processing.

## Bid clock (next build after 1.2.3 (14))

Owner 2026-11-18: a human seat idle 10 s into its bid turn gets a 30 s clock
with music; when it runs out the server bids 0 for it (contract/README.md "Bid
clock", server/CLAUDE.md "Bid clock"). Shipped builds (<= 14) never register
the event: they read "<name> ran out of time." and the ordinary bid 0.

- Wire: `bidClock` (`WirePayload.BidClock`: running `{inMs, durationMs}` /
  stopped `{reason}`, `Reason` open: an unknown one acts as `turn`) is
  UNSEQUENCED: `ServerEvent.bidClock` is decoded with seq nil, so it goes around
  the seq gate and never opens or fills a gap (as `spectators`);
  `GameSocketHandler.events` registers it. Snapshot v2's optional `bidClock
  {position, inMs, durationMs}` (generated `TableSnapshot.BidClock`) is present
  only while the clock runs.
- Reducer (pure, no clock): `TableSlice.bidClock: BidClockState?` keeps the
  relative `inMs` as received; `bidTuneLive` says a tune may still be sounding.
  Set by a running event of this game while bidding and by a snapshot carrying
  one (`.bidClock(.sync)`). Cleared, with `.bidClock(.stop(...))`: a stopped
  event (`timeout` -> `.ring`, any other -> `.fade`), bidReceived for that seat,
  updateTurn to another seat, doneBidding, gameStart, destroyHands, a same-game
  snapshot without it (`.fade`); gameEnd, abortGame, leftGame, a reset, another
  game's context or snapshot, and `LocalAction.connectionLost` (my socket left
  `.connected`: `ActionCoordinator.watchConnection`, critic C4) stop
  everything (`.hard`, sent also when only a timeout's tail may ring). The
  bidder's own timeout adds `.infoNotice("Time ran out: you bid 0")`.
- Store: `GameState.bidCountdown` (`BidCountdown {position, deadline,
  durationMs}`) turns the relative clock into a deadline on `clockNow`
  (`BidClockTime`: ContinuousClock, monotonic, not a required-reason API) when
  the reducer's `.sync` lands, i.e. receipt + inMs; nil whenever the reducer has
  no clock. Tests and fixtures replace `clockNow`.
- Tune (`State/Table/BidClockTune.swift`, owned by ActionCoordinator): END-aligned,
  `SoundPlayer.startTune(endingIn:)` plays `bidclock.m4a` from its decoded
  length minus the time left (C11), never with under 1 s left; a restated clock
  within 750 ms of the playing tune keeps it, else it restarts at its place; a
  stop fades 0.12 s; a timeout lets the last 1.5 s ring, detached, so the bid 0
  and the next turn do not cut it (C3; a hard stop, a background or a new clock
  do). Everyone at the table hears it (seat, lazy watcher, spectator), each with
  their own "soundEnabled" / "soundVolume": SoundPlayer stops it when the sound
  goes off or the volume to 0, follows the volume, and `tuneResync` restarts it
  at its place when the sound comes back; `willResignActive` (Notification
  Center, Control Center, the app switcher) and `didEnterBackground` stop it,
  `didBecomeActive` resyncs. Its own AVAudioPlayer (`AudioTuneOutput`), outside
  the two-per-file pool, made on the first start after the session is ambient;
  the same session rule as the other sounds. Silent under XCTest and UI fixtures.
- Countdown (`BidClockPill` in BidOverlayView; `BidCountdownModel`): only for
  my seat's clock while the bid choice is mine (`.seat`, not submitted). Whole
  seconds to `deadline - 0.75 s` (C2's margin), capped at the clock's length,
  the warning colour for the last 10, no motion, redrawn 4 times a second
  (one TimelineView around the panel, paused while there is no clock: never an
  if / else on the clock, whose two identities would rebuild the grid and drop
  a touch or VoiceOver's focus when it appears). It sits on the panel's top edge at its trailing corner (a
  zero-height strip at the panel's top holds it by its bottom, 1 pt into the
  panel's 2 pt top margin), over the felt: the 340 x 140 band and every button,
  cell, chip row and HSI frame are unchanged. At 0 the number goes and the grid
  and bottom row dim and refuse (Submit too) until the server's bid 0 lands; if
  nothing came within 5 s bidding opens again. VoiceOver: label "Time to bid: N
  seconds", announcements "N seconds to bid" when it appears and at 10 s; a
  snapshot restating the clock (deadline within 0.75 s,
  `BidCountdownModel.sameClock`) announces nothing again.
- Fixtures: `-uiBidClock <s>` runs the clock for the seat on turn
  (`-uiBidClockSeat <pos>`: another seat) with the countdown held at exactly
  that many seconds (`-uiBidClockLive YES`: running down); the contract fixture
  `bid-clock-running` is another seat's clock. Probe `table.bidClock`: the
  pill's frame in the pane and `seats=ok|over:<seatN|bubbleN|fanN> fold=ok|over|-`.
- Tests: `BidClockTests` (decode, routing around the gate, every set / clear
  rule, snapshots, the store's deadline, the model, the tune controller with a
  fake player, SoundPlayer's tune gating, the bundle, the coordinator's
  background / active / connection drop, and the recording
  `events-bidclock-s16`: seat1's timeout (tune, ring, toast, log), a bid
  mid-tune, the rejoin snapshot resuming at 11.9 s, the spectator's three
  tunes). The recording is also in `FixtureLoader.eventLogNames`, so every
  replay test reads it; `TableProjection` compares the clock's seat at each
  checkpoint. `BidClockUITests` (UI plan): the pill on the panel's edge with
  nothing moved or covered (also `-uiFold book|tabletop`), the warning state at
  8, none for another seat's clock, the expired wait and reopen; run on
  375 pt (SE), 390 pt (16e), 402 pt (17), an iPad mini, and the Duo closed,
  open and half open.

Not verified: nobody has heard the tune on a device (level against the cues and
voice; the end cue landing on the bid on a real network).

## The deal's fly-in (iOS 1.2.2, build 12)

Owner 2026-11-16, "no shuffle animation on ios": the web has no shuffle
animation as such (no code shuffles cards on screen); what it shows with the
shuffle sound is the deal: the new hand flies from the trump card into the
hand, staggered, and each seat's card backs fly from it into their fan
(`CardManager.displayHand` / `_createCardSprite`, `OpponentManager._drawFan`:
200 ms at the deck, then each card `slow * 2` = 700 ms with the emphasized
ease, `dealStagger` 35 ms after the one before; instant under reduced motion).
iOS rendered the new hand at once. Now:

- The reducer's gameStart emits `.animate(.dealt(dealSeq:))` next to the deal
  sound; `catchUp` strips it with the sounds, and a snapshot never emits it, so
  a rejoin, restore, spectate, resync or buffered replay shows the hand where
  it is.
- `GameSKScene.apply` step 3 runs `dealIn(back: model.back)` for the model's current deal:
  my hand's sprites (left to right) and every fan's backs go through
  `Animator.deal` with the web's timing (`Deal.wait` 0.2 s, `Deal.flight`
  `Theme.Motion.slow * 2`, `Deal.stagger` `Theme.Motion.dealStagger`). Each
  card rests (hidden) where the render put it, then flies from
  `TableLayout.dealOrigin` (the trick cluster's centre: the iOS trump is in
  the score bar, off the scene) at the hand's card size, to its slot, scale
  and turn (`LiveAnimator.deal`: a custom action that reads its target each
  frame, so a relayout or a re-render meanwhile just moves the landing:
  `Deal.retarget`; the start is computed when the flight starts). A small
  deck (three table backs, z -0.5: under the hand and the seats) sits at the
  origin until the last card has left. `InstantAnimator` (the tests) does
  nothing: the render already placed everything.
- Cosmetic only: nothing waits for it. The bid panel, taps and the server's
  pacing are as before (a 13-card hand has landed 1.32 s after gameStart; a
  tap on a card still flying lands it at once, `HandNode.handleCardTap`;
  `detach` lands a card leaving the hand; a snapshot (`render(reset:)`)
  lands everything and drops the deck; a new deal lands the old one).
- Reduce Motion: no flight and no deck; the cards fade in where they are
  (`Deal.fade`, `Theme.Motion.base`), as `Theme+Motion.swift` now lists.
- The deck's back is the 300 x 435 table back in the hand's colour
  (`cardBackTexture(colour: model.back)`, `CardBackColour`, "Card textures": red on odd
  hands, blue on even ones, as the fans' backs it deals), both colours rendered
  by `prewarm()` off the main thread with the faces (before, only the unused
  `CardSpriteNode.cardBack` asked for the red one, on demand).
- The Duo: the origin is the cluster's centre, so it follows TableLayout's
  fold handling (an undocked book fold puts the cluster on one page, a
  tabletop fold above the hinge); the deck keeps off the hinge at every
  reachable fold (`TableLayoutTests.reachableFolds`). Cards bound for the hand
  below a tabletop hinge cross it in flight, as played cards do.
- Fixture flags: `-uiDeal YES` (8 s after launch a live gameStart of 13 cards,
  dealer 4; `-uiDealSize <n>` deals n cards: 10 is hand 2, blue) and
  `-uiReduceMotion YES`; probe `table.deal`
  ("deals=1 cards=52 mode=fly peak=52 decks=red hinges=ok flying=52 fading=0
  deck=1 deckBack=red hinge=ok fold=kept": deals shown, the latest one's cards and kind;
  over that deal, the most cards in flight at once and the deck's colours and
  hinge readings while it was up; then what is in flight or fading now, the
  deck, its backs' colour and whether it is clear of a fold the layout keeps
  to ("-": no deck, or no such fold), and the layout's fold: kept, ignored
  (`foldIgnored`) or "-" (none in the scene's chrome, e.g. a docked book split); refreshed when the deal starts, once it
  has landed and on every render between: the HSI reveal 1 s in, after the
  first cards land and the deck went, reads "flying=40 deck=0", so the UI tests
  check the deal by `peak` / `decks` / `hinges`, which hold whenever they read).

Tests: `DealAnimationTests` (reducer: live gameStart yes, every fixture
snapshot / rejoin no, catch-up after a snapshot and a lapsed resync no;
scene: every card and back in flight from the deck at the hand card's size,
the deck the hand's colour as the fans (hand 2 blue, hands 1 and 13 red, with
fans and on a phone's pane without), the deck off the hinge at every reachable
Duo fold, Reduce Motion fades in place, a rejoin has no deal, a snapshot mid-deal lands
it, a relayout re-aims, a tap lands and lifts, a redeal replaces the deck,
InstantAnimator; in a window, the flights land on the render's slots and the
tree equals a fresh render's; the timing and the ease are the web's),
`TableParityUITests` (`testARejoinShowsTheTableWithoutADeal`,
`testALiveDealFliesFromTheDeckAndLands`, `testABlueHandsDealComesFromABlueDeck`,
`testOnAFoldTheDealKeepsOffTheHinge` (`-uiFold book` and `tabletop`),
`testUnderReduceMotionTheDealFadesInPlace`).

Not done / known: the web's end-of-hand whisk (tricks flying back to the
trump before the deal) has no iOS counterpart; the deal sound is held 0.5 s
after a made / set at a hand end (`TableSoundCues.afterHandEnd`) while the
cards start at 0.2 s; the fans' backs fly from their small fan texture, so
they are soft for the first frames of their flight. Not seen on a device.

## The draw for first deal (iOS 1.2.7, build 41)

Owner 2026-11-25: tournament partners are planned per round and shown openly, and the draw at
a planned table decides only the seats and who deals first (server and web: PR #405,
`server/CLAUDE.md` "Tournament partners").

- Wire into the store: `startDraw.teams` (`WirePayload.StartDraw`, lenient) and snapshot v2
  `draw.teams` (the generated `TableSnapshot.Draw.teams`, `[[PlannedTeamPlayer]]?`) become
  `DrawState.plannedTeams` (`PlannedTeams.valid`: exactly 2 x 2 with non-empty names, else
  nil). The reducer sets it at startDraw (a casual one leaves nil) and from a DRAWING /
  DRAW_RESOLVING / TEAMS_ANNOUNCED snapshot; `mutateDraw` keeps it through the draw's stages.
  `GameState.drawPlannedTeams` is the view's read.
- View: `DrawPhaseView.header` takes the title and rule from `DrawCopy` (the web's
  `ui/drawCopy.js`) and, with planned teams, the teams line `DrawTeamsLine` between them (my
  team first, "You & ..."; a spectator's in plan order). The line is one line at the rules'
  size (semibold), shrunk to `DrawMetrics.nameMinScale`, then `DrawCopy.fittedLine` cuts each
  name on its own (the score bar's `fittedNames` rule over four names); VoiceOver reads
  `DrawCopy.teamsSpoken`. `DrawLayoutProbe.check` counts it (`plannedTeams`) among the parts
  that must not overlap or leave the overlay.
- Nothing else at the table changes: the cards are the server's (`playerDrew`), seating and
  the teams panel come from `positionUpdate` / `teamsAnnounced`, and seat 1 deals first as
  before. A shipped build (1.2.6 (40) and older) never sends the cap, so its table is always
  staged and its "The two highest cards are partners" stays true there.
- Fixtures: `-uiDrawTeams YES` on any draw state; tests `DrawFirstDealTests`,
  `DrawPhaseUITests.testTheFirstDealDrawShowsTheTeamsBeforeTheDraw`.

## iOS 1.2.2: table parity with the web (build 10)

Seven table items the web has (parity audit 2026-11-15). No server change and
no new event: iOS starts reading `resignationAvailable.idle` and showing
`actionRejected.reason` (contract notes updated; both keys were already on the
wire). 1.2.0 through 1.2.1 are unaffected.

- **Idle-seat offer** (web `ResignationDialog`, `idle`): `WirePayload.
  ResignationAvailable {position, username, idle?}`. An idle offer for a seat
  that is not away keeps the seat's presence (so `PlayersSlice.disconnected`
  has no row for it) and sets `ResignationOffer(idle: true, round:)`; a seat
  already in grace / resignable / away gets the usual offer. `round` counts
  the server's repeated askings, so Wait (`GameState.waitOnOffer`, the web
  dialog's Wait) hides the offer until the next one. Cleared by the seat's
  `playerReconnected` (the server's withdrawal), its `playerDisconnected`
  (the real drop: grace and its own offer follow), `playerActiveMode` and any
  `playerResigned`. A snapshot does not carry an idle offer, and the server
  replays it only to a re-attached socket or at its next asking, so
  `applySnapshot` keeps a standing one over a snapshot of the same game while
  its seat is still a connected human on turn (the foreground probe, a seq-gap
  resync, my own actionRejected; the web keeps its dialog too), with its
  `round`, so an answered Wait stays answered; any other snapshot drops it. A
  stale Replace is refused by the server (`idleOfferStands`).
  `GameState.resignationOffer` also hides an idle offer whose seat is no
  longer a human's connected seat (a presence value this build does not know
  counts as connected), or is mine. The
  banner (`DisconnectBannerView`) shows while `GameState.showsPresenceBanner`
  (an absent player or an offer) and reads "<name> seems idle" / "Replace with
  a bot?" with an hourglass, Wait and Replace with Bot (stacked at
  accessibility text sizes; the whole banner's text stops growing at
  accessibility2, since it stays over the table until answered); the
  timed-out wording is unchanged.
- **Dealer marker** (web: the frog on the dealer's seat): a gold "D" button,
  `DealerChipNode`. `TableRenderModel.dealer` is the deal's dealer while the
  table shows (gameStart, the snapshot's deal). On a seat with an avatar it is
  a child of `OpponentHandNode` at `TableLayout.dealerChip(rel)`: 39 pt beside
  the avatar, inside the seat's footprint (which everything else already keeps
  clear of), outside the pips' ring and bore outline, on the first side clear
  of the corner buttons, trick cards and bid bubbles (left first; the outer
  side for the right seat). My own seat has no avatar: `GameSKScene.
  myDealerNode` at `TableLayout.myDealerChip(handCount:)`, the left end of my
  hand in the band a lifted card rises into (nothing else is placed there; it
  sits under the hand, so a lifted first card covers it). The web's frog art is
  not in the app bundle and would be mush at 18 pt.
- **Tie** (web `ScoreModal` TIE GAME): `GameEndData.from` derives
  `winningTeam` 0 for equal scores (it was team 1); `GameEndView` shows TIE
  GAME (gold, VoiceOver "Tie game") to a seated player, with neither score
  in the winner's colour; a spectator's title stays "Game Over" whatever the
  score, as the web's overlay.
- **Refused bid or play** (web `onActionRejected`): the reducer adds
  `TableEffect.notice(RejectReason.message(reason))` to every
  `actionRejected` (the web's six sentences; anything else "Action not
  accepted"); `GameState.notice` publishes it and `GameContainerView` hands it
  to the app's server-error toast (non-blocking, 3 s) and announces it.
- **A dimmed card says why** (web `GameScene.illegalReason`):
  `TableRenderModel.Hand.blocked` maps every card outside `legalIds` to the
  web's sentence: "Bid first.", "Not your turn.", "Your card is on its way.",
  the rule on my turn ("Must follow suit.", "Cannot lead trump until trump is
  broken.", "Must play highest trump when HI joker leads."), else "Wait for
  the trick to clear." (also while a trick is being collected:
  `SKCardManager`). It is the card's VoiceOver hint
  (`CardSpriteNode.blockedReason`), and a tap on a dimmed card posts it
  through `GameState.postNotice` to the same toast (it used to only buzz).
- **Bid chips** (web `BidManager.updateTrickIndicator`): `BidChips` (BidTotals:
  a bore is the whole hand, each team capped at it) gives one chip per trick,
  my team's bids first in its colour, then the other team's, empty to the hand
  size, outlined chips past it for an overbid, 16 at most. `BidChipRow` is the
  first row of `BidOverlayView`, 5 pt tall, each chip at most 16 pt wide and
  the row centred (times the table's zoom; a 1-card hand is one chip, not a
  bar); the
  panel's vertical padding went from 4 + 4 to 2 + 1 so a 13-card panel is
  still 140 pt (the bid band). VoiceOver: "Bids: ann and cat 3, bob and dan 2,
  of 7 tricks. Over by 1" (the sides by name, mine first, never "your team" /
  "opponents", owner 2026-11-17; "Bids: 5 of 7 tricks" while not known).
- **Unknown chat command** (web: the server's "Unknown command: /x"):
  `ChatCommand.resolve` sends a command or its unique prefix as the command;
  any other line starting with "/" (ambiguous "/l", "/shrug", "/lazy now",
  "/") is not sent: the field keeps it and "Unknown command: /x" shows over
  the full command list until the field changes (a draft with a leading
  space too). It is answered in place because the server says nothing to a
  spectator or a watching owner: a deliberate difference from the web, which
  sends every line. `/active` and `/leave` typed in full are always sent,
  whatever the list shows (`ChatCommand.server`): the server takes `/active`
  from a spectator recorded as a seat's owner, whose list shows only
  `/leave`.
- **Opponent card backs** (owner request; web `displayOpponentCardsBySeat`):
  each seat with an avatar holds a fan of the lattice back, red or blue by
  hand from 1.2.2 (12) (`CardBackColour`, "Card textures" above)
  (`CardFanNode`, `CardTextureGenerator.cardBackImage(width:colour:)` at the largest
  fan card's size and the device's largest zoom, one texture per colour per process), one
  sprite per card in `TableRenderModel.Opponent.cards` (`SeatState.
  cardsInHand`: the deal's size, minus one per cardPlayed, zero on
  destroyHands, the snapshot's value after a rejoin; a spectator sees four).
  Geometry is `TableLayout+Fans.swift`, derived from the solved layout without
  changing it: a fixed box per seat (96 x 46 at scale 1, sized for 13 backs
  of 26 x 37.7, 5 pt apart, turned 0.04 rad each, so nothing moves as the fan
  shrinks) times the table's fan scale. Three scales, `fanScales` = 1.3
  (roomy), 1 (regular), 0.62 (compact: a 16 x 23 back in a 60 x 29 box); the
  table takes the largest at which every seat has a clear spot (`fanPlan`):
  above the avatar, or for the top seat beside it on the left (past the
  dealer marker, or past the name band) or, compact only, under its name;
  compact only, a side seat's fan may also sit beside its avatar on the
  table's side, level with it (past the glow, else past the dealer marker
  when the marker is on that side). A seat's spots are tried in that order
  (the side spot last), so every measured device row that had fans before
  keeps exactly its boxes. The search (`firstFit`) is over all seats at once,
  so on some untested sizes (a 464-476 x 640-736 window with the Duo's vertical
  bar) a side seat taking the new spot lets the top seat keep an earlier spot,
  and fans that fitted before move (still clear of everything). On the SE the
  three opponent fans then sit in one row between the side avatars with the
  partner's about 7.5 pt higher (accepted: before, the SE showed no fans). Why the side
  spot (2026-11-16, after build 12): on a 390 pt phone (iPhone 17e / 16e /
  12-14; measured chrome: score bar 70.7 mid-trick, 80.3 bidding, Exit and
  the log 67.7 x 50.3) a spectator's pill (42.3) raises the cluster and the
  side seats, and their fan above the avatar reached 4 pt into the corner
  buttons' keep-out, so the table showed no fans at all (all or nothing;
  seated, without the pill, they fit); on the SE (375 x 667, buttons 68 x
  50.5, bar 71) the side seats always sit level with the buttons (29 pt
  in), so it never had fans. A smaller scale (0.5) cleared the 390 pt
  spectator by 2 pt at 70.7 and not at 80.3, and not the SE at all; the
  side spot fits every measured chrome. The
  node carries the scale (`fanNode.setScale`, from the box's width). A box
  keeps 4 pt from the trick cards, every seat's glow, name, dealer marker and
  bid bubble, the other fans, the corner buttons, the trick piles, my seat's
  row, my lifted hand and bid band, the fold, the spectator badge and the
  safe edges. The seats are placed together (`firstFit`, depth first): a
  seat whose best spot takes the only spot a later seat has moves to its next
  one (the closed Duo with Leave and Log in the vertical bar, probed live
  2026-11-16: the top seat's beside-the-avatar fan touched the left seat's
  only spot, and placing one seat at a time drew no fans). All or nothing:
  if some seat has no clear box at any scale, or
  the layout is degraded, no fan is drawn. Result (`SeatExtrasTests.devices`):
  roomy on the 13-inch iPad and the open Duo seated (regular when
  spectating, on the 11-inch iPad in portrait and in the 546 x 669 pane
  beside the docked log); compact on every phone size (SE to Pro Max, seated
  and spectating, mid-trick and bidding: side seats above the avatar, or
  beside it on the SE and a 390 pt phone's spectator view; the partner's
  above, beside or under its name) and the closed Duo; the rows with the
  measured 390 x 844 and 375 x 667 chrome (with and without the pill) are in
  `SeatExtrasTests.devices`, and `TableParityUITests` requires the fans on
  every screen at least 375 pt wide. Phones were decided from screenshots at standard and
  accessibility text sizes: the compact fans sit clear of the trick cards,
  names, bid bubbles and the hand. eb73520 removed the first build's fans
  ("Simplified opponents: removed card-back fans"; no further reason
  recorded): those were full-size backs, 100 x 145 at 12-18 pt steps.
  The disconnect / idle banner is not transient, so a fan keeps off it
  (`TableLayout.bannerRect`: `chrome.banner` at the banner's clear spot, else
  its place under the corner buttons): while a banner shows, `fans` moves a
  covered fan to its seat's next clear spot or leaves it out until the banner
  goes; the other fans stay put. On a phone the banner's row is the fans'
  row, so the fans it reaches are hidden while it shows. An opponent's played
  card flies from its fan's centre where its fan shows
  (`GameSKScene.cardEntry`), else from off-screen as before. Transient things
  may cover a fan for a few seconds: the seat's chat bubble (it opens above
  the seat), a rainbow. VoiceOver: "<name>: 5 cards" elements over the fans,
  "Dealer: <name>" / "You are the dealer" over the marker
  (`GameContainerView.pipsAccessibility`). The fan and the marker take no
  touches and lie outside the avatar's glow; a tap hook on the avatar must
  hit-test the avatar, not the seat node's accumulated frame.

Rendering stays idempotent: the fan and the marker are pure functions of the
model and the layout (`SKOpponentManager.applyExtras`, run by every render,
so a relayout that gains or loses the room adds or drops the fans).

Fixture mode: `-uiIdleOffer <pos>`, `-uiReject <reason>` (the toast held
60 s), `-uiToasts YES` (the toast layer up, for a tap on a dimmed card),
`-uiTie YES` (with `game-end`), `-uiDealer <pos>`; the probe
`table.extras` reads "fans=2:12,3:11,4:11 dealer=3" ("fans=-" where the table
shows none; "dealer=me").

Tests: `TableParityTests.swift` (IdleOfferTests, incl. the offer over a
snapshot; RejectedActionTests, BlockedCardTests, TieGameTests, BidChipsTests,
ChatCommandTests), `SeatExtrasTests` (fan slots inside the box at every
count; where fans show and at which scale; no fan under a banner; fans empty
on destroyHands; fans clear of everything at
the listed sizes and over a size / fold fuzz; the dealer marker inside its
seat and at my hand's end; the model; the scene after a snapshot, for a
spectator, as cards are played and dealt, across a relayout; the fly-in
origin; opt-in `TEST_RUNNER_BAB_SCENE_SHOTS=<dir>` writes the scene at the
open Duo's sizes as PNGs), `SceneLayoutTests.seatParts` now lists each seat's
fan and dealer marker as parts of every real-node layout check, and
`TableParityUITests` (UI plan: each state on screen, a tap on a dimmed
card, fans on the iPad and the phone, none under the idle banner).

Not verified: the open Duo on a simulator (its posture cannot be scripted;
the layout and scene tests cover its sizes, and the scene PNGs show them);
VoiceOver itself was not run (labels are asserted through the accessibility
tree); the idle offer and a refused action against a live server (fixture
events in the server's shapes only).

## Visible changes to review on the next build (remove a bot)

Owner report 2026-11-13, "no ability to remove bots from lobby once added": in
the game lobby a bot that is not ready has an × button (a 44 pt target, left
of its ready circle; VoiceOver "Remove Bot 2"), as on the web: any player in
the lobby may tap it, it sends removeBot with the bot's socket id
(`LobbyEmitter.removeBot`), and the server's playerReadyUpdate drops the row.
Bots turn ready only when a human readies a full lobby, and every bot stays
ready through the start, so the button is gone before a game can start
(`LobbyPlayer.canBeRemoved`). The server clears every ready flag on a removal
(`removeBotFromLobby`), so the Ready button now follows my flag in the
server's list (`LobbyPlayer.readyFlag`, as the web's `isPlayerReady`): it reads
Ready again instead of a stale Unready. Bot names stay "Bot", "Bot 2". Tests:
`LobbyBotRemovalTests` (unit), `LobbyRemoveBotTests` (UI, `game-lobby-bots`);
live against a local server, opt-in: `LiveLobbyBotTests` (`TEST_RUNNER_BAB_LIVE_SERVER`,
`_USER`, `_PASS`: registers that account, adds two bots, removes one, adds
again, readies, waits for the table).
Server unchanged; ships with the next iOS build.

## Visible changes to review on the next build (table zoom)

On an iPad the whole table is larger when the window has room: up to 1.4x
(cards, seats, names, bid bubbles, pips, the trick history, the bid panel's
buttons, HSI / voice spacing). iPad 13 grows 1.4x both ways, an 11-inch iPad
1.4x in portrait and 1.1x in landscape (1.05x on the Air), the mini 1.4x in
portrait only. The size stays the same through a game; it steps down only
while a tall disconnect banner is up (two players away, or one with the
"Replace with Bot" row) so the banner never covers the partner, and for a
spectator or a lazy player (their bottom pill). Phones, the Duo and narrow
iPad windows (Slide Over, a half split) look exactly as before.

## Visible changes in 1.2.0 (live 2026-11-13)

Build 4: my own trick pips moved next to my hand, as one group with HSI and
the voice button just above the hand on the right (pips, HSI, voice; on a
phone my pips sit over HSI with the button beside them), and HSI shows inside
the bid panel between the bore button and Submit while I bid.

An eye with the number of people watching sits by the HSI / voice buttons
(a spectator: the bottom-right corner); tapping it lists them. A spectator's
chat shows as "Name: text" in a green bubble by the eye instead of only in
the log. Custom pictures load from the server's avatar URLs. Voice asks the
server for relay (TURN) servers, so it connects behind strict NATs; a peer
that still cannot connect after one retry shows "voice unavailable" in the
voice panel. A server error that arrives twice (old and new event) shows one
toast. The "Replace with Bot" banner never outlives the seat's reconnect.
Each seat's avatar ring shows its own bid as dots and fills them with its
own tricks (gold past the bid); a bore ring is outlined red and fills with
the team's tricks; my own dots sit in a small box left of my trick slot once
my bid bubble is gone. The score bar reads "Tricks: 2/7" and the trick
history shows the bid's slots with a red border until the team makes it
(green after), a bore counting as the whole hand. On a deploy the toast says
"Restarting for an update…", and after the reconnect one alert says what
ended (nothing from the main room). VoiceOver reads Send and Leave game; on
the iPad the disconnect banner sits off the avatars.

## Items 21 / 22 status

All bullets are done except these, which are follow-ups:

- **Tournament voice peer discovery: table done (server, 2026-11-24); the
  tournament lobby room in iOS 1.2.6.** iOS starts voice on
  every game entry as a seat and on rejoin (rejoin: `reconnectOwner` sends
  `voicePeerList`). Since 2026-11-24 the server also announces a tournament
  table's humans to each other at seating (`server/voice/tournamentVoice.js`
  `announceTable`, right after positionUpdate), gated on the clientHello cap
  `casualSpectators` from iOS that starts voice muted (`assist`, 1.2.3 (19)
  and later, or build 18 and later; they clear buffered peers and offers on
  teardown, which was the C10 stale-socket worry; 1.2.2 (12) to 1.2.3 (17)
  start with the mic live and are left out) or the new cap
  `tournamentVoice`, so shipped iOS 1.2.5 (39) gets table voice with no app
  change. The tournament lobby and the time between rounds are a voice room
  too (`tournament:<id>`), but only for sockets that send `tournamentVoice`:
  the next iOS build must start voice on its tournament lobby screen (muted,
  no voice alone: company = the members the server listed or announced there,
  gone on voicePeerLeft), tear it down when it leaves that screen (seated at a
  round's table, watching a table, the main room) and send the cap
  (docs/claude/voice.md "Tournament voice").
  iOS 1.2.6 (owner 2026-11-24, "nobody had voice" in a tournament) does that:
  it sends the cap, runs tournament-room voice in the tournament lobby,
  answers a table-mate's offer before the seating, claims voice's audio
  session only for a call, and has a call's voice-processing unit duck the
  table sounds only at the Min level (VoiceDucking; docs/claude/voice.md,
  "iOS tournament voice"). Still open: how loud the sounds are during a call
  on a device (the simulator cannot record its output).
- **21.10b `serverError`**: listened to since 1.2.0 (deduped against the
  `error` twin, above); the server emits it since V1_REMOVALS #1 phase A and,
  since phase B, ONLY it (no app-level `error`). It shows a toast and, for
  playCard / playerBid / requestSnapshot, resyncs the table; the `error`
  dictionary path stays in 1.2.0 for older servers, and `clientEvent: .error`
  still carries Socket.IO-Client-Swift's own transport errors (a String).
  The replay harness (RecordedGame, ReplayHarness) routes the recorded
  serverError the same way.
- `spectateState` does not exist: the store routes `spectatorJoined` by its
  `snapshot` key (V1_REMOVALS #8).

Known server gaps left as they are: draw-phase rejoin is refused; the socket
a `watchSeat` demotes gets no event (item 16).

## Visible changes to review on the next build (lobby chat)

On the iPad and the open Duo the game lobby and the tournament lobby show the
chat in a right-hand column, like the main room: the players and Ready (and the
tournament's Begin / Cancel) on the left, the scoreboard and active tables above
the tournament chat on the right. Typing there no longer moves the left column.
On phones and the closed Duo the tournament lobby's chat and its field are now
always on screen under the players (the players, scoreboard and active tables
scroll above it); with the keyboard up the field sits on the keyboard and the
keyboard covers Ready / Begin / Cancel. The game lobby is unchanged.

## Visible changes to review on the next build (items 26, 27)

The open Duo turns to landscape (the closed Duo and other phones stay
portrait); in landscape the game log is a side panel right of the table (like the
drawer, the iPad and the web client), in book pose the right page; in tabletop pose the table sits above the fold
and the hand and bid panel below it. The main room and tournament lobby go
side by side on regular width (iPad, open Duo) instead of above 700 pt; the
game lobby, sign-in and register scroll when the keyboard or a short window
leaves no room, and are capped at 560 / 440 pt wide, the game-end card at
460 pt; in the tournament lobby on regular width the header (Leave, title,
round) stays pinned and only the player list scrolls, on short windows; the
bid grid has fixed 44 pt cells (40 pt faces, 44 x 44 hit areas), the bore
and Submit buttons are 40 pt tall with a 44 pt hit area; the capped corner
and bid buttons show the large content viewer on a long press at
accessibility text sizes. A chat line being typed survives a rotation or a
fold, but not a sign-out, a forced logout, account deletion or leaving its
lobby / game. Cards you cannot play are dimmed with an opaque gray (they were translucent, so the overlapped cards' centre pips showed through them). Debug builds only: `-uiFixture`.

## Visible changes to review on the next build (item 25)

The table is laid out from the screen instead of the web client's 1920 x 953
ratios: seats, trick cards and the hand never overlap at 375-1180 pt (on
375-393 pt phones the side seats rise above the side trick cards and the
trick cards are 72 x 104 on the SE); cards fly in from their seat's side
and a collected trick flies to the winner's seat; a long name is cut at
96 pt with "…"; chat bubbles wrap to two lines and sit above (or below) the
seat; the history moved left of my trick slot, my bid bubble left of my
slot; HSI is "HSI 119.2" in 11 pt mono beside the voice button, right of my
trick slot; the bid panel sits just above the lifted hand; the disconnect
banner sits below the Leave / Log buttons; the ScoreBar, bid panel and the
corner buttons stop growing past Dynamic Type xxLarge. Rotating an iPad or
folding the Duo moves everything at once, cards in flight included.

## Visible changes to review on the next build (item 23)

The rejoin log is restored from the snapshot; bore "Nx" annotations and the
ScoreBar bore badge work (real multipliers); the trick clears in state at
trickComplete (no 0.7 s delay) and there is no turn glow during the trick
hold; the bid overlay is disabled with a spinner while a bid is in flight;
my card shows in my trick slot before the server confirms it (a reject
flies it back); bid bubbles stay from the bid until the hand's first card,
beside the top seat and below the side seats' names (clear of the avatar,
glow and name); chat bubbles render for the other seats (not mine over my
hand: the log shows it); a card lifted outside my play window is lowered
when the window opens (two taps always play); the final table stays behind
GameEndView; voice starts after a rejoin (a first-time mic prompt can appear
mid-game) and stops for good if the player leaves during that prompt.

## Seat taps (iOS 1.2.2)

A tap on an opponent seat's avatar or name opens that player's profile sheet (the web's avatar
plate click). The whole hook is `SpriteKit/GameSKScene+SeatTap.swift`: an extension with
`seatName(at:)` (the seat whose 80 x 70 target, in the seat's own coordinates, holds the point;
nil with no table shown), `seatTapName(began:ended:)` and overrides of `touchesBegan`,
`touchesEnded` and `touchesCancelled` that send that seat's current name, a bot's included, to
`SeatTaps.subject`. A tap is a touch that went down on the scene itself and lifted on the same
seat, with no touchable card under the end point: a hand card takes its own `touchesBegan`
and UIKit forwards only the touch's end to the scene, so a card tap is never a seat tap. The
seats still take no touches (only the hand's cards do), no node was added, and the reducer and
render model are untouched; `GameContainerView` presents the sheet
(`playerProfileHost(seatTaps: true)`). Tests: `ProfileTests`
`testSeatTapFindsTheSeatUnderThePoint`, `testSeatTapNeedsTheTouchToBeginOnTheSeatAndNoCardUnderIt`,
`ProfileUITests` `testSeatAvatarOpensProfile`.
