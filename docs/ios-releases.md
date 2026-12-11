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
- `ReleaseMetadataTests` fails if the plist goes back to a literal "1.0" or the build number drops below 82 (`minimumBuild`), and checks that the history below names the current build.

## Archive and upload

- Xcode > scheme BABOnline > Any iOS Device (arm64) > Product > Archive (Release, automatic signing, team 9SYNY7K2HE), then Organizer > Distribute App > App Store Connect.
- Check first without signing: `xcodebuild -project iOSClient/BABOnline.xcodeproj -scheme BABOnline -configuration Release -destination 'generic/platform=iOS' -derivedDataPath /tmp/bab-dd -archivePath /tmp/BABOnline.xcarchive CODE_SIGNING_ALLOWED=NO archive`, then `/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "/tmp/BABOnline.xcarchive/Products/Applications/BAB Online.app/Info.plist"` (and `CFBundleVersion`).
- Expected noise: the AppIntents "Metadata extraction skipped" note at build and the missing WebRTC dSYM warning at upload.
- Without Xcode's window (from build 18, uploaded this way): `xcodebuild ... -archivePath <archive> -allowProvisioningUpdates archive`, then `xcodebuild -exportArchive -archivePath <archive> -exportOptionsPlist <plist> -exportPath <dir> -allowProvisioningUpdates` with ExportOptions `method` app-store-connect, `destination` upload, `teamID` 9SYNY7K2HE, `signingStyle` automatic and `manageAppVersionAndBuildNumber` false (required: xcodebuild and Organizer both default it to on); it signs with the keychain's Apple Distribution identity and uploads with the account signed in to Xcode (with it off, a build number App Store Connect already has is refused: "The bundle version must be higher").
- Set it off in Organizer too (Distribute App > options: untick "Manage Version and Build Number"): left on, an archive whose number is taken is silently renumbered and uploaded, which is how build 16's archive went up as "17".

### The Mac

- One version and build number for both: the project's one `MARKETING_VERSION` / `CURRENT_PROJECT_VERSION` serves iOS and the Mac, and the server's update gate reads the Mac's build from the same User-Agent, so a number is never reused for different code; a build may go to one platform only. App Store Connect keeps a separate version and build train per platform (`platform` MAC_OS) on the one app record (id 6759510890, bundle id `com.bab-online.BABOnline`, registered UNIVERSAL), so a Mac build may share an iOS build's number.
- Archive: `xcodebuild -project iOSClient/BABOnline.xcodeproj -scheme BABOnline -configuration Release -destination 'generic/platform=macOS' -archivePath <archive> -allowProvisioningUpdates archive`. The Release Mac signature carries the sandbox and its keys (app-sandbox, network.client, network.server for WebRTC, device.audio-input, files.user-selected.read-only), the hardened runtime and Associated Domains (`webcredentials:babonline.io`); check it with `codesign -d --entitlements :- "<archive>/Products/Applications/BAB Online.app"`. Associated Domains needs a provisioning profile, so the archive needs Xcode signed in to the team, or else `CODE_SIGNING_ALLOWED=NO` and an ad-hoc signature with those entitlements and the hardened runtime before the export re-signs it (`codesign -f -s - "<app>/Contents/Frameworks/WebRTC.framework"`, then `codesign -f -s - -o runtime --entitlements iOSClient/scripts/mac-appstore.entitlements "<app>"`; that file holds the Release entitlements above and `ReleaseMetadataTests` keeps it equal to them).
- Export and upload as for iOS (ExportOptions `method` app-store-connect, `destination` upload, `manageAppVersionAndBuildNumber` false): the export makes a `.pkg` signed with the "3rd Party Mac Developer Installer" (Mac Installer Distribution) identity. It needs a Mac App Store provisioning profile for the bundle id ("BAB Online Mac App Store", Apple Distribution certificate); the App Store Connect API key cannot create one (nor register a Mac or add the macOS platform), so the account holder makes it once in Certificates, Identifiers & Profiles, and the export then names it (`signingStyle` manual, `provisioningProfiles` {`com.bab-online.BABOnline`: "BAB Online Mac App Store"}, `signingCertificate` "Apple Distribution", `installerSigningCertificate` "3rd Party Mac Developer Installer").
- Before the first Mac upload: App Store Connect > the app > Add Platform > macOS (done once; the category, age rating, pricing and privacy answers are the app's).
- Screenshots: `iOSClient/scripts/mac-screenshots.sh <Debug "BAB Online.app"> <outdir>` renders the fixtures' windows (1280 x 800 by default, toolbar and table) on 2880 x 1800 canvases (an App Store Mac size) as JPEG (App Store Connect refuses an alpha channel), with no cursor or Screen Recording.
- Once the native Mac app is live: Pricing and Availability > turn off "iPhone and iPad Apps on Apple Silicon Macs", so the Mac App Store offers only the native app.

### Export compliance

- `ITSAppUsesNonExemptEncryption = NO` in `Info.plist` (HTTPS and WebRTC's standard DTLS/SRTP only), so App Store Connect does not ask on each upload.
- Revisit it if the app ever adds its own cryptography.

## Contract baseline

- On every upload, TestFlight or review: `npm run contract:baseline -- --build <n>` (add `--commit <sha>` for the archive's commit) freezes what that build relies on in `contract/baselines/`; commit both files and add the build's row to `contract/baselines/README.md` (editing and retiring a baseline: that README).
- Builds 6 to 57 are retired (`MIN_IOS_BUILD` 58 gates them). Every later uploaded build is frozen from its release branch's commit (the `contract/baselines/README.md` table), and `contract/__tests__/additiveOnly.test.js` fails a change that would break any of them and names the build.

## TestFlight checks before submitting

- Stay signed in across a force-quit and relaunch (Keychain token restore)
- The microphone prompt and voice on rejoining a game
- One hand against staging: the pacing feel-check in docs/claude/server-engine.md, Manual pacing check

## Update gates

### iOS

- The server (`server/socket/upgradeGate.js`; history and per-build replies in its header) reads the build number from the handshake User-Agent (`BAB%20Online/<CFBundleVersion> ...`) and answers builds below `MIN_IOS_BUILD` (58) with an update message only; `upgradeGate.test.js` pins the boundary.
- Raise `MIN_IOS_BUILD` only once the build that becomes the floor is live in the App Store (the `iOS app connected {build}` log line counts sockets per build), and re-check the gate's payloads against what the newly gated build reads (the upgradeGate.js header).

### Android

The same file (owner 2026-12-01).

- An Android app whose User-Agent `BABOnlineAndroid/<versionName> (build <versionCode>)` carries a versionCode below `MIN_ANDROID_BUILD` (0: nothing is gated) gets the same treatment, with Google Play's link and text.
- The env `BAB_MIN_ANDROID_BUILD` raises it without a deploy (bounds and fallback: the upgradeGate.js header); raise the constant now and then.
- `UPGRADE_GATE=off` turns both gates off.
- Raise it only once the build that becomes the floor is live in Google Play (`Android app connected {build, version}` counts sockets), and never before the app shows `updateRequired` on every screen; every upload needs a higher versionCode, and the User-Agent must not change.

## Privacy manifest

- `iOSClient/BABOnline/PrivacyInfo.xcprivacy` (bundled at the app root by the synchronized folder).
- No tracking; collected data: User ID (the username, sign-in/sign-up/restoreSession), Other User Content (chat messages, report reasons and the reported message), Gameplay Content (bids, plays, game records), and from 1.2.2 (10) Crash Data and Other Diagnostic Data (`clientError` reports) and Photos or Videos (a profile picture the player uploads; SwiftUI PhotosPicker runs out of process, so the app never reads the photo library), all linked to the user, App Functionality only.
- Deploy survival (`LIVE_PERSIST`, docs/claude/server-infra.md Live game persistence) saves a game's or tournament's state and chat in MongoDB while it is in progress (deleted when it ends, at most a day later): data the manifest already declares (Other User Content, Gameplay Content), so neither the manifest nor the App Privacy answers change; the privacy policy says so under "Games in progress".
- Voice at tables and in game lobbies is peer to peer; the game server relays signaling only.
- Voice in a tournament's lobby may instead go through Cloudflare's SFU (`VOICE_SFU=tournament`, off by default; docs/claude/voice.md "SFU voice (server)"): Cloudflare receives the audio and forwards it live (encrypted on each leg, not end to end), and neither our server nor Cloudflare records it for us, so under Apple's definition (data kept longer than it takes to service the request in real time) it is still not collected Audio Data and the manifest and the App Privacy answers stay as they are; the privacy policy says who handles it under "Chat and Voice".
- The web client also gets short-lived Cloudflare Realtime TURN credentials from the server (`getVoiceIceServers`), so when a direct path fails its audio goes through Cloudflare's TURN relay, still as encrypted SRTP that nobody stores; iOS 1.1.0 is STUN only; iOS 1.2.0 fetches the same TURN credentials before each voice start (contract/V1_REMOVALS.md "iOS TURN").
- Two required-reason APIs in release code: `UserDefaults` (`NSPrivacyAccessedAPICategoryUserDefaults`, reason `CA92.1`: the app's own settings, read and written only by the app: the Stats sheet's `statsScope`, the table sounds' "soundEnabled" / "soundVolume") and system boot time (`NSPrivacyAccessedAPICategorySystemBootTime`, reason `35F9.1`: `ProcessInfo.systemUptime` times events inside the app); `ReleaseMetadataTests.testPrivacyManifestIsBundled` pins both. Plus the `#if DEBUG` fixture mode and the Debug-only `-serverURL http://localhost:<port>` override (`Networking/ServerConfig.swift`).
- Any new required-reason API (file timestamps, disk space, active keyboards) needs its entry before upload; WebRTC.framework and Starscream ship their own manifests.
- Update the manifest, and the App Privacy answers in App Store Connect, when the app starts sending new data or calls a required-reason API (UserDefaults, file timestamps, system boot time, disk space, active keyboards), including through a new package; Xcode's Organizer > Generate Privacy Report on the archive shows the combined result.

## Usage strings

- `NSMicrophoneUsageDescription` (voice chat).
- `NSCameraUsageDescription` stays although the app never opens the camera: WebRTC.framework links `AVCaptureDevice`, and App Store Connect rejects an upload whose binary references camera APIs without the string.
- No background modes. On iOS the only entitlement is `webcredentials:babonline.io` (served by `/.well-known/apple-app-site-association`); the Mac adds the sandbox set in "The Mac".
- The ATS exception (`NSAllowsLocalNetworking`, `localhost`) only affects simulator builds, which talk to `localhost:3000`.

## History

Newest first. "Still 1.2.x" means the version did not change. The current train is here; 1.2.11 and older are in `docs/ios-release-history.md`.

### 1.2.13

- **1.2.13 (82)**: archived from release/1.2.13-b82 (fbd1b415, main 54fb7a32): 1.2.12 (80) was released on the Mac App Store; the repo goes to 1.2.13, for the Mac 1.2.13 review (the iOS 1.2.13 (79) and (80) uploads were TestFlight only, the version set on the archive command line); no iOS upload. Since 80: Mac: the main room chat slides in and out with its tray as one piece, its header and field no longer drawn in place while the panel slides behind them (#607); time away is timed on the continuous clock (CLOCK_MONOTONIC_RAW, which counts sleep) instead of CLOCK_MONOTONIC, which moves with clock corrections (#608); tests and comments only: #609; release 81 (#610, Mac TestFlight only); SocketService.off(_:) removed, unused (dead-code cleanup #618, no behavior change); wire: unchanged

### 1.2.12

- **1.2.12 (81)**: archived from release/1.2.12-b81 (52a20a75, main 9401e335): Mac TestFlight only (the Mac 1.2.12 review keeps 80 and ships, owner 2026-12-08); no iOS upload. Since 80: Mac: the main room chat slides in and out with its tray as one piece, its header and field no longer drawn in place while the panel slides behind them (#607); time away is timed on the continuous clock (CLOCK_MONOTONIC_RAW, which counts sleep) instead of CLOCK_MONOTONIC, which moves with clock corrections (#608); tests and comments only: #609; wire: unchanged
- **1.2.12 (80)**: archived from release/1.2.12-b80 (c2959f5b, main cecdfced): for the Mac 1.2.12 review in place of 79, and uploaded for iOS to TestFlight only as 1.2.13 (80) (MARKETING_VERSION=1.2.13 on the archive command line; the repo stays 1.2.12 until the Mac 1.2.12 is approved). Since 79: both: a spectator's chat line in the game log is a green row with the eye (VoiceOver "<name>, watching: <message>"), also after a rejoin; the tutorial's room lines are gold like /help; the spectator bubble takes a seat's width where it has room (on the Mac also off the card backs) (#603); a pure spectator's Return to Lobby enters the play-again lobby (#598); during a voice call the table sounds and the bid tune play inside voice's own output, so voice processing cancels them instead of ducking (#604); the Graduate and Table for One badges are silver (#605). Mac: voice uses Apple's voice processing (it never started before: a 44.1 kHz mixer against the 48 kHz mic) and no longer ducks the table sounds while it runs (#600, #604); the game and tournament lobbies show each player's picture, with a trailing ⓘ that opens the profile (#599); tests only: #596, #597; wire: additive only (#605's game notes, which the app does not read)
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
