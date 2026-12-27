# The games widget

Never auto-loaded: open it for the widget extension (`iOSClient/BABOnlineWidget/`), `BABOnline/GamesWidget/`, `State/GamesWidgetReloader.swift`, the shared keychain group or POST `/api/widget/games` on the client's side. Rules every session needs are in `iOSClient/CLAUDE.md`; this file holds the detail. Keep it current in present tense; history goes in PR bodies.

## Games widget

One widget, "Games" (`GamesWidgetKind.games`; widgets already placed are lost if the kind changes): open lobbies, games in progress and tournaments. Families: small, medium and large everywhere, extra large on iPad and the Mac (one list for all of iOS: an iPhone leaves it out by itself), the Lock Screen's rectangle and line on iOS only.

### Target and files

- `BABOnlineWidget` is one app-extension target for iOS (17.0) and the Mac (26.0), embedded in the app's PlugIns on both. Bundle id: the app's plus `.Widget` (`com.bab-online.BABOnline.Widget`; a Mac Debug build `com.bab-online.BABOnline.dev.Widget`). Its `MARKETING_VERSION` / `CURRENT_PROJECT_VERSION` equal the app's (`GamesWidgetTests` compares every configuration in the project).
- `iOSClient/BABOnlineWidget/` (synchronized with the widget target) holds what only the extension has: the `@main` bundle and `GamesPushHandler` (`BABOnlineWidget.swift`), `GamesProvider.swift`, `WidgetPlatformColor.swift` (stands in for the app's `PlatformColor`, which uses API an extension may not), `Info.plist` and the two entitlements files.
- `iOSClient/BABOnline/GamesWidget/` is compiled into the app AND the widget, so the unit tests reach it: `GamesList` (models, decoding), `GamesFetch`, `GamesLoader` (timeline, kept files), `GamesWidgetSession` (keychain item), `GamesLink`, `GamesWords`, `GamesLayout` (what is a poster or a row in large and extra large, and its sizes), `GamesWidgetViews`. The widget target takes these files and `Generated/Theme.swift` through the BABOnline folder's exception set for that target: a new file there needs a line in the set. Nothing in them may use UIKit, AppKit, SocketIO or WebRTC (`APPLICATION_EXTENSION_API_ONLY`).
- The app's own half is `State/GamesWidgetReloader.swift` (`GamesWidgetReloader`, `GamesWidgetTaps`). The extension bundle has no resources and calls no required-reason API (files, not `UserDefaults`), so it has no privacy manifest.

### Reading the list

- `GamesFetch`: POST `/api/widget/games` with `Authorization: Bearer <session token>` and `{username, push?}`; `contract/widget/games-v1.json` is the answer both sides test against. 10 s, no cookies or cache, no redirects, to https or a server on this machine only. Nothing logs the request.
- 200 is a list; 401 is signed out; anything else (400, 429, 503, a page that is not ours) is a failed read.
- `GamesList.from` drops a row it cannot read, never the list, and ignores unknown fields. `sides` has two entries (seats 1 and 3, then 2 and 4), or one per seat in Get Your Bid.
- Widgets that ask while a read for the same session and push token is under way, or within a second of its answer, share it (`GamesSharedFetch`). A read with another token is one of its own, so a token WidgetKit has just given always reaches the server.

### Ages

- `GamesTimeline.of`: the list now; from 30 minutes after it was read, the same with a clock and the time it was read; from 2 hours, the four suits and "Open BAB to check". The next read is asked for in 15 minutes, 20 when nothing is on (the system reads later than asked, and an empty list should be read again before it is marked), 30 when signed out.
- The last answer is kept in the extension's container (`GamesWidgetFiles`, with its account, server and time). A failed read shows it at its real age. Another account never sees it; a sign-out or 401 deletes it and shows "Sign in to see games".
- A keychain that cannot be read yet (before the first unlock) is a failed read, not a sign-out.

### Credentials

- One keychain item holds `{username, sessionToken, server}`: service `com.bab-online.widget-session`, account the app's bundle id (a Mac Debug build and the App Store's app never read each other's), access group `9SYNY7K2HE.com.bab-online.shared`, `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`, the data protection keychain on the Mac. Failures are silent.
- `AuthState.shareWithWidget()` writes or removes it, from `saveCredentials`, `clearCredentials` and a restore that worked (which saves nothing, so an account signed in since before the widget gets its item there).
- The app's own two items (service `com.bab-online.auth`) are untouched. `keychain-access-groups` lists the app's own group FIRST: new items without a group go to the first one, and the saved session is there. The app's queries name no group, so the widget's item must never use the app's service.
- No app group: this item is all the two share.

### Refreshes

- From iOS 26 and macOS 26 the server pushes when the list changes: `GamesPushHandler` keeps the token and asks for a reload, and every read sends the token WidgetKit has (`push`, `sandbox` in Debug and `production` in Release, as the app's own registration). Below that the timeline and the app's reloads are all there is.
- `GamesWidgetReloader` (attached in `AppGraph.setupSocket()`, so never in tests or UI fixtures) asks for a reload 0.5 s after the session's copy changed, 3 s after the main room's lists last changed in a way the widget shows (`Shown`: as many first items as the largest family has rows, `GamesFamily.mostRows`, and how many of each kind; not who watches), and at once when the app goes to the background. While the app is not in front (a Mac's main room behind other windows) list changes ask at most every 2 minutes, the last one always: only a front app's reloads are free of the system's daily allowance.

### Taps

- `GamesLink` URLs (`bab-widget://lobby?id=&host=`, `game`, `tournament`, `open`) are what WidgetKit hands to the containing app. The scheme is registered nowhere (`CFBundleURLTypes` stays absent), so no page and no other iOS app can open one; on the Mac a program running there can hand any app a URL, so a link never does more than a tapped notification does. Anything but the exact form is ignored.
- `.onOpenURL` on both scenes and `MacAppDelegate.application(_:open:)` call `GamesWidgetTaps.open`: on the Mac the first gets the click that launches the app, the second every click while it runs, never both. A lobby goes through `NewGameTaps`, as a tapped notification does (`docs/claude/ios-screens.md`, Game notifications). `host` is a person in the lobby, which is how a lobby that has started finds its game. A game or tournament only opens the app.
- Small and Lock Screen widgets open their one item. In medium, large and extra large each of several items is a link of its own, and a tap between them opens the app (`GamesFamily.link`).

### Looks

- `GamesFace(state:family:look:)` draws a state into the frame it gets, scaled from the family's design (`GamesFamily.design`; `GamesScale`: `k` for suits and big scores, `t` for words). Dynamic Type grows the words as far as the frame has room, the suits only where they stay on their line; with large type there are fewer rows and more is counted (`GamesFamily.rows`: medium 3 or 2, large 7 or 5, extra large 14 or 10). No word is under 11 pt.
- The felt (`GamesFelt`) is the widget's `containerBackground`. From iOS 26 the system lays white over it (12.5 % at the top to 5 % at the bottom, measured on a simulator's Home Screen, the same in light and dark: `GamesGlass`), so there the felt is drawn that much darker and what is seen is the felt of the design; words keep 4.5:1 on its lightest part as seen. The Mac does the same (measured on macOS 27.2). `GamesWidgetPictures` draws the white too, so its pictures look like a Home Screen.
- Seats are suits, filled when taken and hollow when open; three in Get Your Bid. The count is out of the table's seats, and out of the lobby's capacity once more people are in than the table seats.
- Lobbies with a seat left come first, then full ones, games, tournaments. Small shows the first and counts the rest.
- **Every size but the Lock Screen's measures, then builds one view.** `GamesRuler` gives the widths SwiftUI draws (CoreText, each Text rounded up to a pixel; `Names` is a Text for each name, joint and tail, so `names` adds theirs up). In small and medium `Fit.first` and `GamesScale.fitting` choose by it; in large and extra large `GamesLayout` plans and `LargeFace` draws the plan. Never try sizes as views (`ViewThatFits`): each candidate is built and kept, times the rows and the text sizes, which took the extension to 60 MB in small and medium and would take hundreds in large, and an extension is killed at about 30. What still tries views is small enough: notices, and small's and medium's lobbies, tournaments and rows, at up to four text sizes (`Tallest`), and the Lock Screen.
- Lines are `Hairline`. An iPad draws a widget on its Home Screen up to 15 % smaller than it was laid out, so a line of one pixel (0.5 pt) is rounded away there at one place in eight, and no picture shows it: only a real Home Screen does.
- One form for everything on (`GamesFamily.posters`). Posters: one or two in large; one, two or three (a column each) or four (two by two) in extra large. They try the same sizes, so their scores match, and a lobby's count is no larger than the scores next to it. In a tall space a game's sides stand one under the other (`GamesPosterSize.tall`). A pair takes two lines only where it does not fit on one; the other pairs keep one, at the foot of the same height, so scores stay level. Three names too long to stand side by side become a line each in both halves.
- More items are rows, all of one size and height (`GamesRows`; `GamesFamily.rowSizes`: the fewer, the bigger). Extra large has two columns, the first with the odd one (`GamesFamily.columns`); the shorter of two short columns shares its whole height.
- What gives way in rows, in this order: names get up to 15 % smaller and a pair that still does not fit takes a line for each name; then the rows' size, with the hand beside the scores in every game or under them in every game; the hand of a game with long names; the names down to 11 pt; only then is a name cut. A pair that is on one line in normal text stays on one in larger text: the rows are then smaller. A lobby's long name takes two lines before it gets smaller, and is never smaller than the line under it.
- A name that is too long even at the smallest size is cut and makes nothing else smaller, in rows and posters. In a poster a long title takes two lines where the height has room for them.
- Get Your Bid is a name over its score in columns, in posters and rows, where each name and each score fits its share of the width; a line for each player is what is left where columns would cut a name.
- In small and medium a game takes the biggest score at which the names still fit (`Fit`): names on one line, then a line each. A long name gets up to 15 % smaller before it is cut, and the slash or comma after it is never cut (`Names`). On small, the line under both teams holds the hand and, at the right, the age, what else is on or who watches: never beside a team's score, where it would read as that team's.
- The line above the clock names every side, else the first team before both scores, else gives the hand and the scores. Medium's rows are the exception to the order above: with three players' long names in one row the hand stays and the names are cut.
- Tinted and clear widgets and the Lock Screen keep only how solid a thing is: `GamesLook` draws those in white, and names lose the bot's emoji. On the Mac names are not accentable (`accentedNames`): in a greyed widget an accented group or a cut name comes out as dim as secondary text. The suits are accented one by one for the same reason.
- VoiceOver reads each item as one element (`GamesWords.spoken`).

### Testing

- `GamesWidgetTests` covers all of the above without a server. Its pictures: `TEST_RUNNER_BAB_SHOTS=<folder>` with `-only-testing:BABOnlineTests/GamesWidgetTests/testWritesWidgetPicturesWhenAsked` writes every state in every family at the sizes of an iPhone 17e, an iPhone 18 Pro, an iPad Air 11 (large and extra large) and a Mac, the narrowest widgets, tinted and with large type. `GamesWidgetPictures.several` adds states with many items for large and extra large; `heaviest(n)` is `n` things with every name 20 characters long, for the budget test (time, words measured, and the memory at once while one widget is drawn, read from another thread).
- What is drawn is checked against the plan: `testTheRulerMeasuresWhatIsDrawn` (widths to the pixel, 2x and 3x), `testWhatIsDrawnFitsItsPlan` (each poster's and row's paint, random things on), `testEachItemSpeaksAndOpensItself` (a hosted face's elements and links).
- A test process shows only a part of the extension's memory, so `testOnlySmallThingsAreTriedAsViews` also counts where views are tried. The extension's real peak: place the widget (hold the app's icon on a Home Screen and pick a size), kill `BABOnlineWidget`, open the app and then another one, and run `vmmap --summary <pid of BABOnlineWidget>` (`Physical footprint (peak)`; 14 MB with nothing drawn, 17 to 24 MB on an iPad simulator, 24 for a large widget with 15 long-named things on).
- The keychain test needs a signed test host (a simulator run signs one; `CODE_SIGNING_ALLOWED=NO` skips it). An unsigned app gives the widget no session, so it says "Sign in to see games".
- Signing and profiles for a release: `docs/ios-releases.md`, Archive and upload.
