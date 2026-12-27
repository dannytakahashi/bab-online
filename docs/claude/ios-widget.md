# The games widget

Never auto-loaded: open it for the widget extension (`iOSClient/BABOnlineWidget/`), `BABOnline/GamesWidget/`, `State/GamesWidgetReloader.swift`, the shared keychain group or POST `/api/widget/games` on the client's side. Rules every session needs are in `iOSClient/CLAUDE.md`; this file holds the detail. Keep it current in present tense; history goes in PR bodies.

## Games widget

One widget, "Games" (`GamesWidgetKind.games`; widgets already placed are lost if the kind changes): open lobbies, games in progress and tournaments. Families: small and medium everywhere, the Lock Screen's rectangle and line on iOS only.

### Target and files

- `BABOnlineWidget` is one app-extension target for iOS (17.0) and the Mac (26.0), embedded in the app's PlugIns on both. Bundle id: the app's plus `.Widget` (`com.bab-online.BABOnline.Widget`; a Mac Debug build `com.bab-online.BABOnline.dev.Widget`). Its `MARKETING_VERSION` / `CURRENT_PROJECT_VERSION` equal the app's (`GamesWidgetTests` compares every configuration in the project).
- `iOSClient/BABOnlineWidget/` (synchronized with the widget target) holds what only the extension has: the `@main` bundle and `GamesPushHandler` (`BABOnlineWidget.swift`), `GamesProvider.swift`, `WidgetPlatformColor.swift` (stands in for the app's `PlatformColor`, which uses API an extension may not), `Info.plist` and the two entitlements files.
- `iOSClient/BABOnline/GamesWidget/` is compiled into the app AND the widget, so the unit tests reach it: `GamesList` (models, decoding), `GamesFetch`, `GamesLoader` (timeline, kept files), `GamesWidgetSession` (keychain item), `GamesLink`, `GamesWords`, `GamesWidgetViews`. The widget target takes these files and `Generated/Theme.swift` through the BABOnline folder's exception set for that target: a new file there needs a line in the set. Nothing in them may use UIKit, AppKit, SocketIO or WebRTC (`APPLICATION_EXTENSION_API_ONLY`).
- The app's own half is `State/GamesWidgetReloader.swift` (`GamesWidgetReloader`, `GamesWidgetTaps`). The extension bundle has no resources and calls no required-reason API (files, not `UserDefaults`), so it has no privacy manifest.

### Reading the list

- `GamesFetch`: POST `/api/widget/games` with `Authorization: Bearer <session token>` and `{username, push?}`; `contract/widget/games-v1.json` is the answer both sides test against. 10 s, no cookies or cache, no redirects, to https or a server on this machine only. Nothing logs the request.
- 200 is a list; 401 is signed out; anything else (400, 429, 503, a page that is not ours) is a failed read.
- `GamesList.from` drops a row it cannot read, never the list, and ignores unknown fields. `sides` has two entries (seats 1 and 3, then 2 and 4), or one per seat in Get Your Bid.
- Widgets that ask at the same moment share one read (`GamesSharedFetch`).

### Ages

- `GamesTimeline.of`: the list now; from 30 minutes after it was read, the same with a clock and the time it was read; from 2 hours, the four suits and "Open BAB to check". The next read is asked for in 15 minutes, 30 when nothing is on; the system decides.
- The last answer is kept in the extension's container (`GamesWidgetFiles`, with its account, server and time). A failed read shows it at its real age. Another account never sees it; a sign-out or 401 deletes it and shows "Sign in to see games".
- A keychain that cannot be read yet (before the first unlock) is a failed read, not a sign-out.

### Credentials

- One keychain item holds `{username, sessionToken, server}`: service `com.bab-online.widget-session`, account the app's bundle id (a Mac Debug build and the App Store's app never read each other's), access group `9SYNY7K2HE.com.bab-online.shared`, `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`, the data protection keychain on the Mac. Failures are silent.
- `AuthState.shareWithWidget()` writes or removes it, from `saveCredentials`, `clearCredentials` and a restore that worked (which saves nothing, so an account signed in since before the widget gets its item there).
- The app's own two items (service `com.bab-online.auth`) are untouched. `keychain-access-groups` lists the app's own group FIRST: new items without a group go to the first one, and the saved session is there. The app's queries name no group, so the widget's item must never use the app's service.
- No app group: this item is all the two share.

### Refreshes

- From iOS 26 and macOS 26 the server pushes when the list changes: `GamesPushHandler` keeps the token and asks for a reload, and every read sends the token WidgetKit has (`push`, `sandbox` in Debug and `production` in Release, as the app's own registration). Below that the timeline and the app's reloads are all there is.
- `GamesWidgetReloader` (attached in `AppGraph.setupSocket()`, so never in tests or UI fixtures) asks for a reload 0.5 s after the session's copy changed, 3 s after the main room's lists last changed in a way the widget shows (`Shown`), and at once when the app goes to the background.

### Taps

- `GamesLink` URLs (`bab-widget://lobby?id=&host=`, `game`, `tournament`, `open`) come only from WidgetKit, which hands them to the containing app. The scheme is registered nowhere (`CFBundleURLTypes` stays absent), and anything but the exact form is ignored.
- `.onOpenURL` on both scenes and `MacAppDelegate.application(_:open:)` call `GamesWidgetTaps.open`. A lobby goes through `NewGameTaps`, as a tapped notification does (`docs/claude/ios-screens.md`, Game notifications). `host` is a person in the lobby, which is how a lobby that has started finds its game. A game or tournament only opens the app.
- Small and Lock Screen widgets open their one item; medium's rows are links of their own.

### Looks

- `GamesFace(state:family:look:)` draws a state into the frame it gets, scaled from the 170 pt designs; Dynamic Type grows it as far as everything still fits. The felt (`GamesFelt`) is the widget's `containerBackground`; words keep 4.5:1 on its lightest part.
- Seats are suits, filled when taken and hollow when open; three in Get Your Bid. The count is out of the table's seats, and out of the lobby's capacity once more people are in than the table seats.
- Lobbies with a seat left come first, then full ones, games, tournaments. Small shows the first and counts the rest; medium up to three rows.
- A game takes the biggest score at which the names still fit (`Fit`): names on one line, then a line each. In rows the hand number gives way before a name is cut.
- Tinted and clear widgets and the Lock Screen keep only how solid a thing is: `GamesLook` draws those in white, and names lose the bot's emoji.
- VoiceOver reads each item as one element (`GamesWords.spoken`).

### Testing

- `GamesWidgetTests` covers all of the above without a server. Its pictures: `TEST_RUNNER_BAB_SHOTS=<folder>` with `-only-testing:BABOnlineTests/GamesWidgetTests/testWritesWidgetPicturesWhenAsked` writes every state in every family at the sizes of an iPhone 17e, an iPhone 18 Pro and a Mac, the narrowest widgets, tinted and with large type.
- The keychain test needs a signed test host (a simulator run signs one; `CODE_SIGNING_ALLOWED=NO` skips it). An unsigned app gives the widget no session, so it says "Sign in to see games".
- Signing and profiles for a release: `docs/ios-releases.md`, Archive and upload.
