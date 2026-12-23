# Mac table

Never auto-loaded: open it for the Mac table: `GameSKScene+Mouse.swift`, `Views/Game/TableKeyboard+macOS.swift`, `State/Table/HandKeyboard.swift` / `TableKeys.swift`, the table toolbar and inspector (`GameInspector+macOS.swift`), `ScoreToolbarItem+macOS.swift`, `ScorecardPopover+macOS.swift`, `TrickReviewCard+macOS.swift`, `GameEnd+macOS.swift`. Rules every session needs are in `iOSClient/CLAUDE.md`; this file holds the detail. Keep it current in present tense; history goes in PR bodies.

## Input: mouse, hover and keys

### Mouse input and hover

- `SpriteKit/GameSKScene+Mouse.swift` and `Nodes/CardSpriteNode+macOS.swift` (whole-file `#if os(macOS)`); the shared decisions are in `GameSKScene+Input.swift` and `HandNode`.
- A click on the felt is a TableInput `.down` / `.up` pair under one pointer id with the click count (a double click is one tap), so a seat's avatar opens its profile (or watches it, `seatTapped`) exactly as an iOS tap, through `SeatTaps` and `playerProfileHost(seatTaps: true)`.
- A hand card activates on mouse-up inside it (`HandNode.pointerDown` / `pointerUp`, using the hover's own hit test, so the strip a raised card uncovered is still that card); a press dragged off does nothing; a Control click on a card does nothing.
- A right click or Control click on a seat's avatar opens an NSMenu (`seatMenuEntries` / `perform`): View Profile, Watch Hand for a pure spectator where `ShoulderRules` allows, Report… / Block….
- Hover: an NSTrackingArea the scene owns on its SKView (`installPointerInput`, called from `didMove(to:)`, one per scene, removed in `willMove(from:)`; `.activeInKeyWindow`, `.inVisibleRect`). `.hover` raises a playable card by the web's hover lift under its own action key (`HandNode.hoverKey` = `"hover"`) (never `CardAnimations.liftKey`); a dimmed card stays down and shows its blocked reason after `HandNode.blockedTagDelay` 0.5 s (`blockedTagKey` "blockedTag"); the cursor is the pointing hand over a playable card or a seat's avatar, only while the window is key.

### Card activation policy

- `HandNode.ActivationPolicy`: `.liftThenConfirm` (a click lifts, a second click plays, as an iOS tap) or `.clickPlays`. Default `ActivationPolicy.platformDefault`: `.clickPlays` on the Mac, `.liftThenConfirm` on iOS (owner decision; `ActivationPolicyDefaultTests`).
- The stored UserDefaults preference `cardActivation` overrides it (`-cardActivation liftThenConfirm` as a launch argument; tests set `activationPolicyOverride`); Settings > Table writes it.

### Hand keyboard and first responder

- `HandKeyboard`, through the scene's `keyDown` (no `.onKeyPress`): the arrows, Home and End move the hand's focus (`glow.focus` ring; a mouse press hides it), Return and Space do what a click does, Esc clears it; other keys go to `super.keyDown`.
- The scene has the keys only while its SKView is first responder: a click on the table, or my play window opening with the window's focus nowhere (which makes the SKView first responder); never taken from a text field, a sheet or a popover.
- Playing the last card by keyboard: `HandNode.onAnnouncerFocus` -> `GameSKScene.focusAnnouncer` keeps the SKView first responder, posts `layoutChanged` so VoiceOver leaves the removed card, and announces "Your last card is played." (`MacInputTests.testPlayingTheLastCardByKeyboardFocusesTheAnnouncer`).

### Bare table keys

- `State/Table/TableKeys.swift` (pure) + `Views/Game/TableKeyboard+macOS.swift`: one local NSEvent monitor while the table is up, read only when the table's window is key and no text field, sheet or popover has the keys; Command / Control / Option go to the menus.
- M mutes; holding ` shows the voice overlay; digits / B / Return / Esc work in my bid panel (`bidPanelKeys`, a 0.8 s two-digit window for 10 to 13); Esc clears the hand's focus; every other key goes on to the scene's `keyDown` (HandKeyboard).
- A held digit, B or Return is one press: the key's auto-repeat is swallowed in the bid panel (otherwise a held 1 becomes 11 and a held B cycles every bore). Return with nothing highlighted stays the hand's.
- Tests: `TableKeysTests`, `Mac/TableKeyboardMacTests`.

### Keyboard-only play

Mac only; iOS is unchanged.

**The table's keys.**
- **Hand** (HandKeyboard):
  - Left / Up and Right / Down move; Home and End jump to the ends.
  - With nothing focused, the first navigation key (Home included) only reaches the hand's one stop, the first playable card (the web's one tab stop).
  - Return / Space do what a click does; on a dimmed card they say why (e.g. "Must follow suit.").
  - Esc clears the focus; the next navigation key reaches the stop again.
- **My bid panel** (TableKeys):
  - A digit bids; two digits within 0.8 s give 10 to 13.
  - B is the bore.
  - Return submits; Esc clears.
- **Voice:** bare M, and a held `` ` ``.
- **Menus:**
  - Cmd-/ Ask a Bot
  - Opt-Cmd-I Show Chat / Hide Chat (View; the one chat and log command; Cmd-L does nothing)
  - Cmd-Delete Exit Game…
  - Shift-Cmd-M Voice > Mute Microphone / Unmute Microphone
  - Cmd-0 / Cmd-+ / Cmd-− Actual Table Size / Larger Table / Smaller Table (View)

**Routing hand keys** (`Views/Game/TableKeyboard+macOS.swift`). A table opens with the window itself as first responder, and the scene reads hand keys only while it is first responder. So `TableKeyboard.routeHandKey` (in the monitor, before the bare keys):
- hands an arrow, Home or End to the scene, and Return / Space only while a card has the focus;
- never acts with Command, Control or Option held, or while a text field, sheet or popover has the keys;
- makes the scene's SKView first responder whenever no control has the keys.

`leavesKeysToTable(_:window:view:)` is true for the window, nothing, or a view the SKView sits in (such as SwiftUI's hosting view). It is false for a control, a text view or another view, so a control focused by Full Keyboard Access keeps its keys. `routesToHand(_:handFocused:bidHighlighted:)` leaves Return to TableKeys while a bid is highlighted, even with a card focused; Space and the arrows still go to the hand.

**Leave alerts** (`Views/Game/LeaveAlertPresenter+macOS.swift`). The "Exit game?" alert's destructive button has Cmd-Delete as its key equivalent (`LeaveAlertPresenter.confirmKey` = "\u{7f}" with Command), the macOS HIG key for a dialog's destructive button. Return is never the destructive button, Escape keeps, and the tournament lobby's Leave / End / Stop Watching alerts share the same key.

Cmd-Delete is also Exit Game…'s menu key. While an alert is open, a local key monitor (`holdsBack`, installed by `present` and removed by the answer, `close` and `discard`) swallows a Cmd-Delete that is an auto-repeat or arrives within `armDelay` (0.35 s) of the alert opening. One press never opens and confirms.

**Fixture mode on the Mac.**
- "fixture.sent" records `playerBid:<bid>` / `playCard:<rank>_<suit>` (`UIFixture.recordSent`).
- The probe `table.keys` (`Debug/TableKeysProbe+macOS.swift`) reads "responder=<table|nowhere|elsewhere> focus=<card id|announcer|-> ring=<0|1> lifted=<id|-> first=<the key window's first responder's class>". It is polled every 0.2 s while a table is up.

**Tests.**
- `BABOnlineUITests/Mac/MacKeyboardPlayUITests.swift` (whole file `#if os(macOS)`, in `BABOnlineUI-macOS.xctestplan`) plays the fixtures with key presses only:
  - trick-mid-lead3: the arrows, Home, End, Esc, Return on the dimmed 5 of Spades, and Return on the first playable card (sends `playCard:...`, hand 12 -> 11, trick 3).
  - bidding-mid: 3, Esc, "12" and Return (sends `playerBid:12`).
  - Cmd-/ (`/help` sent).
  - Opt-Cmd-I opens the chat with the cursor in the field; typing m3 becomes the draft; Esc then 4 highlights the bid.
  - Cmd-Delete -> "Exit game?" -> Escape keeps (nothing sent); Cmd-Delete again, then Return and Cmd-D do nothing; Cmd-Delete sends /leave.
  - `testAskAndTheChatByTheirShortcuts`: Cmd-L does nothing.
- Unit tests:
  - `Mac/MacInputTests`: `testReturnSubmitsAHighlightedBidEvenWithACardFocused`, `testTheHandsKeysReachTheTableFromNowhere`, `testWhichKeysAndRespondersLeaveTheHandItsKeys`.
  - `MacChatInspectorPlaceTests.testTheFixtureResetOpensTheChats`.
  - `Mac/LeaveAlertPresenterMacTests`: `testCmdDeleteExitsAndReturnDoesNot`, `testAHeldOrDoubledCmdDeleteNeverConfirms`, and the Cmd-Delete pin in `testTheButtonsAnswerOnceForTheirAlert`.
  - `Mac/MacChatCommandTests`.

**Not covered:** a live play-through against a server (fixtures only), the menus' enabled states in the VM, the bore key and Space in the UI test (they are unit-tested), and voice keys (fixtures have no voice).

### Table keys while the voice popover is up

(`TableKeyboard+macOS`, `MacKeyFocus.tableKeysFree` / `TableKeysState`.) The popover is not a blocking child window: a key typed while it has the keys is the table's (digits, B, Return, M, the hand's arrows, Home, End, and Return / Space on a focused card) unless a control of it has the keys (`voicePanelLeavesKeys`): a focused button (not a pop-up) keeps only Space and Return and leaves the arrows, Home and End to the hand (`buttonLeaves`); a slider keeps its arrows; a text field keeps the table window's keys.
- The popover has the keys when the event is its own or when the table window's first responder is a view of the popover (`TableKeyboard.panelHeldResponder`: under Full Keyboard Access, opened from the toolbar mic's "Voice Panel…", the popover's first key view can become the TABLE window's first responder while the table window stays key).
- `TableKeyboard.routeHandKey` sends such a key from the popover's window straight to the scene whoever the table window's first responder is, since AppKit delivers it to the popover, never the SKView; the SKView takes the table window's keys too unless a control there holds them.
- When the popover goes (`hide`, `systemClosed`), `VoicePanelPresenter.releaseKeys` gives a window whose first responder is a view of it (or a view already out of any window) its keys back (`makeFirstResponder(nil)`), so the arrows reach the hand after it closes.
- Any other sheet or popover still blocks the table's keys. Esc closes the popover first (`TableKeys.Context.voicePanelOpen` -> `.hideVoiceOverlay`, the bid stays highlighted); the next Esc is the bid's / the hand's.
- DEBUG probe `table.keys` ends `key=<table|panel|other|-> panelFirst=<class|-> tableFirst=<class@table|panel|none|other|->`.

### Seat menu safety and hover ring

Seat right-click (`SeatMenuEntry.safety`): Report… and Block… (Unblock for someone I block) under a separator after View Profile / Watch Hand, only for another person's seat (never mine, a bot's or one a lazy / resign bot plays); ids `seat.menu.report`, `seat.menu.block`, `seat.menu.unblock`. The scene sends the request to `SeatSafety.subject`; `Views/Game/SeatSafetyHost.swift` asks the report reason with the existing prompt, confirms a block with the profile's "Block <name>?" (`SeatSafety.blockMessage`), unblocks at once, and shows the Safety result only while the table's game log inspector (which has its own) is closed. Hover ring: a 2 pt ring in the focus ring's colour round the avatar under the pointer (`SpriteKit/Nodes/OpponentHandNode+Hover.swift`, role `ring.hover`; cleared when the pointer leaves or the scene goes; never on iOS). Tests: `SeatMenuSafetyTests`, `Mac/MacSeatMenuTests`, `Mac/MacInputTests` (hover ring).

## Table window: toolbar, size and inspector

### Table toolbar

- `GameContainerView`: `controlsInBar` = `usesVerticalBar || macToolbar`, so `showsBarControls` is true at the table on the Mac and the felt's corner buttons, their layout room and the iOS log drawer are never drawn there.
- Items: Exit leading; trailing: the chat and log toggle ("Show Chat" / "Hide Chat", Opt-Cmd-I from the View menu), Ask a bot (the gold lightbulb, enabled only while `showsAssistAsk`; the bid panel's and the felt's lightbulbs are not drawn), the tutorial switch, my mic last (`barMicLast`; `MicSpot` puts it in the bar once voice runs at my seat). Each item has a `.help` tooltip (`macHelp`).
- The felt runs under the toolbar (`.backgroundExtensionEffect()`).
- The score is a toolbar item in the principal slot (`Views/Game/ScoreToolbarItem.swift`: `MacScoreBar.enabled`, one line to put the score bar back over the felt; `ScoreToolbarItem+macOS.swift`: `ScoreToolbarContent`, a scoreboard 400 to 560 pt wide by its room, centred over the table pane while the inspector is open, `MacScorePlacement`); a click opens the scorecard popover; the toolbar item keeps the score bar's accessibility identifiers (`scoreBar.teamNames` / `oppNames`, `scoreBar.teamScore` / `oppScore`, `scoreBar.teamMult` / `oppMult`, `scoreBar.seat.<n>`). `TableChrome.scoreBarInToolbar` lets the zoom use the measured top bar (0) instead of forcing 110.

### Inspector: the game log and chat stream

- `Views/Game/GameInspector+macOS.swift`: the inspector is `GameLogPanel(style: .docked)`, the same panel as the Duo's docked panel: the "Game Log" header with the speaker (`SoundToggleButton`, Mac `.help` "Turn sound off" / "Turn sound on"), the same rows in the same order and colours (chat lines, bids, tricks, faults, /help, the tutorial's lines, my private rows) and the chat field with its slash commands. `MacInspectorState.width` 300 pt on the right with a `separator` of 1 pt; accessibility identifier `inspector`. `GameLogPanel` is the iOS file plus the Mac's own `bareButtonStyle` / `borderlessOnMac`.
- The sound toggle stays in the log's header, not the toolbar: iOS and the Duo keep it there and `SoundToggleUITests` finds it beside the chat field.
- `MacInspectorState` (pure) collapses the inspector where the table pane would drop under `minTablePane` 900 x 600 and reopens it when the room returns unless the player closed it; the toggle always does what it says (closing holds at every size, opening without room docks it until the room returns). UserDefaults `macInspectorClosed`, `macInspectorOpenedWithoutRoom`. The default 1180 x 820 window opens with it collapsed (an 879 pt pane); it opens by itself from a 1201 pt wide window.
- Unread chat (other people's lines only; a bot's table talk never counts, owner 2026-12-23, iOS and Android the same): the panel marks chat read while it is in the window (`.docked`: on appear and as lines come), and the inspector is in the window only while open, so the count builds only while hidden and shows on the toolbar's log toggle (`.badge`; VoiceOver value "N unread", set after the badge so the count is not read as the item's value; tooltip "Show chat and game log: N unread (⌥⌘I)"; `MacInspectorState.badge(unread:open:)`, the macOS branch of `logBarButton`). Showing it (the toggle, Opt-Cmd-I, or the room coming back) reads it.
- Fixture: `-uiChatWhileClosed YES` on a table fixture sends hal's line "you there? (n)" 1 s after each close of the table's inspector (`UIFixture.seedTableChatWhileClosed` in `Debug/UIFixture+ChatUnread.swift`, on `macInspectorClosed`).

### Table size: pane cap and zoom ceiling

- `TableChrome.maxTablePane` is nil on iOS (every iOS layout unchanged; `TableZoomTests`' zoomed digest over 1610 iPad / Mac panes x chromes, `LayoutDigest.zoomedDigest()`, and the phone digest pin it). On the Mac `TableLayout.platformMaxTablePane` = `macMaxTablePane` 1412 x 919, the table pane at which the zoom reaches `maxZoom` 1.4 in the default window's aspect.
- A larger pane lays the table out in the capped pane (`tablePane(for:chrome:)`: the cap plus the safe area, bars and banner) and centres it in the whole pane (`tableRect`; `size` / `paneSize` are the whole pane's, so the felt still fills the window). The cap tries both axes, then height only, then width only, and is used only where it keeps the whole pane's zoom and is not degraded.
- `TableChrome.zoomCeiling` (nil = none): the zoom search starts at the ceiling snapped down to a 0.05 step, so the zoom is min(automatic, ceiling). The user's ceiling enters at `GameContainerView.tableZoomCeiling`.
- `Platform/TableZoomCeiling.swift`: a ceiling of 1.0 to 1.4 in `zoomStep` steps, nil = automatic (a ceiling at the cap is stored as automatic), UserDefaults `tableZoomCeiling`. `TableZoomCeilingStore.shared` (Smaller Table steps down from the zoom the table shows) feeds `GameContainerView.tableZoomCeiling` -> `TableChrome.zoomCeiling`.

### Game toolbar items from the draw

- macOS puts `.primaryAction` items (`.barTrailing`) on the toolbar's leading side, beside Exit, until a principal item takes the middle, and the score's principal item is there only at the table (`scoreInToolbar`). So `GameContainerView`'s toolbar adds `ToolbarSpacer(.flexible, placement: .barTrailing)` after Exit whenever the score is not there (the draw, the results); the trailing items then sit at the trailing edge from the start and do not jump at the deal.
- The lightbulb (Ask) and the tutorial's switch show from the draw too, disabled until the deal (`GameState.showsAssistBarItemFromDraw`, macOS only: at the draw the viewer is an entrant, seated at the deal; never a spectator or Get Your Bid). Otherwise their arrival pushed the chat about 80 pt left.
- Tests: `TutorialTests.testTheMacToolbarHasTheLightbulbAndTheSwitchFromTheDraw`; VM `MacGameToolbarUITests` (fixture `draw-deal`: Exit leads, the log, Ask and the tutorial trail during the draw and at the table, at one x before and after the deal and every sample between; screenshots `mac-toolbar-draw` / `-game`).

## Toolbar score and scorecard

### Toolbar score (ScoreToolbarContent)

Mac only; iOS's `ScoreBarView` and its sheet are unchanged (the Mac's lines there are `#if os(macOS)`). Code: `Views/Game/ScoreToolbarItem+macOS.swift`.

- Layout is a scoreboard: each side's score (bold, monospaced digits, its team's colour) at its end of the toolbar capsule spanning both lines, right-aligned on the left and left-aligned on the right in a slot as wide as the wider score, so each score sits `scoreGap` (8 pt) from its own lines whatever the two widths. Each side's two lines face the middle: the names, then the bids behind the target and the tricks.
- Middle column: "Trump 9♣" over "Hand 6 ›", at the item's centre. Its width is `TypeScale.centre(trump:)`: the widest of "Trump 10♠", "No trump yet", "Hand 13 ›" and the current trump, so it never shrinks or cuts and changes only for a joker; the sides' texts stay at their columns' outer edges.
- Both lines run across the three columns on shared baselines (names | trump | names; bids and tricks | hand | bids and tricks).
- Type steps (`TypeScale`, measured with the NSFonts the views draw; score = size + 6): the largest of 13, 12, 11 pt at which everything fits whole (`teamLayout`; a typical game is 13 pt at 560 pt); else 11 pt with each name cut at its end (`fittedNames` / `cutName`, Mac-only: both names and the "/" always show; a bot keeps "🤖 " while three letters fit behind it, else drops it for the letters, never "🤖…"); then both lines without the word "Tricks" (`DetailsForm.compact`); then 10 pt (only the narrowest item with four-digit scores and two-digit bids).
- Bore level: shown as the bid's own word inside the bids, in the warning colour, in every form and width ("◎ 2B/1  Tricks: 1/6"; `parts(_:form:)` returns `DetailsParts`: `inline` wherever the bids' "/"-words hold it, "1/2B" too), never twice; it stands on its own (`separate`) only while the bids do not carry it, beside the score (first on the left, last on the right).
- Get Your Bid (`soloLayout`): three equal columns (each score right-aligned in the widest score's slot, `scoreGap` from its name, over "Bid 3 · Won 1"; "Bid – · Won 0" before the bid; compact "◎ 3 · 1", then "3 · 1"), trump and hand last, on the same lines and type steps.
- Width: 400 to 560 pt (`minWidth` 400, where the worst names and scores still fit; `maxWidth` 560; `maxHeight` 36); the width is the room `MacScorePlacement` leaves it.
- Accessibility ids and labels: `scoreBar.teamNames` / `oppNames` / `teamScore` / `oppScore` / `teamMult` / `oppMult` (the level's own Text, inline or separate), `scoreBar.seat.<n>`, `scoreBar.scorecard` over the middle column; tooltip "Click for the scorecard". The score column exposes the iOS bar's DEBUG value via `.exposesValueOnMac()` (read by GybUITests).
- Rejected variants: a Grid with the score at the head of each side's second line; the scores flanking the middle column.
- Tests: `Mac/ScoreToolbarRenderTests` renders every case (a typical game, a bore, 20-character names, a spectator, the draw, Get Your Bid) at 400 / 430 / 560 pt with ImageRenderer over a dark glass-like capsule to `TEST_RUNNER_BAB_SCORE_SHEET` (else the temporary folder) and measures the drawn texts through the DEBUG probe `ScoreToolbarProbe` (on each Text, inside its column's frame): baselines equal within 0.5 pt across columns, scores too; each line's texts the same height and drawn whole; each score `scoreGap` from its lines; columns mirrored about the centre; a bore level inside its line; everything inside the item; plus `testOneTypeSizeForTheWholeItem`, `testABotsNameKeepsALetter`, `testTheBoreLevelIsShownOnceBesideItsBids`. `MacTableSizesTests` checks the width rule with the worst case (every line fits whole at the chosen size in every window; `testTheMeasuredSecondLineIsTheDrawnOne` at 13, 12, 11, 10 pt, both sides, a separate level) and its contact sheet draws the score placed (no title).

### Score placement with the inspector open (MacScorePlacement)

- With the chat / log inspector closed the score is centred in the window; open, its centre is the table pane's (the felt left of the inspector and its 1 pt separator), as far as the toolbar items allow, moving in the same update as the pane (inspector toggle, Opt-Cmd-I, a resize, the inspector collapsing by itself).
- Why the mechanism: AppKit centres a principal item in the whole window, NSToolbar's centred items are window-centred, and SwiftUI offers no section-relative centring for this inspector (it is a hand-made pane in the HStack, `GameInspector`, not `.inspector`, so no tracking separator). So the principal item is the score plus clear room after it, `MacScorePlacement.trailingPad` = 2 x `shift`, and AppKit's own centring puts the score's centre `shift` left of the window's. A second principal item for the room froze the score item's width at its first layout (the toggle left it 400 or 560 pt and off-centre by up to 120 pt).
- The toolbar's shared glass would wrap the room too, so the item hides it (`.sharedBackgroundVisibility(.hidden)`) and the score draws the capsule itself (`.glassEffect(.regular, in: .capsule)`, the popover anchored on the score before the padding).
- Tooltip: `ScoreToolTip`, an NSViewRepresentable whose NSView `toolTip` covers the score and lets clicks pass through. `.help` on a SwiftUI toolbar item goes to the whole item, so it showed over the empty room above the inspector.
- The room acts as the toolbar's empty space (a press drags the window, a click opens nothing, a double-click does what the empty toolbar does); the item's accessibility frame still spans it.
- Maths: `MacScorePlacement.of(windowWidth:tablePaneWidth:)` (pure) and `of(content:inspectorOpen:)` (from GameContainerView's measured window content and `MacInspectorState.tablePane`). The table's toolbar shows no title or subtitle (`MacWindowSubtitle.showsTitle(screen:)` is false for the main room and the game), so the leading items are the window controls and Exit, ending 136 pt in, and the trailing ones Chat, Ask and the tutorial's switch, starting 127 pt from the other edge, 198 pt with my mic's 75 pt pull-down (measured in the tart guest at 960 to 1400 pt via `MacScoreCentreUITests`' `leadingEnd` / `trailingStart`; muted `mic.slash.fill`, `mic.fill` and listen-only `headphones` are within 2 pt). `leadingItems` 150 and `trailingItems` 210 reserve those with a margin (the mic's always, so the score never moves when voice starts). Since AppKit centres the item, the room after the score reaches as far into the trailing side as the score starts from the leading edge, so the score keeps `sideRoom` = max(150, 210) = 210 from both edges. Width = `ScoreToolbarContent.width(room: 2 x (pane / 2 - sideRoom))` clamped to 400...560 (closed: the window rule, `othersWidth` = 2 x `sideRoom` = 420: 540 pt at 960, 560 from 980 up). Centre = min(window / 2, max(pane / 2, sideRoom + width / 2)); `shift` = window / 2 - centre.
- Resulting sizes: open, the score is over the pane's centre from an 820 pt pane (a 1121 pt window): at 1180 (the default) 459 pt wide, at 1300 and 1400 560 pt, each 150.5 pt left of the window's centre. Below that the narrowest score keeps 210 pt and stops right of the pane's centre (960 with the chat open: centre 410, the pane's 329.5, the window's 480). A long lobby name does not affect the table: it is only the window's title.
- Tests: `Mac/MacScorePlacementTests` (the reserve covers both sides and the smallest window centres the narrowest score; closed = centred with the window rule at every window 960...2560, clear of both reserves; open: over the pane's centre from 1121 pt up (asserted from 1130 in 10 pt steps), inside the pane, else pressed against the reserve at the narrowest width, never right of the window's centre, the trailing pad symmetric, clear of the trailing reserve; sizes 1180, 1201, 1300, 1301, 1400, 1728 over the pane's centre, 960 at 410; continuous with the width; degenerate sizes). `MacScoreCentreUITests` (macOS UI plan, tart guest: 1400 open by itself over the pane within 2 pt, closed by the toggle centred, open again by Opt-Cmd-I; the scorecard opening under the moved score and Escape closing it with the chat field focused; the room showing no tooltip, opening nothing on a click, dragging the window and double-click behaviour; a 150 pt edge resize followed; 1180, 1300 and 960 open and closed; my mic in the toolbar (`-uiVoice YES`) at 960 and 1180; a 33-character lobby name (`-uiLobbyName`, which also renames a table fixture's lobby) at 1400 and 1180; a lobby (`game-lobby-family`) showing its name in the toolbar; in every table case Exit leads, the item is 8 pt or more clear of it and of the trailing items, no title or subtitle text in the toolbar while the window's accessibility title is "<name> – Hand 6 · Trump 8♥", measured items 8 pt or more inside their reserves, Exit, Chat and the tutorial clickable; screenshots kept).

### Scorecard popover

- On the Mac the scorecard is a popover: `Views/Game/ScorecardPopover+macOS.swift`, `scorecardPopover(isPresented:gameState:)`, opened from the toolbar score and from `ScoreBarView` when `MacScoreBar.enabled` is off. iOS keeps its `.sheet` in the `#else`.
- It is AppKit's transient NSPopover under the item, arrow on it. `MacScorecardPopover.width` = `MacSheet.minSize.width` (520 pt). Height is the content's, up to `maxHeight(windowHeight:)` = max(`minHeight` 220, table window content height - `windowMargin` 90). The window comes from `AnchorWindow`: the anchor's own window through an NSView, else the main window, never the key window (the popover's own once up, which made it shrink 64 pt at every store update). Rows scroll inside beyond that; it still opens at the hand in play.
- Closing: a click outside, or Escape (a hidden, unfocusable `.cancelAction` button, so no focus ring; no close button, as system popovers). `EscapeMonitor` (a local key-down monitor while it is up) closes it on Escape whichever window is key: with the chat field focused (Opt-Cmd-I) the popover is not key and Escape would go to the field. A click on the score while it is up closes it: its mouse-down closes the popover, and `MacScorecardPopover.mayOpen` refuses an open within `reopenGuard` (0.4 s) of a close (`closedAt`) so the mouse-up's tap does not reopen it; both openers use it. The phase rule (game end / leaving) still closes it.
- Tests: `Mac/MacScorecardPopoverTests` (a popover window, never a sheet, 520 wide, three rows' height, thirteen rows capped at the smallest window's room; the cap follows the table window (13 rows 20 pt taller in a 660 pt window than in a 640 pt one) and holds with the popover key through store updates; `.transient` behaviour; Escape closes it and clears the opener's state; the reopen guard). `MacScorecardPopoverUITests` (macOS UI plan, tart guest: the toolbar score opens it under the score; a click on the felt, a second click on the score and Escape close it; no close button; a click inside leaves it up).

## Trick review (won-trick popover)

macOS only (iOS has its own: `docs/claude/ios-table.md`, Looking back at won tricks); no wire or server change. The Mac counterpart of the web's `TrickManager` hover fan, but as a native popover (system material and arrow, as Xcode's and Calendar's hover popovers), per the Mac-native rule. The game window's title is unchanged by it.

- Store: the table store keeps the hand's won tricks (`ScoreSlice.wonTricks` / `wonTricksUnknown` in `State/Table/TableState.swift`, `WonTrick` and the logic in `State/Table/TrickReview.swift`, shared with iOS; docs/ios-table-store.md "Won tricks").
- Presentation: hovering a won-trick icon the viewer may look at shows that trick in an AppKit `NSPopover` anchored on the icon (`SpriteKit/GameSKScene+TrickReview+macOS.swift`, `TrickReviewPresenter`; content `Views/Game/TrickReviewCard+macOS.swift`: "Trick 3" / "Won by hal", the four cards in play order with the card art, each over its player's name, the lead marked by Game History's triangle, the winner by an accent ring and a checkmark).
- Who may look (`TrickReview.mayReview`, the web's `faceUp = mine || spectator`): a seat (and a lazy owner) its own team's pile; a Get Your Bid seat its own pile; a pure spectator every pile; a watcher over the shoulder the watched seat's team's. Other icons stay as they are.
- Timing: the first open waits `hoverDelay` 0.3 s (the pointer crossing icons on its way to the hand opens nothing). One popover per row: moving to the next icon moves it at once (`positioningRect`; `TrickHistoryNode.icon(at:)` has no gaps), moving off closes it. It closes when the history, the deal, the game, the viewer or the table changes (`TrickReview.Signature`) and when the scene goes; a name changing under it (a seat changing hands) updates it in place; after a relayout (resize, inspector) it is placed again when its spot is now covered or past the table's edge.
- Never takes keys or clicks: `behavior .applicationDefined`, its window `ignoresMouseEvents`, the table window kept key so hover keeps arriving; `MacKeyFocus.blocksTableKeys` skips such a child window so the table's keys keep working under it.
- Placement (`TrickReviewPlacement`, from its measured window: content plus popover chrome): the first side of the icon (above, left, right, below) inside the table and clear of the trick cards in play and my hand with its lift room (empty trick slots may be covered; when a card lands under the popover, `sync` places it again); then the same at a compact size (smaller cards and type); then on the screen past the window's edge as AppKit popovers do (AppKit slides it along the screen edge across the arrow; the placement predicts that); then the least covered. Along a row it keeps its side and size unless the next spot is covered.
- Keys: Game > Review Won Tricks (Cmd-T, `CommandsEnablement.reviewTricks`, title `reviewTricksTitle`) opens the latest reviewable trick; Left / Right (Up / Down) step; Escape or Cmd-T closes (`TableKeyboard` hands those keys to it only while the keys opened it); a click anywhere in the app closes it too (a local click monitor while the keys' review shows; a click on an icon the viewer may look at keeps that trick as a hover; the click still does its job).
- VoiceOver: one element per reviewable icon (`TrickReviewAccessibility`, id `history.review.<row>.<i>`, label "Trick 3, won by hal", value "jon: 2 of Diamonds, ivy: 4 of Diamonds, ...", action "Show Cards"); the popover's title and cards are their own elements (`trickReview.title`, `trickReview.card.<i>`).
- Fixture: `trick-mid-lead3 -uiTrickReview YES` (`Debug/UIFixture+TrickReview.swift`: three tricks won, two by my team; my card answered by kim's and the trick to me; with `-uiAsSpectator YES` a spectator's view). Probe `table.review` (`Debug/TrickReviewProbe+macOS.swift`: open icon, source, number, edge, key window, click-through, size `regular|compact`, the popover's frame and `clear=ok|over:trick,hand`, each occupied trick slot's frame, the icons' screen centres, `made` = NSPopovers opened).
- Tests: `TrickReviewTests` (store from live events, snapshots and buffered catch-up, resets, who may look incl. Get Your Bid, every recorded game's replay against the piles' counts and the checkpoints' trickHistory); `Mac/MacTrickReviewTests` (hover, rows, keys, closing, placement at the Mac's table sizes and tiers, a card landing under it, the real popover); `CommandsEnablementTests`; `Mac/MacTrickReviewUITests` (VM: a seat, a spectator, a watcher, a new trick won, Cmd-T and the keys, the VoiceOver elements; screenshots `trick-review-*`).

## Game end: results over the table pane

- `Views/Game/GameEndPlacement.swift` (pure, shared): `platform` is `.window` on iOS, `.tablePane` on the Mac; `resultsUp(phase:hasResults:)` (`.ended` with `gameEndData`); `keepsTableChrome(inGame:resultsUp:)` (in game, or results over the table pane); `exitReturns(resultsUp:)`; `returnTitle(inTournament:)`.
- `GameContainerView`: `tableChromeUp` drives `showsBarControls`, the Mac's `inspectorOpen` and the inspector command's enabled state (all `inGame` on iOS). GameEndView goes in the table pane's overlay beside the draw's (`showsResults(in: .tablePane)`, `.accessibilitySortPriority(1)` so VoiceOver reads the results before the felt and the inspector); iOS keeps the outer ZStack (`showsResults(in: .window)`).
- Under the results the toolbar keeps Exit, the log toggle and my mic (`MicSpot`, a spectator's too); Ask a bot and the tutorial switch go (`showsAssistBarItem` is false at `.ended`); the score leaves the principal slot (`showsTable`). The window subtitle reads "Game over" (`MacWindowSubtitle.text(gameOver:)`, `gameOverText`, from BABCommands); the table's toolbar shows no title or subtitle — the card's own title (Victory! / Defeat / TIE GAME, a spectator's "Game Over") and the log's last "Game over" line say it. View > Show Chat / Hide Chat stays on (`InspectorCommand`, enabled by `GameEndPlacement.keepsTableChrome`).
- The way out: the toolbar's Exit (tooltip "Return to Lobby") and the Game menu's exit item, retitled "Return to Lobby" / "Return to Tournament" (`TableCommands.resultsReturnTitle`, `CommandsEnablement.leaveTitle`, Cmd-Delete, off while a text field has the keys), run the card's own action (`GameEndView.leaveResults`: play again's `LobbyReturn.enterOnReturn` and its one lobbyReturnSeen, else returnToTournament or the main room), never the "Exit game?" alert or `/leave` (`GameScreen.exitTapped`; iOS's is `handleLeaveTapped`). A tournament game's menu reads "Return to Tournament" also while the card's button says "Join cut for a buck".
- A keyboard-focused card is cleared when the results come (`handNode.clearKeyboardFocus()`), so TableKeyboard never routes Return to the hidden hand.
- Primary button (`Views/Game/GameEnd+macOS.swift`, `GameEndPrimaryButton`: Return to Lobby, and CutScoreStrip's Return to Tournament / Join cut for a buck): a large `.borderedProminent` push button in the accent with `.keyboardShortcut(.defaultAction)`, dropped while a text field has the keys (`GameEndKeys.primaryShortcut(editingText:)` over `MacKeyFocus.isEditingText`); tooltip "Return to Lobby (↩)". The card keeps its own surface (the draw has no Mac card either: its content sits on the scrim), the segmented Summary | Scorecard and the scorecard; play again's rules, the spectator's "Game Over", tournament games, the badges toast and sounds are the same as iOS.
- Closed chat under the results: the server retires a game at gameEnd (`gameHandlers.finishGame` -> `GameManager.endGame` -> `_retire`: every `playerGames` / `spectatorGames` entry and the room gone), so a `chatMessage` there is dropped ("Chat rejected: not in a game"), and the play-again lobby's `lobbyChat` would settle the person in the lobby (`playAgain.settle`), making them an extra of a game the others start while their results still show. So `GameLogPanel(chatClosed:)` (macOS-only property) draws no field, Send or command list (a disabled field still reads as something to type in, so it is a read-only conversation, as Messages shows one nobody can reply to) but `ChatClosedNote`: one centred secondary footnote "The game has ended. Chat is closed." (`GameEndKeys.chatClosedNote`, id `gameLog.chatClosed`), and ends the log with `GameOverLogLine`, "Game over" in the time divider's look, a header (`GameEndKeys.gameOverLine`, id `gameLog.gameOver`), scrolled to when the results come. The log above stays readable.
- Server follow-up if ever wanted (not done, cross-platform): keep a finished game's sender mapping and recipients for a grace while results show (`resolveSender` returns null after `_retire` today), deliver only to sockets still on those results (not in another game, a lobby screen (`afterGame.unsettled` settled) or a tournament), with a clientHello cap so shipped clients never get a chatMessage after gameEnd; then the field opens and the UI tests add typing "gg" + Return sending, not leaving.
