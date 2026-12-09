# iOS project

Never auto-loaded: open it for the Xcode project (`iOSClient/BABOnline.xcodeproj`), versions and the upgrade gate's build numbers, `Platform/` and `App/AppGraph.swift`, unit tests and recorded fixtures, `scripts/check-apple-platform.js`. Rules every session needs are in `iOSClient/CLAUDE.md`; this file holds the detail. Keep it current in present tense; history goes in PR bodies.

## iOS behavior documented in other files

- Design tokens: `iOSClient/BABOnline/Generated/Theme.swift` is written by `npm run tokens` (`scripts/build-tokens.js`) from `client/tokens/tokens.json` (its header says do not edit); the token system is described in `docs/claude/web-table.md`, Web design system.
- Leave / "Exit game?" alert: `Views/Game/LeaveAlertPresenter.swift` (UIKit `UIAlertController` vs SwiftUI `.alert`), `State/Table/LeaveOutcome.swift` (also defines `LeaveAlertFlow`, held by `GameContainerView`), `PlayersSlice.leaveCheck` (`State/Table/TableState.swift`); tests `LeaveOutcomeTests`, `LeaveAlertPresenterTests`, `LeaveAlertUITests`. Behavior is in `server/CLAUDE.md`, Seats and presence (the `/leave` bullet).
- Voice: `BABOnline/Voice/` and `Voice/IceServerStore.swift`; see `docs/claude/voice.md`.
- Spectator badge and spectator chat on iOS: `docs/claude/spectators.md`.
- Upgrade gate for old iOS builds: `contract/CLAUDE.md`, Upgrade gate.

## Xcode project, versions and tests

### Xcode project layout

- See docs/ios-development.md "iOS project layout" and "Tests (BABOnlineTests)".
- The committed `iOSClient/BABOnline.xcodeproj` is the single source of truth (team 9SYNY7K2HE, bundle ids, versions, entitlements, INFOPLIST_KEY_*, SPM packages). There is no XcodeGen spec; never add one or regenerate the project.
- Xcode 16 synchronized folders (`objectVersion = 77`, a `PBXFileSystemSynchronizedRootGroup` for `BABOnline/`): a new .swift file or folder under `iOSClient/BABOnline/` compiles with no pbxproj edit. Any other file there is copied into the app bundle, so keep non-app files outside it (e.g. `iOSClient/generate_icon.swift`, which draws the app icon in light, dark and tinted appearances; the web icons come from it via `npm run build:icons`).
- `Info.plist` stays in the folder's `membershipExceptions`, so it is never a bundle resource. `BABOnline.entitlements` is not in that set: Xcode keeps a `.entitlements` file out of the bundle itself. `PrivacyInfo.xcprivacy` is bundled on purpose (the privacy manifest).
- Debug builds take `-serverURL http://localhost:<port>` for live checks (`Networking/ServerConfig.swift`).

### Versions, build numbers and the upgrade gate

- Versions live only in the project (`MARKETING_VERSION` / `CURRENT_PROJECT_VERSION`; Info.plist reads them). Export compliance is answered in Info.plist (`ITSAppUsesNonExemptEncryption` NO). Release steps: docs/ios-releases.md.
- On every upload, TestFlight or review, freeze the build's contract baseline: `npm run contract:baseline -- --build <n> [--commit <sha>]` writes `contract/baselines/ios-<version>-b<n>.{schema,decodes}.json` (commit both files and add the build's row to `contract/baselines/README.md`); `contract/__tests__/additiveOnly.test.js` then fails any wire change a frozen build cannot decode.
- Every iOS build below `MIN_IOS_BUILD` (58, `server/socket/upgradeGate.js`; the `BAB_MIN_IOS_BUILD` env var can raise it: the higher wins) sees only an update message. The gate reads the build from the URLSession User-Agent (`BAB%20Online/<build> CFNetwork/<v> Darwin/<v>`).
- The app target builds for iOS and macOS (`SUPPORTED_PLATFORMS` includes macosx), and the macOS app sends the User-Agent in the same form, so its `CURRENT_PROJECT_VERSION` must never be below the iOS app's, or `MIN_IOS_BUILD` would gate it by mistake (owner decision B4). Give the Mac its own User-Agent token only if it ever gets separate numbering.
- `ReleaseMetadataTests` pins the version string (`MARKETING_VERSION`, "1.2.12") and `minimumBuild` (67) and checks that docs/ios-releases.md names the current build: change it together with `MARKETING_VERSION`.

### Unit tests

- `BABOnlineTests` is a sibling synchronized folder, hosted in the app, `@testable import BAB_Online`, run by the committed shared scheme `xcshareddata/xcschemes/BABOnline.xcscheme` (`xcodebuild ... test`; docs/ios-development.md "Tests").
- The app skips its socket under XCTest (`AppGraph` checks `XCTestConfigurationFilePath`).
- `contract/fixtures/v2` is a folder reference (`subdirectory: "v2"`, see `SmokeTests`). Other files in BABOnlineTests are flattened into the bundle, so fixture basenames must be unique.

### Recorded event fixtures and the kept recording

- `npm run ios:fixtures` runs simulate.js `--record-ios <dir>` over the scripted real-handler games of `server/testUtils/iosScenarios.js` under Jest (it simulates nothing).
- `iosEventLogs.test.js` fails in `npm test` when server event shapes, game-log text, bot decisions (BotStrategy) or RNG use change, until they are re-recorded; then re-run the iOS tests, since only the iOS replay tests show whether the client still matches the new logs.
- Kept recording: `BABOnlineTests/Fixtures/kept/kept-bots-s12.json` (`FixtureLoader.keptBots`; web `replay.loadKeptRecording`) is an older events-bots-s12 that is never regenerated: the current bots bore on no hand of the live events-bots-s12 and no longer over-trump seat 1 there. Tests whose point is a B + 2B hand (`SeatPipsTests` rejoin / spectator, web `seatPipsRejoin` / `seatPipsSpectator`) or an over-trump (web `overTrumpEffect` / `overTrumpPartner`) read the kept file; replace it only by hand with a recording that still has both.

### WebRTC dSYM warning

- The prebuilt WebRTC (stasel/WebRTC via SPM) ships no dSYM; the archive's missing-dSYM warning at upload is expected and safe to ignore.

## Platform rules

### Platform rules: the check script

- Every `.swift` file under `BABOnline/` compiles for iOS and macOS; the app also builds for macOS (docs/claude/mac-app.md), which changes nothing on iOS.
- No UIKit or AppKit in a shared file: a file that imports UIKit is whole-file `#if os(iOS)` (named `Foo+iOS.swift`, or a legacy iOS-only file wrapped as is: `App/AppDelegate.swift` with OrientationLock, `Views/Game/LeaveAlertPresenter.swift` (macOS half `LeaveAlertPresenter+macOS.swift`, an NSAlert sheet with the same API), `Voice/VoiceAudioSession.swift`, `Utils/HapticManager.swift` (macOS half `HapticManager+macOS.swift`, inert), `SpriteKit/GameSKScene+SeatTap.swift`) or one of the `Platform/` files; AppKit likewise with `#if os(macOS)`.
- `scripts/check-apple-platform.js` (CI step "Apple platform rule"; `server/__tests__/applePlatformRule.test.js`) fails on `import UIKit` / `import AppKit` (scoped imports such as `import class UIKit.UIImage` too) / `UIApplication` / `NSApp` / `NSApplication` outside a file whose first code line is the matching `#if os(...)` (code after that leading block's `#endif`, or in its `#else`, is checked) or outside `Platform/`. Comments and strings are not read; code inside a string interpolation, `\( … )` or a raw string's `\#( … )`, is.
- It also fails on iOS-only SwiftUI (`textInputAutocapitalization`, `navigationBarDrawer`, `navigationBarTitleDisplayMode`, the `topBar*` / `navigationBar*` placements, `keyboardType`, `fullScreenCover`, `insetGrouped`, `statusBarHidden`), any other `UI…` name (UIKit types and functions, `UIHostingController`, `UIGraphicsImageRenderer`, `@UIApplicationDelegateAdaptor`, `UIViewRepresentable`; allowed: names in the script's `UI_NAMES_ALLOWED`, currently `UIFixture`, `UIKit`, `UIApplication`; add a new project-owned `UI…` name there), the `AVAudioSession…` / `RTCAudioSession…` names (scoped imports such as `import class AVFAudio.AVAudioSession` too), `XCUIDevice` anywhere macOS compiles, and any `.orientation = …` in the test folders. These are allowed only in an `#if` branch that excludes macOS (block-level, any nesting: `#if os(iOS)`, `#if !os(macOS)`, the `#else` of `#if os(macOS)`; `#if os(iOS) || os(macOS)` or `#if DEBUG` is still checked) or under `Platform/`.
- It scans `BABOnline/`, `BABOnlineTests/` and `BABOnlineUITests/` (no `Platform/` exemption in the tests; `--app` / `--tests` limit it).
- In the tests, a suite that uses iOS-only API is whole-file `#if os(iOS)`; a mixed one is split, its UIKit half in `FooTests+iOS.swift` as an extension (e.g. `AuthSplashTests+iOS.swift`). Fakes and fixtures that shared suites use live in `BABOnlineTests/Support/` (`SceneFakes.swift`, `TuneFakes.swift`, `LayoutFixtures.swift`), never on an iOS-only suite. UI tests ask `Fixture.isPad` / `Fixture.isPhone` / `Fixture.setOrientation(_:)` / `Fixture.pressHome()` (`BABOnlineUITests/FixtureSupport.swift`, with a macOS half) instead of `UIDevice` or `XCUIDevice`.
- Explicit imports: state and model files import Foundation, Combine, CoreGraphics and os directly; view and drawing files import SwiftUI or SpriteKit (which bring UIKit or AppKit per platform).

### Platform rules: the Platform/ seams

- Platform types only through `Platform/`: `PlatformImage` / `PlatformColor` (= SKColor) / `PlatformFont` / `PlatformBezierPath` (on iOS each IS the UIKit type; `PlatformTypes.swift`, `PlatformTypes+macOS.swift`), `DeviceClass.current` (never `UIDevice.current.userInterfaceIdiom`), `Platform.displayScale` / `keyWindowSafeWidth()`, `BitmapRenderer` (`BitmapRenderer.swift` with `+iOS` / `+macOS` halves; drawing code takes a `CGContext`; the iOS half renders cards at scale 1 and `.standard` range so `CardArtTests`' SHA-256 pin holds), `Image(platformImage:)`, `SKTexture.make`, `PlatformImage.tintedSymbol`, `PlatformFont.preferred`, `Theme.scaled` (UIFontMetrics), `A11y.announce` / `A11y.reduceMotion` / `speak(_:role:)` / `hideFromAccessibility()`, `Pasteboard.copySecret`, `Keyboard.dismiss()`, `AppPresence`, `KeepAlive` (SocketService's background task), `VoiceAudio.routing` (`VoiceAudioRouting`; iOS: `VoiceAudioSession`) and `VoiceAudio.installDucking()` (iOS: `VoiceDucking.install()`, whole-file iOS; call after `installWebRTCConfiguration()`), `SoundSession.isAmbient` (the protocol is in `Utils/SoundPlayer.swift`), and `View+Platform.swift` (`.barLeading` / `.barTrailing` for `.topBarLeading` / `.topBarTrailing`, `SearchFieldPlacement.barDrawer` for `.navigationBarDrawer(displayMode: .always)`, `.inlineNavigationTitle()`, `.noAutocapitalization()`, `.groupedInsetList()`, `PlatformTextContentType`).
- Never `UIApplication.shared` or `UIScreen` in shared code, and never `UIColor` (use SwiftUI `Color`, SpriteKit `.uiColor` / `SKColor`; `Generated/Theme.swift`'s `uiColor` is a `PlatformColor` from `client/tokens/generate.mjs`).
- Pure logic stays shared and testable on both platforms: the reducer, the render model, `TableLayout`, input decisions (`TableInput` and `GameSKScene.handle(_:)` in `SpriteKit/GameSKScene+Input.swift`, the seat helpers; `State/Table/HandKeyboard.swift`, keyboard card play after the web's `handA11y.js`, tested by `HandKeyboardTests`, wired only on macOS: key codes in `SpriteKit/GameSKScene+Mouse.swift` and Esc in `Views/Game/TableKeyboard+macOS.swift`, both into `GameSKScene.handleHandKey`) and presence policy. Platform adapters stay thin and hold no decisions (the touches in `GameSKScene+SeatTap.swift` only map to `TableInput`).
- iOS-only features stay iOS-only by `#if os(iOS)`, not runtime checks: the Duo, the fold (`FoldReader`'s reads, `HingeTick`), the vertical bar (`VerticalBarHost`, `ExitIcon.barImage` (the bar ignores `.scaleEffect`; macOS half in `ExitIcon+macOS.swift`), the bar mic's `.visibilityPriority(.high)`), the orientation lock, the loudspeaker route safety net, the app-switcher cover; elsewhere they compile to nothing or to the inert value the shared caller expects.
- A new `#available(iOS x, *)` must be checked against the macOS 26.0 floor (`MACOSX_DEPLOYMENT_TARGET`; the `*` resolves to it): write `#available(iOS x, macOS y, *)` where the macOS version differs. The iOS floor is 17.0.
- A size-class branch must say what nil means (macOS has none unless injected).

### AppPresence and AppGraph

- Shared code never reads `scenePhase` or UIApplication state for policy; it asks `AppPresence` (`Platform/AppPresence.swift`: `perform(_:)` runs a background's and a foreground's effects through its `Target` protocol, the socket and voice).
- `AppPresence+iOS.swift` holds `handleScenePhase` with its `didEnterBackground` guard, `mayPlaySound` (UIApplication's state `.active`; read by `SoundPlayer`) and the resign / become-active / cover notification names (`resignActiveNotifications` etc.) that `ActionCoordinator` and `AdminState` use; `AppPresence+macOS.swift` is the Mac half. `AppPresenceTests` pins the mapping table.
- The app's state objects and socket wiring are `App/AppGraph.swift`; `inject(_:)` (a View extension) puts them in a scene's environment, and BABOnlineApp holds the graph as one `@StateObject` that re-publishes their changes.
