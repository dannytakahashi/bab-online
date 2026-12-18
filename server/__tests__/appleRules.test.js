/**
 * scripts/check-apple-rules.js: the Apple app's source and project rules (Swift code, the
 * hand-kept Xcode project, the bundled folders, the macOS workflow's triggers). The checkout
 * passes; for each rule, the checkout with one breaking change (an in-memory overlay: a file
 * added, edited or removed) fails that rule and no other, and the allowed forms pass.
 */

const { RULES, runRules, formatProblem, diskTree, overlayTree, memoryTree } = require('../../scripts/check-apple-rules');
const { stripCommentsAndStrings } = require('../../scripts/check-apple-platform');

const APP = 'iOSClient/BABOnline/';
const PBXPROJ = 'iOSClient/BABOnline.xcodeproj/project.pbxproj';
const SCHEME = 'iOSClient/BABOnline.xcodeproj/xcshareddata/xcschemes/BABOnline.xcscheme';

const disk = diskTree();
const read = (rel) => {
    const text = disk.read(rel);
    if (text == null) throw new Error(`${rel} is missing`);
    return text;
};
/** `rel`'s text with `from` (a string or regex) replaced; throws when nothing changes. */
const edit = (rel, from, to) => {
    const text = read(rel);
    const out = text.replace(from, to);
    if (out === text) throw new Error(`${rel}: ${from} not found`);
    return out;
};
/** The problems of the checkout with `changes` applied. */
const problems = (changes) => runRules(overlayTree(disk, changes));
/** The rule ids those problems break, once each. */
const broken = (changes) => [...new Set(problems(changes).map((p) => p.id))];

describe('Apple source and project rules', () => {
    test('the checkout passes every rule', () => {
        const found = runRules(disk);
        expect(found.map(formatProblem)).toEqual([]);
    });

    test('every rule has an id, a one-sentence rule and the doc that explains it', () => {
        const ids = RULES.map((r) => r.id);
        expect(new Set(ids).size).toBe(ids.length);
        for (const r of RULES) {
            expect(r.id).toMatch(/^[a-z0-9-]+$/);
            expect(r.rule.length).toBeGreaterThan(20);
            expect(r.doc).toMatch(/\.md\b/);
        }
    });

    test('a problem prints its file:line, the rule and the doc', () => {
        const [p] = problems({ [`${APP}Views/Bad.swift`]: 'import SwiftUI\n\nlet v = ViewThatFits { EmptyView() }\nfunc f() { x.confirmationDialog("a", isPresented: .constant(true)) {} }\n' });
        const line = formatProblem(p);
        expect(line).toMatch(/^iOSClient\/BABOnline\/Views\/Bad\.swift:4: \[no-confirmation-dialog\] confirmationDialog\. /);
        expect(line).toContain('LeaveAlertPresenter');
        expect(line).toContain('(iOSClient/CLAUDE.md, "iOS lobbies and main room")');
    });

    test('keepStrings keeps the literals and still drops comments, at the same length', () => {
        const src = 'let a = "x // y" // note\n/* "z" */ let b = #"r"#\n';
        const kept = stripCommentsAndStrings(src, { keepStrings: true });
        expect(kept).toHaveLength(src.length);
        expect(kept).toContain('"x // y"');
        expect(kept).toContain('#"r"#');
        expect(kept).not.toContain('note');
        expect(kept).not.toContain('"z"');
        expect(stripCommentsAndStrings(src)).not.toContain('x // y');
    });
});

describe('Swift code rules', () => {
    const add = (rel, body) => ({ [`${APP}${rel}`]: body });

    test('socket-no-reconnect: reconnect() and namespace leave / join fail', () => {
        expect(broken(add('Networking/Bad.swift', 'func f() { manager.reconnect() }\n'))).toEqual(['socket-no-reconnect']);
        expect(broken(add('Networking/Bad.swift', 'func f() {\n    socket.leaveNamespace()\n    socket.joinNamespace()\n}\n'))).toEqual(['socket-no-reconnect']);
        expect(problems({ 'iOSClient/BABOnlineTests/BadTests.swift': 'func t() { m.reconnect() }\n' })).toHaveLength(1);
        // comments, strings and other names pass
        expect(broken(add('Networking/Ok.swift', '// never manager.reconnect()\nlet s = "x.reconnect()"\nfunc f() { forceReconnect(); reconnectAfter(1) }\n'))).toEqual([]);
    });

    test('socket-off-by-id: off(event) fails, off(id:) passes; only SocketService\'s wrapper body is allowed', () => {
        expect(broken(add('Networking/Bad.swift', 'func f() { socket.off("stateSnapshot") }\n'))).toEqual(['socket-off-by-id']);
        expect(broken(add('Networking/Bad.swift', 'func f() { socket?.off(event) }\n'))).toEqual(['socket-off-by-id']);
        expect(broken(add('Networking/Ok.swift', 'func f() { socket.off(id: handler); x.offset(1) }\nfunc off(_ e: String) {}\n'))).toEqual([]);
    });

    test('no-confirmation-dialog', () => {
        expect(broken(add('Views/Bad.swift', 'let v = Text("a")\n    .confirmationDialog("Leave?", isPresented: $show) { }\n'))).toEqual(['no-confirmation-dialog']);
        expect(broken(add('Views/Ok.swift', '/// never .confirmationDialog\nlet s = "confirmationDialog"\n'))).toEqual([]);
    });

    test('sheet-close-in-the-bar: a text Close / Cancel / Done toolbar item fails; the icon and the Mac\'s branch pass', () => {
        const item = (placement, button) => `let t = ToolbarItem(placement: .${placement}) {\n    ${button}\n        .disabled(busy)\n}\n`;
        const fails = (rel, src) => expect(broken(add(rel, src))).toEqual(['sheet-close-in-the-bar']);
        const passes = (rel, src) => expect(broken(add(rel, src))).toEqual([]);
        fails('Views/Admin/Bad.swift', item('cancellationAction', 'Button("Close") { admin.close() }'));
        fails('Views/Admin/Bad.swift', item('cancellationAction', 'Button("Cancel", role: .cancel) { dismiss() }'));
        fails('Views/Admin/Bad.swift', item('confirmationAction', 'Button("Done") { dismiss() }'));
        fails('Views/MainRoom/Bad.swift', item('sheetDone', 'Button("Done", action: close)'));
        fails('Views/MainRoom/Bad.swift', '#if os(iOS)\n' + item('topBarLeading', 'Button("Back") { pop() }') + '#endif\n');
        // every Button in any toolbar item or group, by any title form, in any argument order
        fails('Views/Bad.swift', 'let t = ToolbarItemGroup(placement: .cancellationAction) {\n    Button("Cancel") { x() }\n}\n');
        fails('Views/Bad.swift', item('cancellationAction', 'Button { x() } label: { Text("Close") }'));
        fails('Views/Bad.swift', item('cancellationAction', 'Button(action: x) { Text("Done") }'));
        fails('Views/Bad.swift', item('cancellationAction', 'Button(role: .cancel) { x() } label: {\n        Text("Cancel")\n    }'));
        fails('Views/Bad.swift', 'let v = list.toolbar {\n    Button("Done") { x() }\n}\n');
        fails('Views/Bad.swift', 'let t = ToolbarItem(id: "c", placement: .cancellationAction) {\n    Button("Cancel") { x() }\n}\n');
        fails('Views/Bad.swift', item('cancellationAction', 'HStack {\n        Spacer()\n        Button("Close") { x() }\n    }'));
        fails('Views/Bad.swift', item('cancellationAction', 'Button(String(localized: "Done")) { x() }'));
        // the Mac's branch first: iOS's #else is still read
        fails('Views/Bad.swift', item('sheetDone', '#if os(macOS)\n    Button("Done") { x() }\n    #else\n    Button("Done") { x() }\n    #endif'));
        const found = problems(add('Views/Admin/Bad.swift', item('cancellationAction', 'Button("Close") { x() }'))).find((p) => p.id === 'sheet-close-in-the-bar');
        expect(found).toMatchObject({ line: 2, found: 'a text "Close" in a .cancellationAction toolbar item (SheetCloseButton)' });
        // a commit in the confirmation slot is told the checkmark, not the xmark
        const commit = problems(add('Views/Bad.swift', item('confirmationAction', 'Button("OK") { save() }'))).find((p) => p.id === 'sheet-close-in-the-bar');
        expect(commit.found).toMatch(/if it commits, Button\(role: \.confirm\)/);
        // the icon, an icon-labelled Button, a Mac-only branch or file, a comment, another word, an action in a form row
        passes('Views/Admin/Ok.swift', item('cancellationAction', 'SheetCloseButton(identifier: "admin.close", fallbackTitle: "Close") { admin.close() }'));
        passes('Views/Admin/Ok.swift', item('cancellationAction', 'Button("Close", systemImage: "xmark") { x() }'));
        passes('Views/Admin/Ok.swift', item('cancellationAction', 'Button { x() } label: { Image(systemName: "xmark") }'));
        passes('Views/Admin/Ok.swift', item('cancellationAction', 'Button(action: { print("Done") }) { Label("Close", systemImage: "xmark") }'));
        passes('Views/Admin/Ok.swift', item('confirmationAction', 'Button(role: .confirm) { save() }'));
        passes('Views/Admin/Ok.swift', item('sheetDone', '#if os(iOS)\n    SheetCloseButton(identifier: "players.done") { dismiss() }\n    #else\n    Button("Done") { dismiss() }\n    #endif'));
        passes('Views/Admin/Ok.swift', '#if os(macOS)\n' + item('cancellationAction', 'Button("Cancel") { dismiss() }') + '#endif\n');
        passes('Views/Admin/Ok+macOS.swift', '#if os(macOS)\n' + item('cancellationAction', 'Button("Cancel") { dismiss() }') + '#endif\n');
        passes('Views/Admin/Ok.swift', `// never ${item('cancellationAction', 'Button("Close") {}').replace(/\n/g, ' ')}\n`);
        passes('Views/Admin/Ok.swift', item('confirmationAction', 'Button("Save") { save() }'));
        passes('Views/Admin/Ok.swift', 'let s = Section {\n    Button("Cancel") { dismiss() }\n}\n');
        // not bar items: the keyboard's Done, a Menu's rows, an alert a toolbar button presents
        passes('Views/Ok.swift', item('keyboard', 'Button("Done") { focused = false }'));
        passes('Views/Ok.swift', 'let v = list.toolbar {\n    Menu {\n        Button("Cancel") { x() }\n    } label: { Image(systemName: "ellipsis") }\n}\n');
        passes('Views/Ok.swift', item('primaryAction', 'Button { y() } label: { Image(systemName: "trash") }\n        .alert("Delete?", isPresented: $asking) {\n            Button("Cancel", role: .cancel) {}\n        }'));
    });

    test('navigation-stack-on-mac: NavigationView only where macOS does not compile', () => {
        expect(broken(add('Views/Bad.swift', 'var body: some View { NavigationView { list } }\n'))).toEqual(['navigation-stack-on-mac']);
        expect(broken(add('Views/Bad.swift', '#if os(iOS) || os(macOS)\nlet v = NavigationView { x }\n#endif\n'))).toEqual(['navigation-stack-on-mac']);
        expect(broken(add('Views/Ok.swift', '#if os(macOS)\nlet v = NavigationStack { x }\n#else\nlet v = NavigationView { x }\n#endif\n#if os(iOS)\nlet w = NavigationView { y }\n#endif\n'))).toEqual([]);
    });

    test('mac-app-commands-inside-inject: before .inject(graph), on ContentView, in the macOS scene', () => {
        const app = `${APP}BABOnlineApp.swift`;
        expect(broken({ [app]: edit(app, /(\.macAppCommands\(\))(\s*)(\.inject\(graph\))/, '$3$2$1') })).toEqual(['mac-app-commands-inside-inject']);
        expect(broken({ [app]: edit(app, /\.macAppCommands\(\)/, '') })).toEqual(['mac-app-commands-inside-inject']);
        expect(broken({ [app]: null })).toContain('mac-app-commands-inside-inject');
    });

    test('pasteboard-through-platform: pasteboard writes only in Platform/Pasteboard*.swift', () => {
        expect(broken(add('Views/Admin/Bad+macOS.swift', 'func copy(_ s: String) { NSPasteboard.general.setString(s, forType: .string) }\n'))).toEqual(['pasteboard-through-platform']);
        expect(broken(add('Views/Admin/Bad.swift', 'func copy(_ s: String) { UIPasteboard.general.string = s }\n'))).toEqual(['pasteboard-through-platform']);
        expect(broken(add('Views/Admin/Bad.swift', 'func copy(_ b: NSPasteboard) { b.clearContents() }\n'))).toEqual(['pasteboard-through-platform']);
        expect(broken(add('Platform/Pasteboard+extra.swift', 'func copy(_ s: String) { NSPasteboard.general.setString(s, forType: .string) }\n'))).toEqual([]);
        // a default argument that only hands the board to copySecret passes
        expect(broken(add('Views/Admin/Ok+macOS.swift', 'struct S { var board: NSPasteboard = .general }\n'))).toEqual([]);
    });

    test('cut-draw-through-emitter: the cut draw is sent only by TournamentEmitter', () => {
        expect(broken(add('Views/Tournament/Bad.swift', 'func f() { socket.emit(SocketEvents.Client.cutForABuckDraw, []) }\n'))).toEqual(['cut-draw-through-emitter']);
        expect(broken(add('Views/Tournament/Bad.swift', 'func f() { socket.emit("cutForABuckDraw", []) }\n'))).toEqual(['cut-draw-through-emitter']);
        expect(broken(add('Views/Tournament/Ok.swift', '// SocketEvents.Client.cutForABuckDraw\nfunc f() { TournamentEmitter.cutForABuckDraw(round: 1, slot: nil) }\n'))).toEqual([]);
        expect(broken(add('Debug/UIFixture+cut.swift', 'func f(e: String) { if e == SocketEvents.Client.cutForABuckDraw {} }\n'))).toEqual([]);
    });

    test('voice-room-change-from-socket: changeRoom only from Networking/Handlers/', () => {
        expect(broken(add('Views/Tournament/Bad.swift', 'let v = Text("a").onAppear { VoiceChatManager.shared.changeRoom() }\n'))).toEqual(['voice-room-change-from-socket']);
        expect(broken(add('Networking/Handlers/Ok.swift', 'func on() { voice().changeRoom(keepSfuFor: nil) }\n'))).toEqual([]);
    });

    test('one-main-window: no WindowGroup and one ContentView in code macOS compiles', () => {
        const bad = '#if os(macOS)\nstruct Second: Scene {\n    var body: some Scene { WindowGroup { ContentView() } }\n}\n#endif\n';
        const found = problems(add('App/Second+macOS.swift', bad)).filter((p) => p.id === 'one-main-window');
        expect(found.map((p) => p.found)).toEqual([
            'WindowGroup in code macOS compiles',
            expect.stringMatching(/^a second ContentView\( in code macOS compiles \(first: iOSClient\/BABOnline\/[^:]+:\d+\)$/),
        ]);
        expect(broken(add('App/Ok.swift', '#if os(iOS)\nstruct S: Scene { var body: some Scene { WindowGroup { ContentView() } } }\n#endif\n'))).toEqual([]);
    });

    test('turn-notifications-one-path: one notification request, the id and the settings keys pinned', () => {
        expect(broken(add('State/Bad+macOS.swift', 'let r = UNNotificationRequest(identifier: "x", content: c, trigger: nil)\n'))).toEqual(['turn-notifications-one-path']);
        const settings = `${APP}State/MacSettings.swift`;
        expect(broken({ [settings]: edit(settings, '"macBouncesOnTurn"', '"bouncesOnTurn"') })).toEqual(['turn-notifications-one-path']);
        expect(broken({ [settings]: edit(settings, '"macNotifiesOnTurn"', '"notifiesOnTurn"') })).toEqual(['turn-notifications-one-path']);
        const attention = `${APP}Platform/TurnAttention+macOS.swift`;
        expect(broken({ [attention]: edit(attention, '"bab.turn"', '"bab.other"') })).toEqual(['turn-notifications-one-path']);
    });

    test('game-screens-lobby-link: GameScreen and GameEndView never take LobbyState as an environment object', () => {
        const end = `${APP}Views/Game/GameEndView.swift`;
        expect(broken({ [end]: edit(end, /(@Environment\(\\\.lobbyStateLink\))/, '@EnvironmentObject var lobbyState: LobbyState\n    $1') })).toEqual(['game-screens-lobby-link']);
        const game = `${APP}Views/Game/GameContainerView.swift`;
        expect(broken({ [game]: edit(game, /(@Environment\(\\\.lobbyStateLink\))/, '@EnvironmentObject private var lobby:\n        LobbyState\n    $1') })).toEqual(['game-screens-lobby-link']);
        expect(broken({ [end]: null })).toContain('game-screens-lobby-link');
        // another view may, and a comment never counts
        expect(broken(add('Views/GameLobby/Ok.swift', 'struct V: View { @EnvironmentObject var lobbyState: LobbyState }\n'))).toEqual([]);
    });

    test('lobby-header-no-view-that-fits', () => {
        const header = `${APP}Views/GameLobby/LobbyHeaderView.swift`;
        expect(broken({ [header]: `${read(header)}\nlet v = ViewThatFits { EmptyView() }\n` })).toEqual(['lobby-header-no-view-that-fits']);
        expect(broken({ [header]: `${read(header)}\n// ViewThatFits leaks frames\n` })).toEqual([]);
    });
});

describe('bundled files', () => {
    test('app-folder-ships: only app file types under BABOnline/', () => {
        expect(broken({ [`${APP}NOTES.md`]: '# notes\n' })).toEqual(['app-folder-ships']);
        expect(broken({ [`${APP}Debug/run.sh`]: 'echo\n', [`${APP}Makefile`]: 'all:\n' })).toEqual(['app-folder-ships']);
        expect(problems({ [`${APP}Debug/run.sh`]: 'echo\n', [`${APP}Makefile`]: 'all:\n' })).toHaveLength(2);
        expect(broken({ [`${APP}Resources/extra.json`]: '{}\n', 'iOSClient/NOTES.md': '# notes\n' })).toEqual([]);
    });

    test('unique-bundle-basenames: a test folder\'s non-Swift basenames, and each target\'s .swift basenames', () => {
        const fixture = disk.tracked().find((f) => f.startsWith('iOSClient/BABOnlineTests/') && f.endsWith('.json'));
        expect(fixture).toBeTruthy();
        const base = fixture.slice(fixture.lastIndexOf('/') + 1);
        const found = problems({ [`iOSClient/BABOnlineTests/Other/${base}`]: '{}\n' });
        expect(found.map((p) => [p.id, p.file, p.found])).toEqual([
            ['unique-bundle-basenames', `iOSClient/BABOnlineTests/Other/${base}`, `same basename as ${fixture}`],
        ]);
        // another target's bundle is separate
        expect(broken({ [`iOSClient/BABOnlineUITests/${base}`]: '{}\n' })).toEqual([]);
        expect(broken({ [`${APP}Views/Extra/ContentView.swift`]: 'struct X {}\n' })).toEqual(['unique-bundle-basenames']);
    });

    test('no-screenshots-in-repo', () => {
        expect(broken({ 'iOSClient/shots/open-kept-bots-s12-screen0-1320x2868.png': 'x' })).toEqual(['no-screenshots-in-repo']);
        expect(broken({ 'iOSClient/run.xcresult/Info.plist': 'x' })).toEqual(['no-screenshots-in-repo']);
        expect(broken({ 'docs/screen-layout.png': 'x' })).toEqual([]);
    });

    test('untracked files: Swift is read, the layout rules read only tracked files', () => {
        const base = memoryTree({});
        const tree = {
            tracked: () => [],
            files: () => [`${APP}Views/Bad.swift`, `${APP}NOTES.md`],
            read: (rel) => (rel.endsWith('.swift') ? 'let v = ViewThatFits { x }\n.confirmationDialog("a")\n' : '# notes\n'),
        };
        expect(base.files()).toEqual([]);
        const ids = runRules(tree, RULES.filter((r) => ['no-confirmation-dialog', 'app-folder-ships'].includes(r.id))).map((p) => p.id);
        expect(ids).toEqual(['no-confirmation-dialog']);
    });
});

describe('Xcode project, scheme and plans', () => {
    test('mac-native-targets-only: no Catalyst, no Designed for iPad, no macOS-only target, the Mac Debug bundle id', () => {
        expect(broken({ [PBXPROJ]: edit(PBXPROJ, 'SUPPORTS_MACCATALYST = NO;', 'SUPPORTS_MACCATALYST = YES;') })).toEqual(['mac-native-targets-only']);
        expect(broken({ [PBXPROJ]: edit(PBXPROJ, /^\t+SUPPORTS_MAC_DESIGNED_FOR_IPHONE_IPAD = NO;\n/gm, '') })).toEqual(['mac-native-targets-only']);
        expect(broken({ [PBXPROJ]: edit(PBXPROJ, '"com.bab-online.BABOnline.dev"', '"com.bab-online.BABOnline"') })).toEqual(['mac-native-targets-only']);
        expect(broken({ [PBXPROJ]: edit(PBXPROJ, 'SDKROOT = auto;', 'SDKROOT = macosx;') })).toEqual(['mac-native-targets-only']);
    });

    test('info-plist-not-a-resource: Info.plist in the BABOnline target\'s membershipExceptions; no XcodeGen spec', () => {
        expect(broken({ [PBXPROJ]: edit(PBXPROJ, /^\t+Info\.plist,\n/m, '') })).toEqual(['info-plist-not-a-resource']);
        expect(broken({ 'iOSClient/project.yml': 'name: BABOnline\n' })).toEqual(['info-plist-not-a-resource']);
    });

    test('one-version-everywhere: one MARKETING_VERSION and one CURRENT_PROJECT_VERSION; Info.plist reads them', () => {
        const build = read(PBXPROJ).match(/CURRENT_PROJECT_VERSION = (\d+);/)[1];
        const bumpedOnce = edit(PBXPROJ, `CURRENT_PROJECT_VERSION = ${build};`, `CURRENT_PROJECT_VERSION = ${Number(build) + 1};`);
        const found = problems({ [PBXPROJ]: bumpedOnce });
        expect(found.length).toBeGreaterThan(0);
        expect(new Set(found.map((p) => p.id))).toEqual(new Set(['one-version-everywhere']));
        expect(found[0].found).toMatch(/CURRENT_PROJECT_VERSION = \d+, not \d+/);
        // the same number everywhere passes
        expect(broken({ [PBXPROJ]: read(PBXPROJ).split(`CURRENT_PROJECT_VERSION = ${build};`).join(`CURRENT_PROJECT_VERSION = ${Number(build) + 1};`) })).toEqual([]);
        expect(broken({ [PBXPROJ]: edit(PBXPROJ, /MARKETING_VERSION = ([\d.]+);/, 'MARKETING_VERSION = 9.9.9;') })).toEqual(['one-version-everywhere']);
        const plist = `${APP}Info.plist`;
        expect(broken({ [plist]: edit(plist, '$(CURRENT_PROJECT_VERSION)', build) })).toEqual(['one-version-everywhere']);
    });

    test('mac-ui-plan-lock: only the macOS UI plan sets TEST_RUNNER_BAB_MAC_UI, and it is never the default', () => {
        const unitPlan = 'iOSClient/BABOnline.xctestplan';
        const json = JSON.parse(read(unitPlan));
        json.defaultOptions = json.defaultOptions || {};
        json.defaultOptions.environmentVariableEntries = [{ key: 'TEST_RUNNER_BAB_MAC_UI', value: '1' }];
        expect(broken({ [unitPlan]: JSON.stringify(json, null, 2) })).toEqual(['mac-ui-plan-lock']);
        const macPlan = 'iOSClient/BABOnlineUI-macOS.xctestplan';
        expect(broken({ [macPlan]: edit(macPlan, '"TEST_RUNNER_BAB_MAC_UI"', '"TEST_RUNNER_BAB_MAC_UI_AT_KEYBOARD"') })).toEqual(['mac-ui-plan-lock']);
        const swapped = read(SCHEME)
            .replace(/(reference = "container:BABOnline\.xctestplan")\s*default = "YES">/, '$1>')
            .replace(/(reference = "container:BABOnlineUI-macOS\.xctestplan")>/, '$1\n            default = "YES">');
        expect(swapped).not.toBe(read(SCHEME));
        expect(broken({ [SCHEME]: swapped })).toEqual(['mac-ui-plan-lock']);
        expect(broken({ [SCHEME]: edit(SCHEME, '</TestPlans>', '</TestPlans>\n      <EnvironmentVariables><EnvironmentVariable key = "BAB_MAC_UI" value = "1" isEnabled = "YES"/></EnvironmentVariables>') })).toEqual(['mac-ui-plan-lock']);
    });

    test('mac-ci-never-on-push: a macOS workflow runs on pull requests and by hand only', () => {
        const wf = '.github/workflows/apple.yml';
        expect(broken({ [wf]: edit(wf, /^on:\n/m, 'on:\n  push:\n    branches: [main]\n') })).toEqual(['mac-ci-never-on-push']);
        expect(broken({ [wf]: edit(wf, /^on:\n/m, "on:\n  schedule:\n    - cron: '0 6 * * *'\n") })).toEqual(['mac-ci-never-on-push']);
        const inline = 'name: Mac\non: [push, pull_request]\njobs:\n  build:\n    runs-on: macos-26\n';
        expect(broken({ '.github/workflows/mac.yml': inline })).toEqual(['mac-ci-never-on-push']);
        // an Ubuntu workflow may run on push; a key named push deeper in the block is not a trigger
        expect(broken({ '.github/workflows/lint.yml': 'on:\n  push:\njobs:\n  a:\n    runs-on: ubuntu-latest\n' })).toEqual([]);
        expect(broken({ '.github/workflows/mac.yml': 'on:\n  pull_request:\n    paths:\n      - push\njobs:\n  a:\n    runs-on: xcode-27\n' })).toEqual([]);
    });
});
