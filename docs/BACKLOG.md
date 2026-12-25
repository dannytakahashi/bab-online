# Backlog: known issues and ideas

Small, known, non-blocking items the owner chose to defer. Add new ones here and
remove an item in the PR that fixes it.

## Get Your Bid (web, 2026-11-24)

First version; each of these was left out on purpose (`server/CLAUDE.md` "Get Your Bid").

- **Rainbow bonus: none.** The owner's scoring lists no rainbow, so the mode has
  none. If the 4-card hand's +10 should apply per player, it is a rule change in
  `gameHandlers.handlePostBid` / `scoreGybHand` and one line in docs/RULES.md.
- **No statistics, standings or game records.** A finished game writes nothing.
  Counting them needs a record shape for three solo players first (the
  `gameRecords` doc and the 12 stats are all per team).
- **Not saved across a deploy.** `gameCodec` refuses the mode, so a table in
  progress ends with the usual "interrupted by a server update" notice even
  with `LIVE_PERSIST=on`.
- **The bots are simple.** `gybStrategy.js` bids the hand's expected tricks and
  then takes or ducks trick by trick; it keeps no card memory and never plays
  to make an opponent miss.
- **Not checked by eye:** three humans in three browsers, a spectator's and the
  over-the-shoulder view of such a table, voice, Safari / Firefox, window sizes
  other than 1600 x 900.

## Voice mesh

- **Opus DTX** (`usedtx=1` in both clients' SDP) only after a measured run;
  muted web pages already send nothing (voice.md, Measuring the mesh).
- **The harness** (`scripts/voice-mesh-measure.mjs`) has no TURN, reload,
  network-drop or WebKit scenario yet.
- **A silent watcher counts as company at a tournament's mesh table.** Once a
  `voiceSettings` came there, the web and iOS count every name on the watching
  list, also an outsider or a member on an older app, who has no voice. A player
  whose only company is such a watcher keeps voice and the mic up with nobody to
  hear them. An SFU table is right (its roster is the company). A fix needs an
  additive field that says which watchers are in voice.

## iOS: iPad (since 1.2.0 build 5, PR #241)

- **Draw for Deal cards don't grow on iPad** (the owner's top pick of the three).
  The table is drawn at `textureZoom` 1.4 on iPad, but `DrawPhaseView`'s cards keep
  their phone size, so they look small beside the bigger table.
- **The table still shrinks mid-hand when the disconnect banner gets tall.** The
  iPad table keeps one size through a game, except when the disconnect banner
  is taller than about 60 pt: two disconnected players, or one plus the
  Replace-with-Bot row. Then the zoom steps down to keep the banner clear of the cards.
- **11-inch iPad, landscape, with a timeout row: the banner covers the partner.**
  Even the smallest zoom leaves no room for it there (the same as before #241).

## iOS: other

- **Duo inner App Store screenshots** were last shot with build 4: the table shots
  show the old Leave icon and two exits when spectating. Re-shoot them with
  Device Hub's Open posture for the next release.
- **The Leave alert can show stale words for up to ~1.5 s** after the other human
  leaves while it is open (`LeaveAlertFlow`, `leaveCheck`).
- **Card sounds while voice runs on iOS** (owner report 2026-11-24, the tournament
  voice investigation): with voice's playAndRecord / voiceChat session active, table
  sounds play through it and seem quieter; tournament tables now get real calls, so
  this shows more. Options (pick after a device measurement): raise the sound gain
  while `VoiceChatManager.isActive`, activate the session only at the first call,
  or try `.videoChat` mode.

## Server

- **Tournament history: only the last 5 on a profile** (2026-11-25). The
  profile shows played / won / Cut for a buck wins and the last 5 results;
  a full history page (every tournament, its final standings, filters)
  would read the same `tournamentRecords` with paging. A record's
  standings are stored, but no screen shows a past tournament's whole
  table yet.
- **Lucky Buck in a period with no game of the scope** (2026-11-25): the
  Records page shows a period as "No games yet" (null) when the scope has
  no game there, so a cut in that period is not shown there (human scope
  with only filler-bot tournament tables). Rare; changing it means a
  non-null period with no game records, which both clients would read.

- **An entrant whose socket is rebuilt during a game's DRAWING stage is not
  rejoined (casual tables on iOS only now):** `restoreSession` (and sign-in) read the
  user's `activeGameId`, which `setActiveGame` writes only at seating for a lobby
  game (`gameHandlers.js`, after the draw; a tournament round writes it before its
  draw), so the restore of a casual entrant answers with no `activeGameId`. Since
  2026-11-26 `rejoinGame` accepts a human entrant before seating
  (`seatLifecycle.reconnectEntrant`: the new socket takes the entrant over and is
  seated connected), so a tournament table comes back, and so does a web tab: it
  keeps the game's id from `allPlayersReady` on (`ClientSession.noteTableGame`,
  sessionStorage `gameId`; before, it was written only at the deal, so a casual
  reload in the countdown or the draw had nothing to rejoin) and re-sends
  `rejoinGame` for it. An iOS app at a casual table still goes to the main room.
  Rest of the fix (iOS): when the database has no `activeGameId`, fall
  back to the in-memory `gameManager.findLiveActivity(username)` (which already
  counts draw-phase entrants) and answer with that game, or write `activeGameId`
  at the start of DRAWING. A jest case: restore an entrant's session mid-draw and
  expect `activeGameId`.
- **A reload in a lobby's start window says the lobby closed** (review of #427,
  2026-11-26; on main before it): a web reload in the `LOBBY_START_MS` window,
  about 1 s after the last Ready and before `allPlayersReady`, re-sends `joinLobby`
  for a lobby the start has already removed, and the tab shows "The lobby closed
  while you were offline" while its game starts without it (the seat is then an
  entrant that disconnected: auto-drawn, seated in grace). Fix idea: the server
  answers a `joinLobby` for a lobby that just started with that game (the
  entrant takeover, `rejoinGame`) instead of 'Lobby not found'.
- **Play again: no "Don't wait" for someone still on the results** (web review
  of PR E, finding 5; 2026-11-16). Their row now says "Still on the results"
  on both clients (`members[].onResults`, 2026-11-16), but in a lobby of 4 the
  others still wait for that person's Ready (voice runs through the results,
  so they can call them back; a lobby of more than 4 leaves them out at the
  next start, `playAgain.leftOnResults`). If that wait turns out to matter:
  the host's "Don't wait" for such a row, a leave that keeps the ready flags
  (leftLobby to them; their Return then goes to the main room), on both
  clients. Not done because they are present and connected.

## Web

- **Admin Players table, Safari:** a sliver of rows can still show above the sticky
  column header at some scroll positions in the owner's Safari, even with only the
  table scrolling (#247); it did not reproduce in WebKit or Chromium here. The
  leak-proof version draws the header row outside the scroll area, which needs
  extra wiring to keep the header cells tied to the table for screen readers.
