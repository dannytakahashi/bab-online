# The widget (Home Screen, Lock Screen, Mac desktop), server side

Never auto-loaded: open it for `POST /api/widget/games`, the `widgetDevices` collection or the widget nudge. The apps' widget extension asks for the open lobbies and the games in progress over plain HTTP; a silent push tells it when to ask again.

## The request

- `server/routes/widget.js` (its header is the spec): `POST /api/widget/games`, `Authorization: Bearer <the device's saved session token>`, JSON `{username, push?: {token, platform, environment?}}`. Answers 200, or `{error}`: 400 `badRequest`, 401 `signedOut`, 429 `slowDown` (with `Retry-After`), 503 `unavailable`; always `Cache-Control: no-store`. Mounted in `server/index.js` before the static files.
- It is not part of the socket contract (no event, no schema): the shape is the shared fixture `contract/widget/games-v1.json`, which the server's test produces from real lobbies and games and the app's test decodes. Additive only: shipped widgets ignore keys they do not know, and never lose one they do.
- One 401 for every way to be signed out (an unknown name, a wrong, revoked or expired token, a merged, renamed or deleted account, no header), so it tells nobody whether an account exists. A database that fails is 503, never 401: on a 401 the widget drops its list.
- It NEVER writes the user document. The session is only checked (`sessionTokens.hasLiveSession`), so a widget neither extends, migrates nor rotates it: an account that only a widget asks for is signed out after 90 days like any other.
- The body is checked by Joi without conversion before any database read, so no query operator reaches Mongo. The token, the header and the body are never logged.
- Limits are `rateLimiter.buckets` `widgetIp` (every request, before the body is read), `widgetFailedIp` (401s only, much tighter, checked before the database) and `widgetAccount` (only after the session checked out, so nobody else can use up a player's). A full `widgetFailedIp` map lets new addresses through (`openWhenFull`), so one IPv6 /48 cannot lock every other widget out. Every widget of every device asks for itself and a nudge wakes them all at once, so a home behind one address needs `widgetIp` wide.

## The lists

- `server/game/widgetList.js` `build(username)`, from the main room's own lists (`getAllLobbies({wide, gyb})`, `getInProgressGames(username, {gyb})`, `getAllTournaments`), so a private lobby and its game are in neither and the ambient demo game is only for `AMBIENT_CHAT_USERS`. Get Your Bid is always listed (no cap to ask about).
- `lobbies`: oldest first; `seats` 4 or 3, `capacity` up to 8, `mode: 'gyb'` only for Get Your Bid, `members` with bots as "🤖 name".
- `games`: `hand` is `currentHand`, the hand's size, which the main room's row shows as "Hand N"; `watching` counts people; `sides` are seats 1 and 3, then 2 and 4, or for Get Your Bid one per seat. A tournament's tables are not listed (the tournament is).
- `tournaments`: `phase` as the main room gets it (`round_active` during Cut for a buck, with `cut: true`); a finished one in its results window is left out.

## The nudge

- `server/push/widgetPush.js` (its header is the spec): `gameLifecycle.emitLobbiesUpdated` calls `listsChanged()` first. It compares `widgetList.signature()` (lobby ids and member counts, listed games but the demo, tournaments' phase, round and cut; never scores, watchers or names) with the last one sent and arms one round: `pacing().WIDGET_PUSH_COALESCE_MS` (3 s) later, at most one per `WIDGET_PUSH_GAP_MS` (2 min), the last state always sent. A list back to the last one sent goes only to the widgets that are behind (usually none): those that read the lists in between (`listsRead`, called by the route when it answers a request with a push address) and those the last send did not reach.
- `firstClient()` (`server/socket/index.js`, the process's first socket connection) sends one round: lobbies do not outlive a process and the widgets still show the last one's. Not at the boot itself: during a deploy both processes run, and a widget woken then may read the old one.
- The hook never throws, emits or awaits, and the socket wire is the same with it on or off.
- A round goes to every `widgetDevices` row through the game notifications' APNs sender (`apns.js` kind `widgets`): `apns-push-type: widgets`, `apns-topic: <bundle id>.push-type.widgets` (a Debug Mac's bundle id ends in `.dev`, `topicFor`), priority 5, collapse id `widget`, body `{"aps":{"content-changed":true}}`. Never a name or any content. A dead token's row is deleted. A send that failed for now (no answer, 429, 5xx) is tried again after the gap, for that widget only, at most `MAX_RETRIES` (5) times in a row until the lists change; a round whose rows could not be read is tried again after the gap. One info line "Widget update sent" per round: counts and failure reasons.
- Off with `WIDGET_PUSH` false / off / 0 / no / disabled, without `APNS_KEY` / `APNS_KEY_ID` (`docs/claude/server-push.md`, Environment), and once a shutdown has begun. `NEW_GAME_PUSH` does not touch it. The boot line "Widget updates" says which. Widgets still get their lists with it off, on their own schedule.

## The push addresses

- `server/push/widgetDevices.js`: `widgetDevices` `{username, platform, token, environment, createdAt, updatedAt}`; unique `token`, a `username` index and a TTL of 14 days on `updatedAt` (`server/database.js`). Only iOS / iPadOS 26 and macOS 26 widgets have a token.
- Written only by the request above, and only when the token is new, was another account's, changed platform or environment, or was not refreshed for a day. The session is checked again after a write, so a sign-out everywhere that ran meanwhile is not undone. An account keeps its 10 most recently refreshed rows. There is no unregister call: a removed or signed-out widget stops asking and its row expires.
- An account deletion and Sign out everywhere delete the rows (a deletion again once the user document is replaced, for a request that landed meanwhile); an admin rename and a merge move them without touching `updatedAt`. The privacy policy, `/support` and `/delete-account` say so (`policyPages.test.js` holds the 14 days to `TTL_SEC`).

## Tests

- `server/__tests__/widgetRoute.test.js` (the route over real HTTP: the fixture from real handlers, private and demo games, every 401, no write to the account, malformed bodies, the limits, the push address), `server/push/__tests__/widgetPush.test.js` (what counts as a change, coalescing, the gap, widgets that are behind, retries, the first client, off switches, shutdown, the unchanged wire, a run against the h2c fake), `server/push/__tests__/senders.test.js` (headers and body), `server/admin/__tests__/pushDevicesAccount.test.js` and `adminPanel.test.js` (the account's lifecycle), `database.test.js` (indexes).
