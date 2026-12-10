# Socket contract, snapshot v2, seq and the upgrade gate

Loads automatically when Claude reads a file under `contract/`; the full rules are `contract/README.md` and the removal plan is `contract/V1_REMOVALS.md`. Open this file before ANY change to an event or payload, from server, web or iOS.

## Socket contract

- Socket contract (`contract/`, dev/test only — production code never requires it; see `contract/README.md`): `contract/src` describes every event in both directions (payload JSON Schema, status, emittedFrom, clientReads, reserved keys); run `npm run contract:gen` after any `contract/src` or `layout.json` change (the `gen.js` header lists the outputs; never hand-edit them, `generated.test.js` fails when stale). Every emit recorded through `gameDriver.makeIo`/`makeSocket` is validated by the always-on contract guard (`server/testUtils/contractCheck.js` + `contractGuard.js`; escape hatches `contractGuard.skip(reason)` / `BAB_CONTRACT=0`). **The wire is additive-only** except for the removals in `contract/V1_REMOVALS.md`, done one PR at a time in its plan order; that file holds each removal's status. After the first removal `UPGRADE_GATE=off` is no longer a full rollback (the gated builds would meet the new wire), so the gate is permanent. Until a removal PR says otherwise, never rename/remove an event or change a field's type/meaning/order — `additiveOnly.test.js` holds the schema to the frozen `contract/v1-baseline.schema.json` and to one frozen baseline per iOS build that is not gated (`contract/baselines/`: the contract each build was cut from, plus the decode floor read from its Swift; a failure names the build), `legacyConstants.test.js` pins every cc865b4 constant, `wireCompat.test.js` pins the values of the touched builders

- Feature additions follow one shape: a clientHello cap (`$defs.clientCap*`) when shipped clients must not get it, optional keys only on existing payloads, new events listed per platform in `layout.json` or excluded from Swift with a reason (then `SocketEvents.swift` does not change), and the history in each event's `notes`. A feature's own fixtures (`contract/fixtures/pairings`, `cut`, `shoulder`) stay out of `fixtures/v2`, whose count the iOS `TableSnapshotDecodingTests` pins at 15.

- Android (`contract/README.md` "The Android app"): Kotlin is not generated, and only CI's `android` job catches a mismatch (never Jest or Vitest; a failure blocks the merge, and on main every deploy). A `SEQ_EVENTS` change (`src/s2c.js`) needs the same hand edit to the Kotlin `SocketEvents.SEQ_EVENTS` (exact equality, `ContractAlignmentTest`) and to `SocketService` `tableEvents` (no test checks it); a name in `SocketEvents.Client` / `Server` must not leave the schema. Other new events and fields need nothing

## iOS build baselines (release step)

- `contract/baselines/README.md`: every build from `MIN_IOS_BUILD` up is frozen (`ios-<version>-b<build>.schema.json` + `.decodes.json`, one README row each); the next build is the highest frozen + 1. **When an iOS build is uploaded (TestFlight or review), freeze it from the commit it was archived from: `npm run contract:baseline -- --build <n> [--commit <sha>]`** (refuses a commit whose project is another build), add its row to the README and commit both files. Never regenerate a frozen file; a schema baseline is hand-edited only in a V1_REMOVALS PR re-checked against that build, a decode floor never (`npm run contract:baseline -- --check` re-derives them from git). When `MIN_IOS_BUILD` passes a build, delete its two files (`additiveOnly.test.js` fails until then)

## Snapshot v2

- Snapshot v2: `server/game/snapshotV2.js` (its header: keys, the optional ones, Get Your Bid padding), `$defs.snapshotV2`; sent as `snapshot` on rejoinSuccess / restorePlayerState / actionRejected / the spectator full state and as the `requestSnapshot` reply; fixtures `contract/fixtures/v2` (`npm run contract:fixtures`); web parser `client/src/state/snapshotV2.js`. The web rejects `v` other than 2; iOS retries a snapshot that is undecodable, not v 2 or of an unknown stage twice, then shows "update the app" with Leave (`docs/ios-table-store.md`, "Snapshots the app cannot show"). Never drop or retype a snapshot key (`additiveOnly` holds every frozen build's decode floor); add new keys as optional (`obj(..., { optional })`, which the Swift generator makes Optional)
- (Spectator badge: `docs/claude/spectators.md`.)

## Get Your Bid

- Get Your Bid (`server/CLAUDE.md` "Get Your Bid", `contract/README.md` "Client capabilities"): cap `getYourBid` (`$defs.clientCapGetYourBid`; the web, and iOS from 1.2.7 (41): `iOSClient/CLAUDE.md` "iOS Get Your Bid"), c2s `createLobby.mode`, and optional keys only: `mode` on lobby events / list entries / allPlayersReady, `gyb` on gameStart, doneBidding, handComplete, gameEnd, lobbyReturn.lastGame and, beside the snapshot, on every snapshot carrier (`$defs.gybSnapshot`). `$defs.snapshotV2` is NOT changed (so the generated `TableSnapshot.swift` and `SocketEvents.swift` are byte-identical): a three-seat table pads its four-seat arrays and leaves `trickHistory` empty, and the carrier's `gyb` holds the real state. Never add a `gyb` key inside `$defs.snapshotV2` while iOS has no such table: that regenerates Swift. No new event, so `layout.json` is unchanged

## Scorecard

- Scorecard (`server/game/scorecard.js`, `$defs.scorecardHand`): rows ride `handComplete.scorecardRow`, snapshot v2 `scorecard` and `gameEnd.scorecard`; `gameStart` carries only the count `scorecardRows`, never the rows (avatarPayloads' 1500-byte budget). Snapshot `scorecard` is optional in the schema only for older fixtures and baselines: the server always sends it. `gameEnd.scorecard` is its own key: `handHistory` stays reserved

## Game history

- Game history and game notes: payloads in `contract/src` (`getGameHistory`, `getGameDetail`, `addGameNote`, `gameNotes`; history needs no cap, notes the cap `gameNotes`). iOS reads the history replies leniently in `State/GameHistory.swift`, not a `DECODE_SOURCES` file (`contract/baseline.js`), so no decode floor guards them. The dealt hands are not on the wire: every dealt card is played, so a seat's hand is its cards in the tricks

## Badges

- Badges: `badgesAwarded` and the profile replies' `badges` go only to a socket with the cap `badges`; never put unearned badges (the catalog) in any payload: they are a surprise

## seq

- `seq`: `game.eventSeq` +1 per room broadcast (`GameState.broadcast` stamps `{...data, seq}`) and +1 per deal (every gameStart of a deal carries the same value); private emits carry none, and neither do the three UNSEQUENCED room events, `spectatorsUpdated`, `bidClock` and `seatLeft` (schema `seq: false`, `GameState.emitUnsequenced`; the contract guard checks both rules; contract/README.md "Bid clock"). Consumer rules R1–R5 in `contract/README.md`; `server/testUtils/seqCheck.js` checks them per receiver in chaos and contract tests

## Upgrade gate

- Upgrade gate: `server/socket/upgradeGate.js` (its header is the spec; raising the floor: `docs/ios-releases.md`). Raising `MIN_IOS_BUILD` retires the baselines below it (iOS build baselines, above); the gate's `updateRequired` has `ios` / `android` variants (`additiveOnly` `S2C_SPLIT`).
