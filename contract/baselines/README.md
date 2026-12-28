# Frozen contract baselines, one per iOS build that can still connect

`contract/v1-baseline.schema.json` is the cc865b4 contract (iOS 1.0.0 and the
web client). It never covered anything added since (snapshot v2, `seatV2`,
`stateSnapshot`, ...), so a PR that dropped
`trickHistory` or nulled `watching` regenerated everything and went green,
while every iOS build since 1.2.0 decodes those keys non-optionally and would
fail every rejoin, restore, spectate and resync. Each uploaded build that
`MIN_IOS_BUILD` (`server/socket/upgradeGate.js`) does not gate therefore has
two files here, and `contract/__tests__/additiveOnly.test.js` holds today's
contract to every one of them; a failure names the build it would break:

- `ios-<version>-b<build>.schema.json`: the contract at the commit the build
  was archived from, built from that commit's `contract/src` (byte for byte
  that commit's `events.schema.json`, as `v1-baseline` was produced) and then
  hand-edited only for executed removals (below). The same additive rules as
  v1, applied recursively: no event, property, required key or variant may
  go; type, const, enum, bounds, `additionalProperties` and `$ref` stay; new
  ones are fine. `description` is documentation and may change.
- `ios-<version>-b<build>.decodes.json`: the decode floor, read from that
  commit's Swift (`contract/lib/swiftDecodes.js` parses
  `ServerEvent.decode` and every type it reaches: `WirePayloads.swift`,
  `WireDecoding.swift`, the generated `TableSnapshot.swift`, `Card.swift`
  and, from 1.2.7 (41), `State/Table/GetYourBid.swift` and, from 1.2.8
  (52), `State/Table/Scorecard.swift`, which an older build's floor never
  read: `SOURCES_FROM` in `contract/baseline.js`, which `additiveOnly.test.js`
  holds to every frozen floor's `sources`).
  For every event iOS decodes with JSONDecoder, each non-optional property
  must stay required and non-null in today's schema, and every property
  (optional ones too: `decodeIfPresent` throws on a wrong type) must keep a
  JSON type its Swift type decodes (`Int` integer only, a closed `Suit` /
  `Rank` enum no new values). For the table events this is the floor a
  schema hand edit cannot lower. It covers `ServerEvent.decode` only: the
  lobby, main room, auth, tournament, leaderboard, voice and safety handlers
  (`Networking/Handlers`) read `[String: Any]` by hand (`guard let ... as?`
  drops the event when a key is missing), and only the schema baselines
  hold those.

`contract/lib/decodeRules.js` holds the floors' two named exceptions, used by
the test and the release step alike:

- `DECODE_WAIVED`: mismatches that cannot reach iOS, with why (today:
  `stateSnapshot.requestId`, an echo of the asker's own String). It applies
  to every build that has the mismatch; the test fails a waiver no frozen
  build needs any more.
- `DECODE_RELIED`: properties a build decodes as optional but needs once a
  planned removal takes its fallback, held for the listed builds as if they
  were not optional (required, non-null). Empty since `MIN_IOS_BUILD` 41: its
  one entry, `positionUpdate.isBot` for 6, 7 and 8 (they read it first and
  the `bot:` prefix of `positionUpdate.sockets` only as the fallback, and
  V1_REMOVALS #14 drops `sockets`), went with those builds. Drop a build
  from an entry when it is retired.

| Build | Files | Archived from | Status |
| --- | --- | --- | --- |
| iOS 1.2.9 (58) | `ios-1.2.9-b58.*` | effc0862 (branch release/ios-1.2.9-b58, cut from main a4f211ad with only the version 1.2.9 (58) on top; carries the SFU voice code (#435) that the 1.2.8 review builds left out, not yet run on a device; frozen 2026-11-29 in its release PR; the `stateSnapshot.requestId` waiver holds) | uploaded 2026-11-29 (App Store Connect API key), TestFlight (internal) only; not submitted; the floor since `MIN_IOS_BUILD` 58 |
| iOS 1.2.9 (59) | `ios-1.2.9-b59.*` | 31ea1312 (branch release/ios-1.2.9-b59, cut from main e0323ab3 with only the version 1.2.9 (59) on top: 58 plus #485, Game History (`getGameHistory`, `getGameDetail` and their replies) and the sign-in after a force logout; frozen 2026-11-30 in its release PR; the `stateSnapshot.requestId` waiver holds) | uploaded 2026-11-30 (App Store Connect API key), TestFlight (internal); submitted for review 2026-11-30, replaced there by 60 |
| iOS 1.2.9 (60) | `ios-1.2.9-b60.*` | 23d1baa8 (branch release/ios-1.2.9-b60: 59 plus #488, page-sized iPad sheets and the mid-game scorecard, no wire change, and the version 60; frozen 2026-11-30 in its release PR; the `stateSnapshot.requestId` waiver holds) | uploaded 2026-11-30 (App Store Connect API key), on TestFlight (internal) and swapped into the 1.2.9 review for build 59; released 2026-11-30 (1.2.9 is live), the floor's App Store build |
| iOS 1.2.10 (61) | `ios-1.2.10-b61.*` | 83d6ba4e (branch release/ios-1.2.10-b61, cut from main 83fc162d plus #508's docs: the sign-in plaque (#507), no wire change, and the version 1.2.10 (61); frozen 2026-12-01 in its release PR; the `stateSnapshot.requestId` waiver's reason holds as for 60) | uploaded 2026-12-01 (App Store Connect API key), TestFlight (internal); submitted for review 2026-12-01 (release after approval), replaced there by 62 |
| iOS 1.2.10 (62) | `ios-1.2.10-b62.*` | 008bdda7 (branch release/ios-1.2.10-b62, cut from main 9988e093: 61 plus #512, the sign-in and the splash's hand centred on the open Duo, no wire change, and the version 62; frozen 2026-12-01 in its release PR; the `stateSnapshot.requestId` waiver's reason holds as for 60) | uploaded 2026-12-01 (App Store Connect API key), TestFlight (internal); swapped into the 1.2.10 review for build 61 the same day, replaced there by 63 |
| iOS 1.2.10 (63) | `ios-1.2.10-b63.*` | bed08cb2 (branch release/ios-1.2.10-b63, cut from main d5c6c1d7: 62 plus #514, the main room header's trophy in gold, no wire change, and the version 63; frozen 2026-12-01 in its release PR; the `stateSnapshot.requestId` waiver's reason holds as for 60) | uploaded 2026-12-01 (App Store Connect API key), TestFlight (internal); swapped into the 1.2.10 review for build 62 the same day |
| iOS 1.2.11 (64) | `ios-1.2.11-b64.*` | f955c13e (branch release/ios-1.2.11-b64, cut from main 22a96f44, 1.2.10 (63) as released, plus #520: Latin line heights for the score bar, presence banner and HSI badge, no wire change, and the version 1.2.11 (64); frozen 2026-12-02 in its release PR; archived from 9133206c, the same app source; the `stateSnapshot.requestId` waiver's reason holds as for 60) | uploaded 2026-12-02 (App Store Connect API key), TestFlight (internal); submitted for review as 1.2.11 the same day |
| iOS 1.2.11 (65) | `ios-1.2.11-b65.*` | 70a8e818 (branch release/ios-1.2.11-b65, cut from the 1.2.11 (64) release commit 9133206c plus #522: the lobby's voice line only with extras and Rotate partners without its caption, no wire change, and the version 65; frozen 2026-12-02; the `stateSnapshot.requestId` waiver's reason holds as for 60) | uploaded 2026-12-02 (App Store Connect API key), TestFlight (internal); swapped into the 1.2.11 review in place of 64 the same day |
| iOS 1.2.11 (66) | `ios-1.2.11-b66.*` | 843c9303 (branch release/ios-1.2.11-b66, cut from main after #527: no seat-row voice slot where the Duo's bar holds the mic, the voice panel's medium and large heights, no wire change, and the version 66; frozen 2026-12-03; the `stateSnapshot.requestId` waiver's reason holds as for 60) | uploaded 2026-12-03 (App Store Connect API key), TestFlight (internal); swapped into the 1.2.11 review in place of 65 the same day; released (1.2.11 is live by 2026-12-03) |
| iOS 1.2.12 (67) | `ios-1.2.12-b67.*` | 72d47cb7 (branch mac/pr5-appstore, cut from main f0d883f8 after the macOS PRs: the first Mac App Store build, the same contract and Swift for iOS and the Mac, no wire change; frozen 2026-12-03; the `stateSnapshot.requestId` waiver's reason holds as for 60) | the Mac App Store's first build (macOS, same app record), archived from a0cc5ee9 (72d47cb7 plus the PR's DEBUG probe, scripts, test and docs: the same Release app) and uploaded 2026-12-03; no iOS upload planned for 67 |
| iOS 1.2.12 (68) | `ios-1.2.12-b68.*` | 7dd1ed82 (branch release/mac-1.2.12-b68, cut from main e17caed0 after #539, the Mac-native pass: the same contract and Swift decodes as 67, no wire change; frozen 2026-12-04; the `stateSnapshot.requestId` waiver's reason holds as for 60) | the Mac App Store's second build (macOS only), for the 1.2.12 review in place of 67; no iOS upload planned for 68 |
| iOS 1.2.12 (69) | `ios-1.2.12-b69.*` | 3d5d0589 (branch release/mac-1.2.12-b69, cut from main 41385d5b after #541, the Mac's click wording: the same contract and Swift decodes as 68, no wire change; frozen 2026-12-04; the `stateSnapshot.requestId` waiver's reason holds as for 60) | the Mac App Store's third build (macOS only), for the 1.2.12 review in place of 68; no iOS upload planned for 69 |
| iOS 1.2.12 (70) | `ios-1.2.12-b70.*` | abfe9a4f (branch release/mac-1.2.12-b70, cut from main 2b84500d after #550: the Mac's one-click Join, native Admin reset-link sheet, keyboard play, toolbar scoreboard and Stats window, the same contract and Swift decodes as 69, no wire change; frozen 2026-12-04; the `stateSnapshot.requestId` waiver's reason holds as for 60) | the Mac App Store's fourth build (macOS only), for the 1.2.12 review in place of 69; no iOS upload planned for 70 |
| iOS 1.2.12 (71) | `ios-1.2.12-b71.*` | 5c478fc5 (branch release/mac-1.2.12-b71, cut from main 37a01941 after #552 and #553: the Mac's native Players window, the Life Raft badge's art, the same contract and Swift decodes as 70, no wire change; frozen 2026-12-04; the `stateSnapshot.requestId` waiver's reason holds as for 60) | the Mac App Store's fifth build (macOS only), for the 1.2.12 review in place of 70; no iOS upload planned for 71 |
| iOS 1.2.12 (72) | `ios-1.2.12-b72.*` | 7552fbf1 (branch release/mac-1.2.12-b72, cut from main 4aa4a017 after #545, #548, #554 and #556 to #561: the Mac-native audit's fixes (Game History pages, the inspector's one stream, the system List main room, the sign-in, attention requests, the window kept whole at a game's end, Show Chat, the voice popover), the same contract and Swift decodes as 71, no wire change; frozen 2026-12-04; the `stateSnapshot.requestId` waiver's reason holds as for 60) | the Mac App Store's sixth build (macOS only), a TestFlight build while 71 is in review; no iOS upload planned for 72 |
| iOS 1.2.12 (73) | `ios-1.2.12-b73.*` | 9e3105b9 (branch release/mac-1.2.12-b73, cut from main 467e8a22 after #562 and #563: the Mac's empty main room as a large, centred ContentUnavailableView, the same contract and Swift decodes as 72, no wire change; frozen 2026-12-04; the `stateSnapshot.requestId` waiver's reason holds as for 60) | the Mac App Store's seventh build (macOS only), a TestFlight build while 71 is in review; no iOS upload planned for 73 |
| iOS 1.2.12 (74) | `ios-1.2.12-b74.*` | e31d1e3f (branch testflight/mac-1.2.12-b74: main 467e8a22 merged with mac/lobby-native, mac/profile-native and mac/score-follows-felt before their PRs, a TestFlight preview; the same contract and Swift decodes as 73, no wire change; frozen 2026-12-04; the `stateSnapshot.requestId` waiver's reason holds as for 60) | the Mac App Store's eighth build (macOS only), TestFlight only while 71 is in review; no iOS upload planned for 74 |
| iOS 1.2.12 (75) | `ios-1.2.12-b75.*` | bd2a7b3f (branch release/mac-1.2.12-b75, cut from main 9925b07e after #566, #567, #568 and #569: the lobbies and another player's profile in native forms, the toolbar score centred over the felt with no title at the table, the Mac's trick review; the same contract and Swift decodes as 74, no wire change; frozen 2026-12-05; the `stateSnapshot.requestId` waiver's reason holds as for 60) | the Mac App Store's ninth build (macOS only), for the 1.2.12 review in place of 71 (owner 2026-12-05: pull 71, swap in 75); no iOS upload planned for 75 |
| iOS 1.2.12 (76) | `ios-1.2.12-b76.*` | 76695d09 (branch release/mac-1.2.12-b76, cut from main 3422766f after #571, #572, #573 and #574: the Swift 6 isolation warnings cleared, the Table for One badge, a single click opens the profile inspector, the toolbar's items and the empty room's suits stay put; the same contract and Swift decodes as 75, no wire change; frozen 2026-12-05; the `stateSnapshot.requestId` waiver's reason holds as for 60) | the Mac App Store's tenth build (macOS only), for the 1.2.12 review in place of 75 (owner 2026-12-05: keep swapping each verified build in); no iOS upload planned for 76 |
| iOS 1.2.12 (77) | `ios-1.2.12-b77.*` | da65af39 (branch release/ios-1.2.12-b77, cut from main 99e80cdb after #576; for iOS, 66 plus the Life Raft and Table for One badge art (#553, #572), the rest since 66 being Mac-only; the same contract and Swift decodes as 76, no wire change; frozen 2026-12-05; the `stateSnapshot.requestId` waiver's reason holds as for 60) | the first iOS build of 1.2.12, TestFlight (internal) only, no review planned; the Mac stays on 76 |
| iOS 1.2.12 (78) | `ios-1.2.12-b78.*` | 48f5c16d (branch release/1.2.12-b78, cut from main 2986184e after #590; iOS and the Mac from one commit; no wire change; frozen 2026-12-06; the `stateSnapshot.requestId` waiver's reason holds as for 60) | iOS 1.2.12 review and the Mac 1.2.12 review in place of 76 |
| iOS 1.2.12 (79) | `ios-1.2.12-b79.*` | bdb9e472 (branch release/1.2.12-b79, cut from main 833cf7af after #594; iOS and the Mac from one commit; no wire change; frozen 2026-12-07; the `stateSnapshot.requestId` waiver's reason holds as for 60) | iOS 1.2.12 review and the Mac 1.2.12 review, each in place of 78 |
| iOS 1.2.12 (80) | `ios-1.2.12-b80.*` | c2959f5b (branch release/1.2.12-b80, cut from main cecdfced; iOS and the Mac from one commit; frozen 2026-12-08; the `stateSnapshot.requestId` waiver's reason holds as for 60) | the Mac 1.2.12 review in place of 79; iOS TestFlight only, as 1.2.13 (80) |
| iOS 1.2.12 (81) | `ios-1.2.12-b81.*` | 52a20a75 (branch release/1.2.12-b81, cut from main 9401e335; frozen 2026-12-08; the `stateSnapshot.requestId` waiver's reason holds as for 60) | Mac TestFlight only; no iOS upload |
| iOS 1.2.13 (82) | `ios-1.2.13-b82.*` | fbd1b415 (branch release/1.2.13-b82, cut from main 54fb7a32; the `stateSnapshot.requestId` waiver's reason holds as for 60) | the Mac 1.2.13 review; no iOS upload |
| iOS 1.2.13 (83) | `ios-1.2.13-b83.*` | 87911a52 (branch release/1.2.13-b83, cut from main 3f1f48d1; the `stateSnapshot.requestId` waiver's reason holds as for 60) | never uploaded: App Store Connect refused 83 (Mac 1.2.13 (82) was already released); shipped as 1.2.14 (84) |
| iOS 1.2.14 (84) | `ios-1.2.14-b84.*` | a994ec21 (branch release/1.2.14-b84, cut from main f93f8b37; iOS and the Mac from one commit; the `stateSnapshot.requestId` waiver's reason holds as for 60) | the iOS and Mac 1.2.14 reviews |
| iOS 1.2.15 (85) | `ios-1.2.15-b85.*` | 8ab5a047 (branch release/1.2.15-b85, cut from main f140a304; iOS and the Mac from one commit; the `stateSnapshot.requestId` waiver's reason holds as for 60) | the iOS and Mac 1.2.15 reviews |
| iOS 1.2.15 (86) | `ios-1.2.15-b86.*` | 98f54b36 (branch release/1.2.15-b86, cut from main 612beefa; iOS and the Mac from one commit; the `stateSnapshot.requestId` waiver's reason holds as for 60) | the iOS and Mac 1.2.15 reviews in place of 85 |
| iOS 1.2.15 (87) | `ios-1.2.15-b87.*` | cf46f304 (branch release/1.2.15-b87, cut from main e7669375; iOS and the Mac from one commit; the `stateSnapshot.requestId` waiver's reason holds as for 60) | the iOS 1.2.15 review in place of 86 (the Mac review keeps 86) |
| iOS 1.2.15 (88) | `ios-1.2.15-b88.*` | c535524d (branch release/1.2.15-b88, cut from main baec432f; iOS and the Mac from one commit; the `stateSnapshot.requestId` waiver's reason holds as for 60) | the iOS 1.2.15 review in place of 87 (and the Mac review, in place of 86) |
| iOS 1.2.15 (89) | `ios-1.2.15-b89.*` | ee296c87 (branch release/1.2.15-b89, cut from main 8f933a3f; iOS and the Mac from one commit; the `stateSnapshot.requestId` waiver's reason holds as for 60) | the Mac 1.2.15 review in place of 88; iOS TestFlight only, as 1.2.16 (89) |
| iOS 1.2.15 (90) | `ios-1.2.15-b90.*` | f7aebe46 (branch release/1.2.15-b90, cut from main 0d98cb5e; iOS and the Mac from one commit; the `stateSnapshot.requestId` waiver's reason holds as for 60) | the Mac 1.2.15 review in place of 89; the iOS 1.2.16 review |
| iOS 1.2.15 (91) | `ios-1.2.15-b91.*` | 2c81faf3 (branch release/1.2.15-b91, cut from main 9ef9798e; iOS and the Mac from one commit; the `stateSnapshot.requestId` waiver's reason holds as for 60) | the Mac 1.2.15 and iOS 1.2.16 reviews in place of 90 |
| iOS 1.2.15 (92) | `ios-1.2.15-b92.*` | c905af80 (branch release/1.2.15-b92, cut from main f816cfb6; iOS and the Mac from one commit; the `stateSnapshot.requestId` waiver's reason holds as for 60) | the iOS 1.2.16 review in place of 91; the Mac TestFlight only |
| iOS 1.2.17 (93) | `ios-1.2.17-b93.*` | ce04935e (branch release/1.2.17-b93, cut from main 8ebeeafd; iOS and the Mac from one commit; the `stateSnapshot.requestId` waiver's reason holds as for 60) | the iOS and Mac 1.2.17 reviews |
| iOS 1.2.17 (94) | `ios-1.2.17-b94.*` | 2ca0a444 (branch release/1.2.17-b94, cut from main 65f6dbd9; iOS and the Mac from one commit; the `stateSnapshot.requestId` waiver's reason holds as for 60) | the iOS and Mac 1.2.17 reviews in place of 93 |
| iOS 1.2.17 (95) | `ios-1.2.17-b95.*` | a3440615 (branch release/1.2.17-b95, cut from main db922809; iOS and the Mac from one commit; the `stateSnapshot.requestId` waiver's reason holds as for 60) | the iOS and Mac 1.2.17 reviews in place of 94 |
| iOS 1.2.17 (96) | `ios-1.2.17-b96.*` | e9f08775 (branch release/1.2.17-b96, cut from main 2a9ec18a; iOS and the Mac from one commit; the `stateSnapshot.requestId` waiver's reason holds as for 60) | the iOS and Mac 1.2.17 reviews in place of 95 |
| iOS 1.2.17 (97) | `ios-1.2.17-b97.*` | 5da099de (branch release/1.2.17-b97, cut from main 922c2fcc; the `stateSnapshot.requestId` waiver's reason holds as for 60) | the iOS 1.2.18 review, uploaded as 1.2.18 (97) |
| iOS 1.2.17 (98) | `ios-1.2.17-b98.*` | fb64e994 (branch release/1.2.17-b98, cut from main acdd832b; the `stateSnapshot.requestId` waiver's reason holds as for 60) | Mac TestFlight only, uploaded as 1.2.18 (98) |
| iOS 1.2.18 (99) | `ios-1.2.18-b99.*` | 0c9260e4 (branch release/1.2.18-b99, cut from main 1019d603; the `stateSnapshot.requestId` waiver's reason holds as for 60) | the Mac 1.2.18 review |
| iOS 1.2.18 (100) | `ios-1.2.18-b100.*` | b9d9d390 (branch release/1.2.18-b100, cut from main 494c1839; the `stateSnapshot.requestId` waiver's reason holds as for 60) | the iOS 1.2.19 review, uploaded as 1.2.19 (100) |
| iOS 1.2.18 (101) | `ios-1.2.18-b101.*` | 06f33919 (branch release/1.2.18-b101, cut from main 91174f5a; the `stateSnapshot.requestId` waiver's reason holds as for 60) | the iOS 1.2.19 review, uploaded as 1.2.19 (101), in place of 100 |
| iOS 1.2.18 (102) | `ios-1.2.18-b102.*` | 761e82aa (branch release/1.2.18-b102, cut from main 9107bfb8; the `stateSnapshot.requestId` waiver's reason holds as for 60) | the iOS 1.2.19 review, uploaded as 1.2.19 (102), in place of 101 |
| iOS 1.2.19 (103) | `ios-1.2.19-b103.*` | dfc0874a (branch release/1.2.19-b103, cut from main 6d78cd0b; the `stateSnapshot.requestId` waiver's reason holds as for 60) | the Mac 1.2.19 review |
| iOS 1.2.19 (104) | `ios-1.2.19-b104.*` | 2c1b380c (branch release/1.2.19-b104, cut from main 7d2b99f1; the `stateSnapshot.requestId` waiver's reason holds as for 60) | iOS 1.2.20 (104) and the Mac 1.2.19 (104) |
| iOS 1.2.19 (105) | `ios-1.2.19-b105.*` | 585a1da8 (branch release/1.2.19-b105, cut from main 101b9a80; the `stateSnapshot.requestId` waiver's reason holds as for 60) | iOS 1.2.21 (105) |
| iOS 1.2.19 (106) | `ios-1.2.19-b106.*` | 8aa33b6b (branch release/1.2.19-b106, cut from main b1e7e0d9; the `stateSnapshot.requestId` waiver's reason holds as for 60) | iOS 1.2.21 (106) |
| iOS 1.2.19 (107) | `ios-1.2.19-b107.*` | 0fcc94a1 (branch release/1.2.19-b107, cut from main bd39be1b; the `stateSnapshot.requestId` waiver's reason holds as for 60) | iOS (107) and the Mac 1.2.19 (107) |
| iOS 1.2.19 (108) | `ios-1.2.19-b108.*` | d1c058d4 (branch release/1.2.19-b108, cut from main 2f783e83; the `stateSnapshot.requestId` waiver's reason holds as for 60) | iOS (108) and the Mac 1.2.19 (108) |
| iOS 1.2.19 (109) | `ios-1.2.19-b109.*` | 9bf76f5d (branch release/1.2.19-b109, cut from main 214b2c2d; the `stateSnapshot.requestId` waiver's reason holds as for 60) | iOS (109) and the Mac 1.2.19 (109) |
| iOS 1.2.19 (110) | `ios-1.2.19-b110.*` | 5ca7162d (branch release/1.2.19-b110, cut from main 7675a21d; the `stateSnapshot.requestId` waiver's reason holds as for 60) | iOS (110) |
| iOS 1.2.19 (111) | `ios-1.2.19-b111.*` | e4b50171 (branch release/1.2.19-b111, cut from main 898f0d4d; the `stateSnapshot.requestId` waiver's reason holds as for 60) | iOS (111), Mac (111) |
| iOS 1.2.19 (112) | `ios-1.2.19-b112.*` | 57f8ed6b (branch release/1.2.19-b112, cut from main 28ad653b; the `stateSnapshot.requestId` waiver's reason holds as for 60) | iOS (112), Mac (112) |
| iOS 1.2.19 (113) | `ios-1.2.19-b113.*` | 3d41173b (branch release/1.2.19-b113, cut from main 75e084fa; the `stateSnapshot.requestId` waiver's reason holds as for 60) | iOS (113), Mac (113) |
| iOS 1.2.19 (114) | `ios-1.2.19-b114.*` | b6a453fd (branch release/1.2.19-b114, cut from main bcf828d4; the `stateSnapshot.requestId` waiver's reason holds as for 60) | iOS (114), Mac (114) |
| iOS 1.2.19 (115) | `ios-1.2.19-b115.*` | c7103829 (branch release/1.2.19-b115, cut from main f469f763; the `stateSnapshot.requestId` waiver's reason holds as for 60) | iOS (115), Mac (115) |

Retired 2026-12-01 (PR "Upgrade gate: require iOS build 58 (1.2.9)", merged
once 1.2.9 (60) was live; owner decision 2026-11-30: everyone on 1.2.9 before
`VOICE_SFU=tournament` goes on): 1.2.7 (41, 42) and 1.2.8 (43 to 57).
`MIN_IOS_BUILD` 58 gates them, so they only get the update screen
(`server/socket/upgradeGate.js`). Their files and rows, with each build's
archive commit (41: 34014b99, 42: 2f61394a, 43: 751e40e1, 44: bae8f71a, 45:
ba335324, 46: 1a947d83, 47: a4fa0d27, 48: 12b75d51, 49: fb55650b, 50:
426563e2, 51: e43fb1ca, 52: 914e622a, 53: 6482616d, 54: 178178af, 55:
d7960ecd, 56: 00ff4765, 57: 815cddb4), are in git history at the commit before
the retirement.

Retired 2026-11-25 (PR "[after 1.2.7 is live] Upgrade gate: require iOS
build 41 (1.2.7)", merged once 1.2.7 was READY_FOR_SALE; owner decision
2026-11-25: hard-block the old versions): 1.2.0 (6), 1.2.1 (7, 8, 9), 1.2.2
(10 to 13), 1.2.3 (14 to 31), 1.2.4 (32 to 38), 1.2.5 (39) and 1.2.6 (40).
`MIN_IOS_BUILD` 41 gated them, so they only get the update message
(`server/socket/upgradeGate.js`). Their files and rows, with each build's
archive commit (build 6: 83a3f8f; build 40: 51463a5), are in git history
at the commit before the retirement; `npm run contract:baseline -- --check`
needs them only for frozen builds.

Never here: builds 3 to 5 (build 5 was replaced by 6 with the same source;
TestFlight builds 3, 29f3536, and 4, 0acc10a, were never frozen: the
removals of 2026-11-12/13 were re-checked against build 5, not them). What
they relied on beyond build 5 was held in prose only (V1_REMOVALS #14: the
`bot:` prefix of `positionUpdate.sockets`). `MIN_IOS_BUILD` 41 gated them
too, so that prose no longer holds anything back.

## Release step: freeze a build when it is uploaded

When a build is uploaded to App Store Connect (TestFlight or review), from
the commit it was archived from:

```bash
npm run contract:baseline -- --build 40                  # HEAD must be build 40 (CURRENT_PROJECT_VERSION)
npm run contract:baseline -- --build 40 --commit <sha>   # or the archive's commit
```

It refuses a commit whose project is another build, and a build already
frozen. It prints any mismatch today's contract already has with the new
build (fix those first), and apart from them the ones `DECODE_WAIVED`
covers (check each reason holds for the new build). Add the row above, run
`npx jest contract/__tests__/additiveOnly.test.js`, and commit both files.

`npm run contract:baseline -- --check` (needs git history, so not in CI)
re-derives every frozen build from its commit: each decode floor must match
exactly, and it lists where each schema baseline was hand-edited.

## Editing a baseline: only for an executed removal

Never regenerate a frozen file. A schema baseline is hand-edited only in the
PR that executes a `contract/V1_REMOVALS.md` entry, as `v1-baseline` is
(V1_REMOVALS "How to execute one removal"), and only for the builds the
entry was re-checked against (it names what each build reads, file:line at
the build's source; build 6's source is 92d0c75). A decode floor is never
edited: if a removal touches anything a floor holds, it waits until
`MIN_IOS_BUILD` gates that build.

Hand edits made at freeze time (2026-11-15; history: builds 6 to 8 are
retired), identical for 6, 7 and 8 (the
removals merged 2026-11-13 23:11-23:57, after all three were cut, each
re-checked for build 5 = build 6's source and for 1.2.1's additions in
V1_REMOVALS "What iOS 1.2.0 unblocks"):

- #1 phase B: `s2c.error`
- #3: `s2c.lobbyJoined`, `s2c.roomFull`, `s2c.activeTournamentFound`
- #6: `s2c.gameStart|seat.players`
- #7: `s2c.playerAssigned`
- #9: the v1 table keys of `rejoinSuccess` (both variants),
  `restorePlayerState` (`isLazy` too: decoded, never read) and
  `spectatorJoined|fullState`
- #14: `playerDrew.socketId`, `positionUpdate.usernames[].socketId`,
  `$defs.playerInfoV1.socketId`
- #19 A-D, F: `$defs.pic` integer | null, `customProfilePic` null in
  `$defs.profile` and `$defs.playerSearchRow`

## Retiring a build

Once `MIN_IOS_BUILD` rises above a build (owner decision: when the build that
becomes the floor is live; docs/ios-releases.md), that build only
gets the update message, so delete its two files in the same PR (or right
after), drop its row and take it out of `DECODE_RELIED` (decodeRules.js).
`additiveOnly.test.js` fails while a gated build still has a baseline ("a
build MIN_IOS_BUILD gates is retired"), and while no build at or above
`MIN_IOS_BUILD` is frozen ("the floor build is frozen": freeze the floor
first, at its upload). Tests that read a named build's baseline must read
the frozen set instead (`restoreWire.test.js` and `cutForABuck.test.js` take
the oldest frozen build / every frozen build). A build no one can install (rejected
before TestFlight, expired) is retired the same way; a TestFlight build stays
installable for testers, so retiring one early is an owner decision. What
only the retired builds read can then go through V1_REMOVALS.
