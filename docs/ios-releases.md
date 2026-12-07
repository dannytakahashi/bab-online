# iOS releases

How a build goes to TestFlight and the App Store (iPhone, iPad and, from 1.2.12 (67), the Mac: one app record, universal purchase), the update gates, the privacy manifest, and what each build carried. Android: `androidClient/RELEASE.md`.

## Checklist

1. Raise the version and build number ("Version and build number").
2. Add the build to the history at the end of this file.
3. Archive and upload ("Archive and upload").
4. Freeze the contract baseline ("Contract baseline").
5. Run the TestFlight checks, then submit.
6. Once it is live: raise `MIN_IOS_BUILD` only if older builds must update ("Update gates").

## Version and build number

- Bump `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` (the build number, +1 for every upload, even of the same version) in the BABOnline target's Debug and Release configurations (Xcode: target > General > Identity, or `project.pbxproj`); the test targets are kept in step.
- Never put literal versions in `Info.plist`: it reads `$(MARKETING_VERSION)` / `$(CURRENT_PROJECT_VERSION)`.
- `ReleaseMetadataTests` fails if the plist goes back to a literal "1.0" or the build number drops below 67 (`minimumBuild`), and checks that the history below names the current build.

## Archive and upload

- Xcode > scheme BABOnline > Any iOS Device (arm64) > Product > Archive (Release, automatic signing, team 9SYNY7K2HE), then Organizer > Distribute App > App Store Connect.
- Check first without signing: `xcodebuild -project iOSClient/BABOnline.xcodeproj -scheme BABOnline -configuration Release -destination 'generic/platform=iOS' -derivedDataPath /tmp/bab-dd -archivePath /tmp/BABOnline.xcarchive CODE_SIGNING_ALLOWED=NO archive`, then `/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "/tmp/BABOnline.xcarchive/Products/Applications/BAB Online.app/Info.plist"` (and `CFBundleVersion`).
- Expected noise: the AppIntents "Metadata extraction skipped" note at build and the missing WebRTC dSYM warning at upload.
- Without Xcode's window (from build 18, uploaded this way): `xcodebuild ... -archivePath <archive> -allowProvisioningUpdates archive`, then `xcodebuild -exportArchive -archivePath <archive> -exportOptionsPlist <plist> -exportPath <dir> -allowProvisioningUpdates` with ExportOptions `method` app-store-connect, `destination` upload, `teamID` 9SYNY7K2HE, `signingStyle` automatic and `manageAppVersionAndBuildNumber` false (required: xcodebuild and Organizer both default it to on); it signs with the keychain's Apple Distribution identity and uploads with the account signed in to Xcode (with it off, a build number App Store Connect already has is refused: "The bundle version must be higher").
- Set it off in Organizer too (Distribute App > options: untick "Manage Version and Build Number"): left on, an archive whose number is taken is silently renumbered and uploaded, which is how build 16's archive went up as "17".

### The Mac

- One version and build number for both: the project's one `MARKETING_VERSION` / `CURRENT_PROJECT_VERSION` serves iOS and the Mac, and the server's update gate reads the Mac's build from the same User-Agent, so a number is never reused for different code. A build may go to one platform only: 67 to 76 are the Mac's alone (iOS stayed on 66) and 77 is iOS's alone (the Mac stayed on 76); 78 goes to both from the same archive commit. App Store Connect keeps a separate version and build train per platform (`platform` MAC_OS) on the one app record (id 6759510890, bundle id `com.bab-online.BABOnline`, registered UNIVERSAL), so a Mac build may share an iOS build's number.
- Archive: `xcodebuild -project iOSClient/BABOnline.xcodeproj -scheme BABOnline -configuration Release -destination 'generic/platform=macOS' -archivePath <archive> -allowProvisioningUpdates archive`. The Release Mac signature carries the sandbox and its keys (app-sandbox, network.client, network.server for WebRTC, device.audio-input, files.user-selected.read-only), the hardened runtime and Associated Domains (`webcredentials:babonline.io`); check it with `codesign -d --entitlements :- "<archive>/Products/Applications/BAB Online.app"`. Associated Domains needs a provisioning profile, so the archive needs Xcode signed in to the team, or else `CODE_SIGNING_ALLOWED=NO` and an ad-hoc signature with those entitlements and the hardened runtime before the export re-signs it (`codesign -f -s - "<app>/Contents/Frameworks/WebRTC.framework"`, then `codesign -f -s - -o runtime --entitlements iOSClient/scripts/mac-appstore.entitlements "<app>"`; that file holds the Release entitlements above and `ReleaseMetadataTests` keeps it equal to them).
- Export and upload as for iOS (ExportOptions `method` app-store-connect, `destination` upload, `manageAppVersionAndBuildNumber` false): the export makes a `.pkg` signed with the "3rd Party Mac Developer Installer" (Mac Installer Distribution) identity. It needs a Mac App Store provisioning profile for the bundle id ("BAB Online Mac App Store", Apple Distribution certificate); the App Store Connect API key cannot create one (nor register a Mac or add the macOS platform), so the account holder makes it once in Certificates, Identifiers & Profiles, and the export then names it (`signingStyle` manual, `provisioningProfiles` {`com.bab-online.BABOnline`: "BAB Online Mac App Store"}, `signingCertificate` "Apple Distribution", `installerSigningCertificate` "3rd Party Mac Developer Installer").
- Before the first Mac upload: App Store Connect > the app > Add Platform > macOS (done once; the category, age rating, pricing and privacy answers are the app's).
- Screenshots: `iOSClient/scripts/mac-screenshots.sh <Debug "BAB Online.app"> <outdir>` renders the fixtures' windows (1280 x 800 by default, toolbar and table) on 2880 x 1800 canvases (an App Store Mac size) as JPEG (App Store Connect refuses an alpha channel), with no cursor or Screen Recording.
- Once the native Mac app is live: Pricing and Availability > turn off "iPhone and iPad Apps on Apple Silicon Macs", so the Mac App Store offers only the native app.

### Export compliance

- `ITSAppUsesNonExemptEncryption = NO` in `Info.plist` (HTTPS and WebRTC's standard DTLS/SRTP only), so App Store Connect does not ask on each upload.
- Revisit it if the app ever adds its own cryptography.

## Contract baseline

- On every upload, TestFlight or review: from the commit the archive was made from, `npm run contract:baseline -- --build <n>` (or `-- --build <n> --commit <sha>`) freezes what that build relies on in `contract/baselines/` (the contract it was cut from and what its Swift decodes); commit both files and add the build's row to `contract/baselines/README.md`, which also says when a baseline may be edited and how it is retired once `MIN_IOS_BUILD` gates the build.
- Builds 6 to 57 were frozen and are retired (`MIN_IOS_BUILD` 58 gates them); 1.2.9 (58), (59), (60) and 1.2.10 (61), (62), (63) and 1.2.11 (64), (65) and (66) and 1.2.12 (67), (68), (69), (70), (71), (72), (73), (74), (75), (76), (77), (78) and (79) are frozen from their release branches' commits, which they are archived from; `contract/__tests__/additiveOnly.test.js` fails a change that would break any of them and names the build.

## TestFlight checks before submitting

- Stay signed in across a force-quit and relaunch (Keychain token restore)
- The microphone prompt and voice on rejoining a game
- One hand against staging for the pacing feel-check in server/CLAUDE.md, Pacing (bot cards 0.3-0.75 s apart, trick view 1.1 s, bot lead 0.6 s after the collect, next hand 1.0 s after the last trick, teams overlay readable)

## Update gates

### iOS

- The server (`server/socket/upgradeGate.js`) reads the build number from the handshake User-Agent (`BAB%20Online/<CFBundleVersion> ...`) and answers only builds below `MIN_IOS_BUILD` (58: 1.0.0 (1), 1.1.0 (2) and 1.2.0 (3) to 1.2.8 (57); raised from 3 to 41 once 1.2.7 was live, owner decision 2026-11-25, and to 58 once 1.2.9 (60) was live, owner decision 2026-11-30: everyone on 1.2.9 before `VOICE_SFU=tournament` goes on) with an update message ("Update required. Please update BAB Online in the App Store. You'll stay signed in." under the sign-in fields and as the main room's only chat line; builds 3 to 40 also as a toast over any screen, 41 to 57 as their full-screen update screen with an App Store button); build 58 and later are current (`upgradeGate.test.js` pins the 57/58 boundary).
- Raise `MIN_IOS_BUILD` only once the build that becomes the floor is live in the App Store (the `iOS app connected {build}` log line counts sockets per build), and re-check the gate's payloads against what the newly gated build reads (the upgradeGate.js header).

### Android

The same file (owner 2026-12-01).

- An Android app whose User-Agent `BABOnlineAndroid/<versionName> (build <versionCode>)` carries a versionCode below `MIN_ANDROID_BUILD` (0: nothing is gated) gets the same treatment, with Google Play's link and text.
- The env `BAB_MIN_ANDROID_BUILD` raises it without a deploy; it must be a whole number at most 100 above the constant (a higher or malformed value is ignored with a warning at startup, so a typo gates nobody), so raise the constant now and then.
- `UPGRADE_GATE=off` turns both gates off.
- Raise it only once the build that becomes the floor is live in Google Play (`Android app connected {build, version}` counts sockets), and never before the app shows `updateRequired` on every screen; every upload needs a higher versionCode, and the User-Agent must not change.

## Privacy manifest

- `iOSClient/BABOnline/PrivacyInfo.xcprivacy` (bundled at the app root by the synchronized folder).
- No tracking; collected data: User ID (the username, sign-in/sign-up/restoreSession), Other User Content (chat messages, report reasons and the reported message), Gameplay Content (bids, plays, game records), and from 1.2.2 (10) Crash Data and Other Diagnostic Data (`clientError` reports) and Photos or Videos (a profile picture the player uploads; SwiftUI PhotosPicker runs out of process, so the app never reads the photo library), all linked to the user, App Functionality only.
- Deploy survival (`LIVE_PERSIST`, docs/claude/server-infra.md Live game persistence) saves a game's or tournament's state and chat in MongoDB while it is in progress (deleted when it ends, at most a day later): data the manifest already declares (Other User Content, Gameplay Content), so neither the manifest nor the App Privacy answers change; the privacy policy says so under "Games in progress".
- Voice at tables and in game lobbies is peer to peer; the game server relays signaling only.
- Voice in a tournament's lobby may instead go through Cloudflare's SFU (`VOICE_SFU=tournament`, off by default; docs/claude/voice.md "SFU voice (server)"): Cloudflare receives the audio and forwards it live (encrypted on each leg, not end to end), and neither our server nor Cloudflare records it for us, so under Apple's definition (data kept longer than it takes to service the request in real time) it is still not collected Audio Data and the manifest and the App Privacy answers stay as they are; the privacy policy says who handles it under "Chat and Voice".
- The web client also gets short-lived Cloudflare Realtime TURN credentials from the server (`getVoiceIceServers`), so when a direct path fails its audio goes through Cloudflare's TURN relay, still as encrypted SRTP that nobody stores; iOS 1.1.0 is STUN only; iOS 1.2.0 fetches the same TURN credentials before each voice start (contract/V1_REMOVALS.md "iOS TURN").
- For 1.2.2 (10) the App Privacy answers in App Store Connect must add Crash Data, Other Diagnostic Data and Photos or Videos (linked, App Functionality, no tracking) before it is submitted.
- One required-reason API in release code: `UserDefaults` (`NSPrivacyAccessedAPICategoryUserDefaults`, reason `CA92.1`: the app's own settings, read and written only by the app; today the Stats sheet's Humans / Bots / All choice `statsScope`, `State/LeaderboardState.swift`, and the table sounds' "soundEnabled" / "soundVolume" (next build; `ReleaseMetadataTests.testPrivacyManifestIsBundled` checks the entry); declared 2026-11-15, ships with the next iOS build: builds 8 and 9 already read `statsScope` without it, so watch for an ITMS-91053 notice on them) plus the `#if DEBUG` fixture mode and the Debug-only `-serverURL http://localhost:<port>` override (`Networking/ServerConfig.swift`).
- Any new required-reason API (file timestamps, disk space, system boot time, active keyboards) needs its entry before upload; WebRTC.framework and Starscream ship their own manifests.
- Update the manifest, and the App Privacy answers in App Store Connect, when the app starts sending new data or calls a required-reason API (UserDefaults, file timestamps, system boot time, disk space, active keyboards), including through a new package; Xcode's Organizer > Generate Privacy Report on the archive shows the combined result.

## Usage strings

- `NSMicrophoneUsageDescription` (voice chat).
- `NSCameraUsageDescription` stays although the app never opens the camera: WebRTC.framework links `AVCaptureDevice`, and App Store Connect rejects an upload whose binary references camera APIs without the string.
- No background modes; the only entitlement is `webcredentials:babonline.io` (served by `/.well-known/apple-app-site-association`).
- The ATS exception (`NSAllowsLocalNetworking`, `localhost`) only affects simulator builds, which talk to `localhost:3000`.

## History

Newest first. "Still 1.2.x" means the version did not change.

### 1.2.12

- **1.2.12 (79)**: archived from release/1.2.12-b79 (bdb9e472, main 833cf7af): for the iOS 1.2.12 review and the Mac 1.2.12 review, each in place of 78. Both, since 78: the privacy manifest declares the system boot time API (35F9.1) (#592). iOS: on the open Duo and on the iPad at the accessibility sizes the game lobby's Ready and the chat field sit above the chat keyboard (iOS 18 and later; iOS 17 keeps the system's scroll), and at the accessibility sizes the wide tournament lobby scrolls its header's details with the players, so the list keeps its room with the keyboard up (#594); tests only: #593; no wire change
- **1.2.12 (78)**: the first build of 1.2.12 for both platforms, archived from release/1.2.12-b78 (48f5c16d, main 2986184e): for the iOS 1.2.12 review (the first iOS 1.2.12 version) and the Mac 1.2.12 review in place of 76. iOS, since 77: a tap on the table puts the chat keyboard away (#585); only the host sees the Rotate partners switch, the others the line "Partners rotate each game." while it is on (#588); profiles open at once from a cache and prefetch, and the Account page no longer dims its numbers while it refreshes (#589); on the iPad and the open Duo the lobbies' Ready sits above the chat keyboard, and a refused Ready shows Ready again (#590); the sign-up note without the zero-tolerance line (#581). Mac, since 76: the admin sheets as native sheets (#579), Choose Photo works and the native avatar picker (#583), the chat field no longer slides (#584), the trays and Game History row arrows (#586), a spectator's chat bubble above the eye (#587), plus #581, #588, #589 and the refused Ready; no wire change
- **1.2.12 (77)**: the first iOS build of 1.2.12, to TestFlight (internal) only, archived from release/ios-1.2.12-b77 (da65af39, main 99e80cdb): 66 plus the Life Raft (#553) and Table for One (#572) badge art in the profile's Badges section and the badge toast, where 66 leaves the art slot empty (the server awards both to every build); everything else merged since 66 (#528 to #576) is Mac-only, test-only or server-side, so the iPhone, iPad and Duo are otherwise unchanged; not uploaded for the Mac (it stays on 76); no wire change
- **1.2.12 (76)**: the Mac App Store's tenth build, for the 1.2.12 review in place of 75 (owner 2026-12-05: keep swapping each verified build in), archived from release/mac-1.2.12-b76 (76695d09, main 3422766f): a single click on a player opens the profile inspector (#573), the game toolbar's items keep their places from the draw into the game and the empty main room's suits appear in place instead of growing from the corner (#574), the Table for One badge's art (#572), the Swift 6 isolation warnings cleared (#571); iOS unchanged, so no iOS upload is planned for 76; no wire change
- **1.2.12 (75)**: the Mac App Store's ninth build, for the 1.2.12 review in place of 71 (owner 2026-12-05: pull 71 from review, swap in 75), archived from release/mac-1.2.12-b75 (bd2a7b3f, main 9925b07e): the game and tournament lobbies in native forms with the voice popover on the toolbar mic (#566), another player's profile as a native inspector or popover (#567), the toolbar score centred over the felt with no window title at the table, its tooltip kept on the score and Escape closing the scorecard from the chat field (#568), hovering a won-trick icon (or Game > Review Won Tricks, ⌘T) shows that trick's four cards in a popover, for your own team's tricks (every pile for a spectator) (#569); iOS unchanged, so no iOS upload is planned for 75; no wire change
- **1.2.12 (74)**: the Mac App Store's eighth build, a TestFlight preview while 71 is in review, archived from testflight/mac-1.2.12-b74 (e31d1e3f: 73's main with three branches merged ahead of their PRs): the game and tournament lobbies in native forms with the voice popover on the toolbar mic (mac/lobby-native), another player's profile as a native inspector in the Players, Admin and Stats windows and a popover elsewhere (mac/profile-native), the toolbar score centred over the table when the inspector opens (mac/score-follows-felt); iOS unchanged, so no iOS upload is planned for 74; no wire change
- **1.2.12 (73)**: the Mac App Store's seventh build, to TestFlight while 71 is in review: 72 plus the empty main room as a large, centred ContentUnavailableView with the suits at 56 pt, "No Games" and a New Game… menu (#563); iOS unchanged, so no iOS upload is planned for 73; no wire change
- **1.2.12 (72)**: the Mac App Store's sixth build, to TestFlight while 71 is in review: the Mac-native audit's fixes (Game History as a native Table and pages #545 #559, the inspector as one chat and log stream #548, the main room's game list as a system List #554, a Mac sign-in #556, attention whenever the game needs me #557, the window kept whole when a game ends #558, one Show Chat command and Exit Game… #560, the voice panel as a popover from my mic #561); iOS unchanged, so no iOS upload is planned for 72; no wire change
- **1.2.12 (71)**: the Mac App Store's fifth build, for the 1.2.12 review in place of 70: the Players window as a native Mac table (#552) and the Life Raft badge's art (#553); iOS unchanged, so no iOS upload is planned for 71; no wire change
- **1.2.12 (70)**: the Mac App Store's fourth build, for the 1.2.12 review in place of 69: a main-room card's Join acts on one click (#543), the Admin window's reset link in a native sheet with names in full in its tables (#544), the table played by keyboard alone (#546), the toolbar's score as an aligned scoreboard with the scorecard as a popover (#547), a native Stats window with Leaderboard and Records tables (#549); iOS unchanged, so no iOS upload is planned for 70; no wire change; submitted 2026-12-04, then replaced in that review by 71
- **1.2.12 (69)**: the Mac App Store's third build, for the 1.2.12 review in place of 68: the Mac says click, never tap, in every instruction it shows or speaks (#541: the draw and cut prompts, back in the lobby, the tutorial row, the family lobby's voice line, the voice panel tip "press and hold", the mic hints naming System Settings > Privacy & Security > Microphone); iOS strings unchanged, so no iOS upload is planned for 69; no wire change; submitted in 68's place 2026-12-04, then replaced in that review by 70
- **1.2.12 (68)**: the Mac App Store's second build, for the 1.2.12 review in place of 67: the Mac-native pass (#539: Settings > Account as a grouped form with system controls, text fields without a second box, no double bezel on buttons that draw their own face, Game History in its own window, the Admin window's Players, Reports, Admins and Audit as sortable tables with the filter in the toolbar); iOS draws the same as 66 and 67, so no iOS upload is planned for 68; no wire change; submitted in 67's place 2026-12-04, then replaced in that review by 69
- **1.2.12 (67)**: 1.2.11 (66) was released: the first Mac App Store build, the native SwiftUI app for macOS 26 on the same app record (universal purchase), from the macOS PRs (#398, #516, #517, #519, #523, #525, #528, #529 and #533 to #537: the Mac window, menus, Settings, Stats and Admin windows, click to play, voice, the toolbar and inspector); on iOS the same app as 66 apart from shared code that iOS draws identically, so no iOS upload is planned for 67; no wire change; archived from a0cc5ee9 and uploaded to the Mac App Store 2026-12-03; submitted for review 2026-12-04, then replaced in that review by 68

### 1.2.11

- **1.2.11 (66)**: 65 plus, on the iPhone Duo where the vertical bar holds my mic (closed, open in landscape, book pose), my seat's row keeps no empty voice slot, so my pips and HSI sit 8 pt above my lifted cards; the voice panel opens at half height and drags to full height everywhere (#527); no wire change; archived from e0ac647a (the release commit 843c9303 plus the GameEndStats UI-test fix from #530: test-only, the app is the same), uploaded 2026-12-03 and swapped into the 1.2.11 review in place of 65 after its simulator gate passed (iPhone 17, open Duo, iPad and unit), and released
- **1.2.11 (65)**: 64 plus the lobby's "The first 4 to tap Ready play" line only while more people are in the lobby than seats, and Rotate partners without the line under it, so Ready fits on the closed Duo (#522); no wire change; archived from a9373b44, uploaded 2026-12-02 and swapped into the 1.2.11 review in place of 64 before its simulator gate ran (owner's call; 64 goes back in if the gate fails)
- **1.2.11 (64)**: 1.2.10 (63) was released: with a tall script such as Thai or Vietnamese in the device's languages, the score bar, the presence banner and the HSI badge keep English line heights and fit their slots again (#520); no wire change; archived from 9133206c (the release commit with the new test calling UIKit directly: TestHosting is newer), uploaded and submitted for review 2026-12-02

### 1.2.10

- **1.2.10 (63)**: 62 plus the main room header's trophy in gold beside its word (the Duo's bar keeps it white) (#514); no wire change; uploaded 2026-12-01 and swapped into the 1.2.10 review in place of 62
- **1.2.10 (62)**: 61 plus the sign-in column and the launch's hand of aces on the screen's centre on the open Duo, where the status bar's one-sided safe area had moved them 41 pt off the lamp (#512); no wire change; uploaded 2026-12-01 and swapped into the 1.2.10 review in place of 61
- **1.2.10 (61)**: 1.2.9 (60) was released: the sign-in, register and launch logo on a cream plaque, with the lettering as vectors, the hand-drawn jokers sharpened and the one-liner in a serif (#507); no wire change; uploaded and submitted for review 2026-12-01

### 1.2.9

- **1.2.9 (60)**: page-sized profile and Account sheets on the iPad, and a mid-game scorecard that opens at the hand in play (#488); released 2026-11-30
- **1.2.9 (59)**: Game History in the Account sheet, and a sign-in that works again after being signed out elsewhere (#485)
- **1.2.9 (58)**: cut from main for TestFlight on 2026-11-29: the tournament room on the Cloudflare SFU when the server's `VOICE_SFU=tournament` makes it one, the wide tournament lobby header at the largest text and Account's close button (#471); the SFU has not been tested on a device

### 1.2.8

- **1.2.8 (57)**: still 1.2.8, swapped into review for 56 on 2026-11-28: 56's commit 00ff4765 on branch release/ios-1.2.8-b57 plus #468 (the art of the Graduate, Teacher's Pet, Contrarian and Faultless badges; the rules are on the server); no SFU code; released 2026-11-29
- **1.2.8 (56)**: still 1.2.8, swapped into review for 55 on 2026-11-28: 55's commit d7960ecd on branch release/ios-1.2.8-b56 plus #466 (the tournament lobby's bottom button stays in place; my own check is the ready toggle); no SFU code; replaced in review by 57
- **1.2.8 (55)**: still 1.2.8, swapped into review for 54 on 2026-11-28: 54's commit 178178af on branch release/ios-1.2.8-b55 plus #464 (the game lobby's Rotate partners switch and its draw copy; the cap list without SFU's sfuVoice); no SFU code; replaced in review by 56
- **1.2.8 (54)**: still 1.2.8, swapped into review for 53 on 2026-11-28: 53's commit 6482616d on branch release/ios-1.2.8-b54 plus #462 (my own name, row or avatar opens my profile as others see it, with no Report or Block); no SFU code; replaced in review by 55
- **1.2.8 (53)**: still 1.2.8, swapped into review for 52 on 2026-11-28: 52's commit 914e622a on branch release/ios-1.2.8-b53 plus a port of #457 without the SFU parts (one voice call per player after a reconnect: no echo after a deploy) and #460's test fix; no SFU code; replaced in review by 54
- **1.2.8 (52)**: still 1.2.8, swapped into review for 51 on 2026-11-28: 51's commit e43fb1ca on branch release/ios-1.2.8-b52 plus #455 (the scorecard: every hand's bids, tricks, faults and points, at game end and from the score bar; served since #455); no SFU code; replaced in review by 53
- **1.2.8 (51)**: still 1.2.8, swapped into review for 50 on 2026-11-28: 50's commit 426563e2 on branch release/ios-1.2.8-b51 plus #454 (pictures in the Players sheet's online list: playerCards / playerCardsResponse, served since #454) and #452 (the tournament lobby's Leave is the game lobby's back chevron, End in its own pill); no SFU code; replaced in review by 52
- **1.2.8 (50)**: still 1.2.8, swapped into review for 49 on 2026-11-27: 49's commit fb55650b on branch release/ios-1.2.8-b50 plus #451 (the Players sheet with search: who is online when empty, searchPlayers as you type; a leaderboard row's avatar opens the profile) and #453 (an unanswered session restore rebuilds the connection with a growing wait, so New Game no longer stays greyed out after a long background); no SFU code; wire: iOS now sends searchPlayers and reads searchPlayersResponse, both already served; replaced in review by 51
- **1.2.8 (49)**: still 1.2.8, swapped into review for 48 on 2026-11-27: 48's commit 12b75d51 on branch release/ios-1.2.8-b49 plus the tournament lobby's vertical bar like the game's (the mirrored Exit door in its own pill, End Tournament in a second, #447) and the main room trophy first in the bar's bottom pill, in white again (#448); no SFU code, no wire change; replaced in review by 50
- **1.2.8 (48)**: still 1.2.8, swapped into review for 47 on 2026-11-27: 47's commit a4fa0d27 on branch release/ios-1.2.8-b48 plus only the main room trophy back in gold (#444; #438's review had made it white); no SFU code, no wire change; replaced in review by 49
- **1.2.8 (47)**: still 1.2.8, swapped into review for 46 on 2026-11-27: cut from 46's commit 1a947d83 on branch release/ios-1.2.8-b47 plus only the toast "The host ended the tournament" (was "Tournament has been cancelled by the host"), so it carries none of main's later iOS SFU voice code; no wire change; replaced in review by 48
- **1.2.8 (46)**: still 1.2.8, swapped into review for 45 on 2026-11-27: the tournament lobby's controls in one level with a centred alert for each, the host's Leave and End Tournament as two icons ("Cancel Tournament" renamed End Tournament), Tournament as the third choice of the spade New Game menu, the trophy opening the leaderboard and records and the Stats icon removed; no wire change; replaced in review by 47
- **1.2.8 (45)**: still 1.2.8: build 44 plus the review nits: Leave worded for a lobby restored after a deploy and for the last connected member between rounds, the "…" menu's rows without icons, and "1 player" in the header count; no wire change; submitted for review 2026-11-26, then replaced in review by 46
- **1.2.8 (44)**: still 1.2.8, build 43 went only to TestFlight: the "…" menu's choices confirmed inside the menu itself (no popover), and Leave worded as the server behaves in each phase; no wire change; uploaded to TestFlight 2026-11-26, not submitted
- **1.2.8 (43)**: 1.2.7 (42) was released: the simpler tournament lobby, with one action button at the bottom (Ready, then Unready, and the host's Begin once it is allowed), the host's rounds in the header and Leave / Cancel Tournament / Stop Watching in a "…" menu; the native New Game menu (Back Alley Bridge or Get Your Bid); a vibration when my turn opens ("Vibrate on my turn" in the Account sheet, phones only); the first cut of the Leave wording; no wire change; uploaded to TestFlight 2026-11-26, not submitted

### 1.2.7

- **1.2.7 (42)**: still 1.2.7, 41's release run on the closed iPhone Duo: the cut's intro over the list too (title, deck shuffle and a cover over every row) and the badges UI tests scrolling a tile whole into the window; released
- **1.2.7 (41)**: 1.2.6 (40) went into App Store review: the round pairings and "Partners so far" on the tournament screen, a tournament table's draw for first deal with the teams shown before it (the clientHello cap `tournamentPairings`), and the full-screen update screen for a gated build (s2c `updateRequired`)

### 1.2.6

- **1.2.6 (40)**: the 1.2.5 train closed when 39 was released: tournament voice in the tournament lobby and between rounds (the clientHello cap `tournamentVoice`), a table-mate's offer answered before the seating, voice's audio session claimed only for a call, a call's voice-processing unit ducking the table sounds only at the Min level, and distinct chat name colours as on the web

### 1.2.5

- **1.2.5 (39)**: 1.2.4 (38) is in App Store review, so the version is 1.2.5: build 38 plus the avatar badges, a lightbulb while a player has used /help on their turn and a graduation cap while their tutorial is on, and the tutorial's log lines drawn like the /help notice in the cap's green (#395); the additive optional `seats[].askedHelp` / `seats[].tutorial` and `tutorial` on gameLogEntry and snapshot log items; released 2026-11-24

### 1.2.4

- **1.2.4 (38)**: build 37 plus the /help room notice drawn gold in the game log (#393); the additive `help` key on gameLogEntry and snapshot log items; uploaded to TestFlight and swapped into the 1.2.4 review 2026-11-23, in review since 2026-11-23
- **1.2.4 (37)**: build 36 plus the game end's fanfare for a win and sad trombone for a loss (#391); no wire change
- **1.2.4 (36)**: build 35 plus chat and bid bubbles as one VoiceOver element with the bubble's frame (#389); no wire change; uploaded to TestFlight and swapped into the 1.2.4 review 2026-11-22
- **1.2.4 (35)**: build 34 plus the spectator badge glowing green while a spectator talks (#385) and, on the iPhone Duo with its vertical bar, the mic as a bar item that turns green while I talk (#386); no wire change; uploaded to TestFlight and swapped into the 1.2.4 review 2026-11-22
- **1.2.4 (34)**: build 33 plus the sound volume slider going all the way to 0 (#380) and the help-stats wording for the on-a-win rule (#381); no wire change; uploaded to TestFlight and swapped into the 1.2.4 review 2026-11-22
- **1.2.4 (33)**: build 32 plus the spectator's eye by the watched hand only while someone else watches that hand too (#376, #377; no wire change; uploaded to TestFlight and swapped into the 1.2.4 review 2026-11-22)
- **1.2.4 (32)**: 1.2.3 (30) was released, so the version is 1.2.4: build 31 plus the watched player's chat bubble above the hand, clear of the /help column (it was drawn on the hand), and the read-only bid sheet's "Bidding" when "<name> is bidding" does not fit; no wire change; uploaded to TestFlight and submitted for review 2026-11-21

### 1.2.3

- **1.2.3 (31)**: still 1.2.3: build 30 plus the over-the-shoulder spectator view: a spectator watches a player's hand, bids and the advice they get (tap a player's avatar to switch, Table view for the plain table), with a read-only mirrored bid sheet, the watched player's tip and advice as "<name>'s tip" / "<name>'s advice" cards, their chat at the bottom seat, the watcher's mic directly above its eye badge, the seat eye and badge rows showing who watches which hand, and no Replace with Bot offer for a viewer without a seat; sends the clientHello cap `shoulderView` and the c2s `watchHand`; reads `viewer.shoulder`, `watchHandRefused`, `gameStart.shoulder`, `assistHint.watched` and the private `spectatorsUpdated` `shoulder`; uploaded to TestFlight 2026-11-21
- **1.2.3 (30)**: still 1.2.3: build 29 plus, with the iPhone Duo fully open, no docked log during the draw for deal (the draw takes the window and the log comes with the deal; in book pose the log keeps its page beside the draw); no wire change; uploaded to TestFlight and swapped into review 2026-11-21, released 2026-11-21, closing the 1.2.3 train
- **1.2.3 (29)**: still 1.2.3: build 28 plus, on iPhone and iPad, the tutorial's switch as a round graduation-cap button under the game log's button (beside it on a short screen), there all game on or off, replacing the "Tutorial on" chip, with the welcome a log row everywhere; turning the tutorial on (there or in the Duo's bar) first asks "Turn on the tutorial?" where it would make the game count as bot-assisted; and the draw for deal centred on the table pane with the iPhone Duo open, the docked log beside it rather than dimmed under it, off the hinge in book pose; no wire change
- **1.2.3 (28)**: still 1.2.3: build 27 plus the welcome tip's Keep / Turn off shown once, with its text in sight, in a short column, and its pinned header wrapping in the Duo's book pose; with the Duo's vertical bar the tutorial switch is there while off too (a tap sends /tutorial on) and the welcome is a log row, not a card; no wire change
- **1.2.3 (27)**: still 1.2.3: build 26 plus, on the iPhone Duo with its vertical bar (closed, open in landscape, book pose), /help's lightbulb and the tutorial's switch as bar items under the log's (the lightbulb there all game, greyed off my turn; no "Tutorial on" chip in the column); no wire change
- **1.2.3 (26)**: still 1.2.3: build 25 plus the tutorial's welcome shown once: its card only, no matching "Tutorial:" log row; no wire change
- **1.2.3 (25)**: still 1.2.3: build 24 plus the main room's online list refreshing when a player leaves: `mainRoomPlayerLeft`, which the server already sent, is now applied like `mainRoomPlayerJoined` through `LobbySocketHandler.applyOnlineList`; no wire change
- **1.2.3 (24)**: still 1.2.3: build 23 plus the Records superlatives (Bag Boy, Lucky Duck, Cursed, "Some of my best friends are bots", "A little help from my friends", Anchor) under each period, read leniently from `recordsResponse.records.<period>.superlatives` and drawn generically by id; an older server's reply without it shows nothing
- **1.2.3 (23)**: still 1.2.3: build 22 plus a four-colour deck, spades black, hearts red, diamonds blue, clubs green, on every card face, the splash, the score bar's trump and the empty lobby; on by default with no setting; the web keeps two colours; no wire change
- **1.2.3 (22)**: still 1.2.3: build 21 plus the HSI shown about 1 s after the deal and coloured red to yellow to green as on the web (#345; below about 90 a lighter red for contrast), and the live "<name> has a rainbow!" log row; no wire change; uploaded to TestFlight 2026-11-20
- **1.2.3 (21)**: still 1.2.3: build 20 plus the tutorial (/tutorial, advice pushed on every own decision, rule tips one card at a time, auto-start in a new account's first game with Keep / Turn off and a "Tutorial on" chip, the fade-out after the 2-card hand; reads the private s2c `assistState`, `assistHint` source tutorial / kind tip and the snapshot's `viewer.assist.tutorial`; sends the clientHello cap `tutorial`) and a manual unmute kept for the app session (the play-again return no longer re-mutes); uploaded to TestFlight 2026-11-20
- **1.2.3 (20)**: still 1.2.3: build 19 plus the play-turn lightbulb kept off my seat row (HSI, my pips, the voice button) in one steady spot per hand, owner play-test 2026-11-19; no wire change; uploaded to TestFlight 2026-11-19
- **1.2.3 (19)**: still 1.2.3: build 18 plus /help at the table (a lightbulb on your turn opens a suggestion card with a gold ring on the suggested card or bid, "Why?" details and a footer with the free uses left; reads the private, unsequenced s2c `assistHint` and the snapshot's optional `viewer.assist`), the game log's fault rows (the server's stored `fault` lines on a faint red ground with a red bar, live and after a relaunch), and toast follow-ups (server errors in plain words; signed out, game ended and voice full toasts); uploaded to TestFlight 2026-11-19
- **1.2.3 (18)**: the build 17 source with only the build number raised (709238a8, branch release/ios-1.2.3-b18-voice), uploaded to TestFlight 2026-11-19: the first upload of the voice defaults
- **1.2.3 (17)**: still 1.2.3: build 16 plus the voice defaults: the mic starts muted at every table and asks for microphone permission at the first unmute, spectators may always talk (the host's "Spectators can talk" toggle is gone), no voice while you are the only human at the table (it starts when another human sits or watches and stops about 30 s after the last one leaves; reads the unsequenced s2c `seatLeft`), and the lobby header shows only "Ready n/4"; never uploaded: the TestFlight build named 1.2.3 (17) (2026-11-19) is build 16's archive, which Organizer's default "Manage Version and Build Number" renumbered when 16 was refused as a duplicate, so App Store Connect then refused the real 17
- **1.2.3 (16)**: still 1.2.3: build 15 plus table sounds off the main thread (with voice on, every sound froze the table about 1 s on an iPhone Air; no AVAudioSession read while voice runs, AVAudioPlayer calls on a serial queue, clientError `soundStall`); no wire change; uploaded to TestFlight 2026-11-18
- **1.2.3 (15)**: uploaded to TestFlight 2026-11-18; still 1.2.3 (build 14 went only to TestFlight): build 14 plus the bid clock (after 10 s waiting on a bid an original waiting tune plays for the table and at its end the server bids 0; the bidder sees a countdown; reads the unsequenced s2c `bidClock` and the snapshot's optional `bidClock`), touching and holding the mic or headphones opening the voice panel only (no mute toggle / Tap to talk), and the loudspeaker safety net paced with route-churn reports (clientError `voiceRoute` / `voiceRouteChurn`)
- **1.2.3 (14)**: uploaded to TestFlight 2026-11-18: teams labelled by their players' names on the score bar, the teams panel and game end (no "Your Team" / "Opponents" or Team 1 / 2) with each team's bore level after its own score; voice on the loudspeaker instead of the earpiece, with headphones and Bluetooth still taking over; a one-time tip that touching and holding the mic or headphones opens the voice panel; no wire change

### 1.2.2

- **1.2.2 (13)**: replaced build 12 in review (still 1.2.2, owner 2026-11-17), released 2026-11-17, closing the 1.2.2 train: build 12 plus the card-back fans fixed on 390 pt phones' spectator view and the SE, a refreshed boot splash (the lamp, a hand of four aces, the logo settling where the sign-in's stands, handed off in one frame) and the sign-in and register in the web's style; no wire change; submitted for review 2026-11-17
- **1.2.2 (12)**: replaces build 11 in review (still 1.2.2, owner 2026-11-16): family lobbies of up to 8 with the host's "Spectators can talk", the extras watching the game, and spectator voice with listen-only calls; play again: after a casual game a lobby started, the results stay up until Return to Lobby, which lands back in that lobby with voice kept, plus "Not back yet" / "Expected" rows and the host's "Don't wait"; a card sound for each card drawn for deal; card backs alternating red / blue by hand and the deal flying in from the deck, as on the web; sends the clientHello caps `casualSpectators` and `playAgain` and the c2s `setSpectatorsCanTalk`, `releaseLobbyHold`, `lobbyReturnSeen`; submitted for review, then pulled from review 2026-11-17 for build 13
- **1.2.2 (11)**: build 10 plus "New Game" kept as a word in the main room header on phones and the AdminApi Swift 6 warnings fixed; submitted for review 2026-11-16, then pulled from review for build 12
- **1.2.2 (10)**: web parity: profiles in the Account sheet with stock avatars, photo upload and other players' profiles, the admin panel, lobby and tournament lobby parity, table parity with opponent card backs, plus the table sounds, client error reports and the lobby / tournament re-entry after a reconnect; uploaded to TestFlight 2026-11-16, not submitted

### 1.2.1

- **1.2.1 (9)**: a live connection is kept after a long background instead of rebuilt, and Records shows games played per period; released
- **1.2.1 (8)**: the web's red lattice back on the Draw for Deal deck, the faithful HI/LO jokers, the HI-joker app icon and the Stats sheet's Humans / Bots / All control; submitted for review 2026-11-14
- **1.2.1 (7)**: removing lobby bots, game-end stats, the Stats sheet with Records and the four-suit empty lobby; the 1.2.0 train closed when 6 was released; uploaded to TestFlight

### 1.2.0

- **1.2.0 (6)**: released 2026-11-13; build 3 was uploaded but never submitted; build 4 was submitted and pulled from review; build 5 was uploaded and replaced by 6, which added the new app icon

### 1.1.0

- **1.1.0 (2)**

### 1.0.0

- **1.0.0 (1)**
