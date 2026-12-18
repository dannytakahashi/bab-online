# Game notifications (push), server side

The per-device Settings switch "Notify me when someone starts a game" (off by default; iPhone / iPad and Mac apps with the clientHello cap `newGamePush`; Android through FCM when its app ships; never the web). Wire: `contract/README.md`, Game notifications (push); `contract/src/c2s.js` `setPushDevice`, `contract/src/s2c.js` `pushDevice`.

## Code

- `server/socket/pushHandlers.js`: c2s `setPushDevice {platform, token, environment?, on}` (Joi in the handler, rate limit `setPushDevice` 10 / 60 s) -> s2c `pushDevice {on, refused?}` to the sender only. Signed-in sockets only. An Apple token must be hex and is stored lowercase; a missing Apple `environment` is `production`; android rows have none. `on: true` upserts by token (a token registered by another account moves to this one) with the socket's clientHello `caps`, `client` and `build` (else the User-Agent build); `on: false` deletes the row only if it is this account's and answers `{on: false}` either way. Refusals: 'Invalid device', 'Sign in first', 'Try again later' (no database, or a write failed).
- `server/push/devices.js`: the `pushDevices` collection `{username, platform, token, environment, build, client, caps, createdAt, updatedAt}`; `server/database.js` builds a unique `token` index and a `username` index. An account keeps its 10 most recently registered devices (`MAX_DEVICES_PER_USER`). It is backed up like every collection that is not live state.
- `server/push/newGamePush.js`: the trigger and the rules (its header is the spec). `mainRoomHandlers.createLobby` calls `lobbyCreated(io, lobby)` after its own emits (nothing on the wire changes). The decision runs on the next timer tick after createLobby's emits (`pacing().NEW_GAME_PUSH_DELAY_MS`, 0 in every profile), on a `safeTimeout` that is unref'd, so a lobby made private (web: only after creation), filled or started later has already been announced.
- `server/push/apns.js`: node `http2` + an ES256 provider JWT (`server/push/jwt.js`, cached 50 min); one HTTP/2 session per origin. `server/push/fcm.js`: an RS256 assertion for an OAuth2 access token (cached until a minute before expiry), then FCM HTTP v1 `messages:send` with global `fetch`. Both resolve `{ok, status, reason, remove}` and never throw.
- `server/push/config.js`: the environment (below), read per call; the senders are built once.

## The rules at send time

- Nothing is armed when `NEW_GAME_PUSH` is false / off / 0 / no / disabled, or when neither APNs nor FCM is configured; the switch is read again when the timer fires.
- The lobby must still be the same object in `gameManager.lobbies` (a left or started lobby is gone), not private (`lobbyPrivacy.isPrivate`), not full (members, bots included, fewer than `seatsOf(lobby)`: 4, or 3 for Get Your Bid), and its creator still in it. Never a lobby marked `isDemo` or a bot persona creator (the ambient demo game never comes from a lobby).
- Nothing is sent once a graceful shutdown has begun (`shutdown.isShuttingDown`, checked before and after the reads): lobbies are not handed off, so a notification then would point at a lobby the next process does not have.
- Recipients: every account with a device row except the creator and the lobby's members; skipped when online (a `currentUsers` entry whose socket is connected: a reconnect grace period does not count), when sent one within `pacing().NEW_GAME_PUSH_GAP_MS` (5 min, in memory: a deploy or restart forgets it), across a block in either direction (`users.blockedUsers` of either side), or when the account is gone or a tombstone. A Get Your Bid lobby goes only to device rows whose `caps` include `getYourBid`. The host, the members, the online players and those inside the gap are excluded in the device query itself (`devices.candidates`: `$nin`, only the fields a send needs). The lobby and the online / gap checks run again after the database reads, and the gap is taken in that same synchronous step.
- Each recipient's devices go through their platform's sender (ios / macos: APNs, android: FCM), at most `SEND_CONCURRENCY` (20) in flight; a platform without a sender is skipped and charges no gap. A token the service calls dead (APNs 410, 400 BadDeviceToken / DeviceTokenNotForTopic; FCM 404 whose details carry UNREGISTERED, 400 INVALID_ARGUMENT naming the token) is deleted; a bare FCM 404 NOT_FOUND keeps the row. APNs 403 ExpiredProviderToken / InvalidProviderToken re-signs the provider JWT only once it is 20 minutes old (Apple's TooManyProviderTokenUpdates limit); InvalidProviderToken logs one warning per JWT (a wrong key, key id or team). One info line per lobby that sends: counts and failure reasons, never a token.

## Accounts

- An account deletion deletes the rows (`accountDelete.eraseAccount`, the old name of an unfinished rename too), and so does an admin's Sign out everywhere (`adminHandlers` `signOutEverywhere`, `devices.removeAccount`: a device someone else signed in stops getting the account's notifications; the owner's apps register again at their next signed-in connect while the switch is on); an admin rename (`accountRename.renameEverywhere`) and a merge (`accountMerge.applyMerge`, after the sources are retired) move them. The privacy policy and `/delete-account` say so (`policyPages.test.js`).

## Environment (owner-set on Railway)

| Variable | Meaning |
| --- | --- |
| `NEW_GAME_PUSH` | `false` (or off / 0 / no / disabled) stops sending; devices are still stored and acked |
| `APNS_KEY` | the APNs auth key (.p8) PEM text; literal `\n` escapes or base64 of the PEM also work |
| `APNS_KEY_ID` | that key's id |
| `APNS_TEAM_ID` | default `9SYNY7K2HE` |
| `APNS_TOPIC` | default `com.bab-online.BABOnline` |
| `FCM_SERVICE_ACCOUNT` | the Firebase service account JSON, raw or base64 |

- A row's `environment` picks the APNs host: `sandbox` (Debug builds) `api.sandbox.push.apple.com`, else `api.push.apple.com`; one key serves both.
- The `apns-topic` is `APNS_TOPIC`, except a Debug Mac build (`platform: 'macos'`, `environment: 'sandbox'`): `<APNS_TOPIC>.dev`, its bundle id (`apns.topicFor`). That App ID needs Push Notifications enabled too for a Debug Mac to receive one; iOS Debug builds share the Release bundle id.
- At boot `newGamePush.logStatus` writes one info line "Game notifications" with whether sending is on and, per platform, configured or why not (missing variables, an unreadable key); never a key or a token.
- Test hooks, honored only when `NODE_ENV` is not production and the host is localhost / 127.0.0.1 (else ignored with a warning at boot): `PUSH_APNS_ORIGIN` (both APNs hosts; `http://` is h2c with prior knowledge), `PUSH_FCM_ORIGIN`, `PUSH_FCM_TOKEN_URL`.

## Tests

- `server/push/__tests__/newGamePush.test.js` (the rules through the real createLobby with fake senders and fake timers; one end-to-end run with the real APNs sender against a local h2c fake), `server/push/__tests__/senders.test.js` (APNs headers, JWT, payload, cleanup codes against an h2c fake; FCM OAuth and message against an HTTP fake; config parsing; keys generated at runtime), `server/socket/__tests__/pushHandlers.test.js`, `server/admin/__tests__/pushDevicesAccount.test.js`, contract.test (e).
