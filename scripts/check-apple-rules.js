#!/usr/bin/env node
/**
 * The Apple app's source and project rules that a text check can hold, so the docs need not
 * say them twice: Swift code rules (comments and strings not read; a few read named string
 * literals), the hand-kept Xcode project (project.pbxproj, the scheme, the test plans,
 * Info.plist), the files the synchronized folders bundle, and the macOS workflows' triggers.
 * Each rule names the doc that explains it. The platform rule (UIKit / AppKit / iOS-only API)
 * is check-apple-platform.js; this script reuses its comment and string stripper. Team labels
 * in the app's strings are contract/__tests__/teamLabels.test.js's.
 *
 * Swift files are the checkout's (tracked and untracked, ignored files left out); the file
 * layout rules read only tracked files (`git ls-files`), so a local .DS_Store or screenshot
 * never fails. Runs in CI (ci.yml) on Ubuntu, before any macOS build.
 *
 *   node scripts/check-apple-rules.js          run every rule; exit 1 and list each problem
 *   node scripts/check-apple-rules.js --list   list the rules
 */
const fs = require('fs');
const path = require('path');
const { execFileSync } = require('child_process');
const { stripCommentsAndStrings, excludedLines } = require('./check-apple-platform');

const ROOT = path.join(__dirname, '..');
const APP = 'iOSClient/BABOnline/';
const TEST_DIRS = ['iOSClient/BABOnlineTests/', 'iOSClient/BABOnlineUITests/'];
const PBXPROJ = 'iOSClient/BABOnline.xcodeproj/project.pbxproj';
const INFO_PLIST = 'iOSClient/BABOnline/Info.plist';
const APP_TARGET = 'BABOnline';
const MAC_UI_PLAN = 'BABOnlineUI-macOS.xctestplan';

// ---------------------------------------------------------------- trees

/** Every file under `dir` (relative to `root`), skipping .git and node_modules. */
function walk(root, dir = '') {
    return fs.readdirSync(path.join(root, dir), { withFileTypes: true }).flatMap((e) => {
        const rel = dir ? `${dir}/${e.name}` : e.name;
        if (e.isDirectory()) return e.name === '.git' || e.name === 'node_modules' ? [] : walk(root, rel);
        return e.isFile() ? [rel] : [];
    });
}

/**
 * The checkout at `root`: `tracked()` lists `git ls-files` (the index), `files()` adds the
 * untracked files git does not ignore; `read(rel)` is the file's text or null.
 */
function diskTree(root = ROOT) {
    const git = (args) => execFileSync('git', ['-C', root, 'ls-files', '-z', ...args], { maxBuffer: 64 * 1024 * 1024 })
        .toString().split('\0').filter(Boolean)
        .filter((rel) => fs.existsSync(path.join(root, rel)));
    let tracked;
    let all;
    try {
        tracked = git(['--cached']);
        all = [...new Set([...tracked, ...git(['--others', '--exclude-standard'])])].sort();
    } catch {
        tracked = walk(root).sort();
        all = tracked;
    }
    return {
        tracked: () => tracked,
        files: () => all,
        read: (rel) => { try { return fs.readFileSync(path.join(root, rel), 'utf8'); } catch { return null; } },
    };
}

/** A tree from `{ rel: text }` (every file tracked). */
function memoryTree(map) {
    const files = Object.keys(map).filter((k) => map[k] != null).sort();
    return { tracked: () => files, files: () => files, read: (rel) => (map[rel] == null ? null : map[rel]) };
}

/** `base` with some files replaced (`{ rel: text }`) or removed (`{ rel: null }`). */
function overlayTree(base, changes) {
    const files = (list) => [...new Set([...list.filter((f) => !(f in changes)), ...Object.keys(changes).filter((f) => changes[f] != null)])].sort();
    return {
        tracked: () => files(base.tracked()),
        files: () => files(base.files()),
        read: (rel) => (rel in changes ? changes[rel] : base.read(rel)),
    };
}

// ---------------------------------------------------------------- Swift views

/**
 * One Swift source three ways, each the same length with line breaks kept: `code` (comments
 * and strings blanked), `kept` (comments blanked, strings kept) and `literals` (only the
 * string literals' text, quotes included; code becomes \u0001, spaces stay spaces).
 */
function swiftViews(source) {
    const code = stripCommentsAndStrings(source);
    const kept = stripCommentsAndStrings(source, { keepStrings: true });
    let literals = '';
    for (let i = 0; i < code.length; i += 1) {
        const k = kept[i];
        if (k !== code[i]) literals += k;
        else literals += k === '\n' || k === ' ' ? k : '\u0001';
    }
    return { code, kept, literals };
}

/** Views by source text, so trees that share a file (an overlay of the checkout) strip it once. */
const viewCache = new Map();
/** The Swift views of `rel` in `tree`, or null when it is missing. */
function views(tree, rel) {
    const source = tree.read(rel);
    if (source == null) return null;
    if (!viewCache.has(source)) viewCache.set(source, swiftViews(source));
    return viewCache.get(source);
}

const lineAt = (text, index) => text.slice(0, index).split('\n').length;
const swiftUnder = (tree, prefixes) => tree.files().filter((f) => f.endsWith('.swift') && prefixes.some((p) => f.startsWith(p)));

/**
 * The matches of `re` (a global regex) in the Swift files under `prefixes`, read in `view`
 * ('code', 'kept' or 'literals'): [{ file, line, text }]. `allow(file, hit)` drops a match;
 * `macOSOnly` keeps only lines native macOS compiles.
 */
function swiftMatches(tree, { prefixes, re, view = 'code', allow, macOSOnly = false }) {
    return swiftUnder(tree, prefixes).flatMap((file) => {
        const v = views(tree, file);
        const text = v[view];
        if (macOSOnly && !v.macExcluded) v.macExcluded = excludedLines(v.code, 'macOS');
        const excluded = macOSOnly ? v.macExcluded : null;
        const hits = [];
        re.lastIndex = 0;
        let m;
        while ((m = re.exec(text))) {
            if (m[0].length === 0) re.lastIndex += 1;
            const line = lineAt(text, m.index);
            if (!v.codeLines) v.codeLines = v.code.split('\n');
            const lineText = v.codeLines[line - 1].trim();
            const hit = { file, line, text: m[0].replace(/\s+/g, ' ').trim(), lineText };
            if (excluded && excluded[line - 1]) continue;
            if (allow && allow(file, hit)) continue;
            hits.push(hit);
        }
        return hits;
    });
}

// ---------------------------------------------------------------- Swift toolbars

/** The index of the bracket that closes the one at `open` in `code` (strings and comments blanked), or -1. */
function closingBracket(code, open) {
    const pair = { '(': ')', '{': '}', '[': ']' }[code[open]];
    let depth = 0;
    for (let i = open; i < code.length; i += 1) {
        if (code[i] === code[open]) depth += 1;
        else if (code[i] === pair && (depth -= 1) === 0) return i;
    }
    return -1;
}

/** The first non-space index at or after `i`. */
const skipSpace = (text, i) => { while (i < text.length && /\s/.test(text[i])) i += 1; return i; };

/** Toolbar placements whose items are a sheet's bar buttons (the keyboard's, the bottom bar's and the title's are not). */
const BAR_PLACEMENTS = new Set(['cancellationAction', 'confirmationAction', 'destructiveAction', 'sheetDone', 'topBarLeading', 'topBarTrailing',
    'barLeading', 'barTrailing', 'navigationBarLeading', 'navigationBarTrailing', 'primaryAction', 'navigation', 'automatic']);
/** A dismiss or finish word as a toolbar button's title. */
const CLOSE_WORD = /"(Close|Cancel|Done|Back|Dismiss|OK)"/;

/**
 * The toolbar Buttons titled by a word (CLOSE_WORD) in one Swift file's views: [{ line, word,
 * placement }]. Reads every `.toolbar { … }` body: the items placed in it directly
 * (`automatic`) and each `ToolbarItem(…)` / `ToolbarItemGroup(…)` body with its placement (any
 * argument order). In a body, every Button: its title argument (`Button("Done")`,
 * `Button(String(localized: "Done"))`) or its label closure (`label: { Text("Close") }`,
 * `Button(action: x) { Text("Done") }`). A label with an image (`systemImage:`, `Image(`,
 * `Label(`) is an icon. Buttons in a Menu, or in an alert / dialog / sheet / popover a toolbar
 * item presents, are not bar items.
 */
function toolbarTextButtons(v) {
    const { code, kept } = v;
    const hits = [];
    const seen = new Set();
    // where Buttons are not bar items: a Menu's content and label, a presented surface's closures
    const nested = [];
    const nestedRe = /\bMenu\b|\.(?:alert|confirmationDialog|sheet|popover|fullScreenCover)\b/g;
    let n;
    while ((n = nestedRe.exec(code))) {
        let i = skipSpace(code, n.index + n[0].length);
        if (code[i] === '(') i = skipSpace(code, closingBracket(code, i) + 1);
        // the trailing closures: `{ … }`, then any `name: { … }`
        while (i > 0 && i < code.length) {
            const label = /^\w+\s*:\s*\{/.exec(code.slice(i, i + 40));
            if (label) i += label[0].length - 1;
            if (code[i] !== '{') break;
            const end = closingBracket(code, i);
            if (end < 0) break;
            nested.push([i, end]);
            i = skipSpace(code, end + 1);
        }
    }
    const inNested = (at) => nested.some(([a, b]) => at > a && at < b);

    /** The Buttons in code[from, to) outside `skip` ranges. */
    const buttons = (from, to, placement, skip) => {
        const re = /\bButton\b/g;
        re.lastIndex = from;
        let m;
        while ((m = re.exec(code)) && m.index < to) {
            if (seen.has(m.index) || inNested(m.index) || skip.some(([a, b]) => m.index > a && m.index < b)) continue;
            let i = skipSpace(code, m.index + m[0].length);
            let args = '';
            let hasAction = false;
            if (code[i] === '(') {
                const end = closingBracket(code, i);
                if (end < 0) continue;
                args = kept.slice(i + 1, end);
                hasAction = /\baction\s*:/.test(code.slice(i + 1, end));
                i = skipSpace(code, end + 1);
            } else if (code[i] !== '{') continue;
            const closures = [];
            while (i < code.length) {
                const name = /^(\w+)\s*:\s*\{/.exec(code.slice(i, i + 40));
                if (name) i += name[0].length - 1;
                if (code[i] !== '{') break;
                const end = closingBracket(code, i);
                if (end < 0) break;
                closures.push({ name: name ? name[1] : null, text: kept.slice(i + 1, end) });
                i = skipSpace(code, end + 1);
                if (!name && hasAction) break;
            }
            const labelClosure = closures.find((c) => c.name === 'label') || (hasAction ? closures[0] : null);
            const label = `${args} ${labelClosure ? labelClosure.text : ''}`;
            if (/systemImage\s*:|\bImage\s*\(|\bLabel\s*\(|\bimage\s*:/.test(label)) continue;
            // the title argument's own literal, or a Text in the label
            const titled = CLOSE_WORD.exec(args.split(/\b(?:role|action)\s*:/)[0])
                || (labelClosure && new RegExp(`\\bText\\s*\\(\\s*(?:verbatim\\s*:\\s*)?${CLOSE_WORD.source}`).exec(labelClosure.text));
            if (!titled) continue;
            seen.add(m.index);
            hits.push({ line: lineAt(code, m.index), word: titled[1], placement });
        }
    };

    const items = [];
    const itemRe = /\bToolbarItem(?:Group)?\s*\(/g;
    let m;
    while ((m = itemRe.exec(code))) {
        const open = m.index + m[0].length - 1;
        const close = closingBracket(code, open);
        if (close < 0) continue;
        const placement = (/\bplacement\s*:\s*\.(\w+)/.exec(code.slice(open, close)) || [null, 'automatic'])[1];
        const body = skipSpace(code, close + 1);
        if (code[body] !== '{') continue;
        const end = closingBracket(code, body);
        if (end < 0) continue;
        items.push([body, end]);
        if (BAR_PLACEMENTS.has(placement)) buttons(body, end, placement, []);
    }
    const barRe = /\.toolbar\s*(?:\(\s*content\s*:\s*)?\{/g;
    while ((m = barRe.exec(code))) {
        const open = m.index + m[0].length - 1;
        const end = closingBracket(code, open);
        if (end >= 0) buttons(open, end, 'automatic', items);
    }
    return hits;
}

/** A file a rule names that is gone: the rule must be updated with it. */
const missing = (file) => [{ file, line: 1, found: 'file not found (moved or renamed? update scripts/check-apple-rules.js)' }];

// ---------------------------------------------------------------- pbxproj

/** project.pbxproj's objects: { id: { id, isa, body, offset (of body in text) } }. */
function pbxObjects(text) {
    const objects = {};
    const re = /^\t\t([0-9A-Fa-f]{24}) (?:\/\*.*?\*\/ )?= \{\n([\s\S]*?)\n\t\t\};$/gm;
    let m;
    while ((m = re.exec(text))) {
        const body = m[2];
        const isa = (body.match(/^\t\t\tisa = (\w+);/m) || [])[1];
        objects[m[1]] = { id: m[1], isa, body, offset: m.index + m[0].indexOf(body) };
    }
    return objects;
}

/** An object's scalar field (`name = BABOnline;`), unquoted. */
const pbxField = (obj, key) => {
    const m = obj.body.match(new RegExp(`^\\t\\t\\t${key} = (.*);$`, 'm'));
    return m ? m[1].replace(/\s*\/\*.*?\*\/\s*/g, '').replace(/^"(.*)"$/, '$1') : null;
};
/** An object's list field (`buildConfigurations = ( <id>, … );`, comments dropped): the ids or names. */
const pbxList = (obj, key) => {
    const m = obj.body.match(new RegExp(`^\\t\\t\\t${key} = \\(\\n([\\s\\S]*?)\\n\\t\\t\\t\\);`, 'm'));
    if (!m) return null;
    return m[1].split('\n').map((l) => l.trim().replace(/\s*\/\*.*?\*\/\s*/g, '').replace(/,$/, '').replace(/^"(.*)"$/, '$1')).filter(Boolean);
};
/** A build configuration's settings: [{ key, value, line }] (scalar values; lists skipped). */
function pbxSettings(text, config) {
    const m = config.body.match(/^\t\t\tbuildSettings = \{\n([\s\S]*?)\n\t\t\t\};/m);
    if (!m) return [];
    const start = config.offset + config.body.indexOf(m[1]);
    const out = [];
    let at = 0;
    for (const raw of m[1].split('\n')) {
        const s = raw.match(/^\t\t\t\t(?:"([^"]+)"|([^\s"=]+)) = (.*);$/);
        if (s) out.push({ key: s[1] || s[2], value: s[3].replace(/^"(.*)"$/, '$1'), line: lineAt(text, start + at) });
        at += raw.length + 1;
    }
    return out;
}

/** The native targets: [{ id, name, configs: [{ name, settings, line }] }]; and the project's configs. */
function pbxTargets(text) {
    const objects = pbxObjects(text);
    const configsOf = (listId) => {
        const list = objects[listId];
        return ((list && pbxList(list, 'buildConfigurations')) || []).map((id) => objects[id]).filter(Boolean)
            .map((c) => ({ name: pbxField(c, 'name'), settings: pbxSettings(text, c), line: lineAt(text, c.offset) }));
    };
    const targets = Object.values(objects).filter((o) => o.isa === 'PBXNativeTarget').map((t) => ({
        id: t.id, name: pbxField(t, 'name'), line: lineAt(text, t.offset), configs: configsOf(pbxField(t, 'buildConfigurationList')),
    }));
    const project = Object.values(objects).find((o) => o.isa === 'PBXProject');
    return { objects, targets, projectConfigs: project ? configsOf(pbxField(project, 'buildConfigurationList')) : [] };
}

// ---------------------------------------------------------------- the rules

const IOS = 'iOSClient/CLAUDE.md';
const APP_EXTENSIONS = new Set(['swift', 'json', 'svg', 'png', 'm4a', 'xcprivacy', 'plist', 'entitlements']);

/**
 * Each rule: `id` (named in the output), `rule` (one sentence: what and why), `doc` (where it
 * is explained) and `check(tree)` → [{ file, line, found }].
 */
const RULES = [
    {
        id: 'socket-no-reconnect',
        rule: 'Never reconnect an existing SocketManager (reconnect(), leaveNamespace / joinNamespace): its uncancellable backoff loses the namespace connect; recover with SocketService.forceReconnect, which builds a new manager.',
        doc: `${IOS}, "iOS reconnect after a background"`,
        check: (tree) => swiftMatches(tree, {
            prefixes: [APP, ...TEST_DIRS],
            re: /\.\s*(?:reconnect\s*\(\s*\)|leaveNamespace\s*\(|joinNamespace\s*\()/g,
        }).map((h) => ({ ...h, found: h.text })),
    },
    {
        id: 'socket-off-by-id',
        rule: 'Remove socket handlers by id (off(id:)), never off(event), which also drops the router\'s stateSnapshot handler.',
        doc: `${IOS}, "iOS reconnect after a background"`,
        check: (tree) => swiftMatches(tree, {
            prefixes: [APP, ...TEST_DIRS],
            re: /(?<!\bfunc\s{1,20})\boff\s*\((?!\s*id\s*:)/g,
        }).map((h) => ({ ...h, found: h.lineText })),
    },
    {
        id: 'app-folder-ships',
        rule: `Every file under ${APP} is bundled into the app (a synchronized folder), so it holds only app files (${[...APP_EXTENSIONS].join(', ')}); notes and scripts live outside it.`,
        doc: `${IOS}, intro and "iOS project"`,
        check: (tree) => tree.tracked().filter((f) => f.startsWith(APP)).filter((f) => {
            const base = path.posix.basename(f);
            const ext = base.includes('.') ? base.slice(base.lastIndexOf('.') + 1) : '';
            return !APP_EXTENSIONS.has(ext);
        }).map((file) => ({ file, line: 1, found: 'not an app file type' })),
    },
    {
        id: 'unique-bundle-basenames',
        rule: 'Files in BABOnlineTests / BABOnlineUITests are flattened into the test bundle, so every non-Swift file basename in a test folder is unique (else Xcode fails with "Multiple commands produce"); a .swift basename is unique within its target folder.',
        doc: `${IOS}, "iOS project"; docs/ios-development.md, "Tests (BABOnlineTests)"`,
        check: (tree) => {
            const out = [];
            const dupes = (files) => {
                const by = new Map();
                for (const f of files) {
                    const b = path.posix.basename(f);
                    by.set(b, [...(by.get(b) || []), f]);
                }
                return [...by.values()].filter((l) => l.length > 1);
            };
            for (const dir of TEST_DIRS) {
                const files = tree.tracked().filter((f) => f.startsWith(dir));
                for (const group of dupes(files.filter((f) => !f.endsWith('.swift')))) {
                    group.slice(1).forEach((file) => out.push({ file, line: 1, found: `same basename as ${group[0]}` }));
                }
            }
            for (const dir of [APP, ...TEST_DIRS]) {
                for (const group of dupes(tree.tracked().filter((f) => f.startsWith(dir) && f.endsWith('.swift')))) {
                    group.slice(1).forEach((file) => out.push({ file, line: 1, found: `same .swift basename as ${group[0]}` }));
                }
            }
            return out;
        },
    },
    {
        id: 'no-confirmation-dialog',
        rule: 'Never .confirmationDialog (it renders as an anchored popover): confirms go through LeaveAlertPresenter\'s centred alert.',
        doc: `${IOS}, "iOS lobbies and main room"`,
        check: (tree) => swiftMatches(tree, { prefixes: [APP], re: /\bconfirmationDialog\b/g })
            .map((h) => ({ ...h, found: h.text })),
    },
    {
        id: 'sheet-close-in-the-bar',
        rule: 'An iOS sheet\'s close or cancel is SheetCloseButton (the system xmark) in .cancellationAction, and a committing action (save, apply) is Button(role: .confirm) (the system checkmark) or an icon Button with a title; never a text Close / Cancel / Done / Back / OK in the toolbar: the closed Duo\'s vertical bar takes only icons, so a text item stays at the sheet\'s top left or right.',
        doc: `${IOS}, "iOS project"`,
        check: (tree) => swiftUnder(tree, [APP]).flatMap((file) => {
            const v = views(tree, file);
            if (!v.iosExcluded) v.iosExcluded = excludedLines(v.code, 'iOS');
            return toolbarTextButtons(v).filter((h) => !v.iosExcluded[h.line - 1]).map((h) => ({
                file,
                line: h.line,
                found: `a text "${h.word}" in a .${h.placement} toolbar item (${h.placement === 'confirmationAction'
                    ? 'if it commits, Button(role: .confirm); if it only closes, SheetCloseButton in .cancellationAction'
                    : 'SheetCloseButton'})`,
            }));
        }),
    },
    {
        id: 'navigation-stack-on-mac',
        rule: 'NavigationStack, never NavigationView, in code macOS compiles (on the Mac NavigationView is a sidebar split); NavigationView only in an #if branch that excludes macOS.',
        doc: `${IOS}, "macOS app" (Windows, sheets and native controls)`,
        check: (tree) => swiftMatches(tree, { prefixes: [APP, ...TEST_DIRS], re: /\bNavigationView\b/g, macOSOnly: true })
            .map((h) => ({ ...h, found: h.text })),
    },
    {
        id: 'mac-app-commands-inside-inject',
        rule: 'In BABOnlineApp\'s macOS scene, .macAppCommands() sits on ContentView() before .inject(graph), whose environment objects it reads; outside it the app traps at launch and no unit test sees it.',
        doc: `${IOS}, "macOS app" (Code and project)`,
        check: (tree) => {
            const file = `${APP}BABOnlineApp.swift`;
            const v = views(tree, file);
            if (!v) return missing(file);
            const excluded = excludedLines(v.code, 'macOS');
            const mac = v.code.split('\n').map((l, i) => (excluded[i] ? ' '.repeat(l.length) : l)).join('\n');
            const content = mac.search(/\bContentView\s*\(\s*\)/);
            if (content < 0) return [{ file, line: 1, found: 'no ContentView() in the code macOS compiles' }];
            const after = (re) => { const i = mac.slice(content).search(re); return i < 0 ? -1 : content + i; };
            const commands = after(/\.\s*macAppCommands\s*\(\s*\)/);
            const inject = after(/\.\s*inject\s*\(\s*graph\s*\)/);
            if (commands < 0) return [{ file, line: lineAt(mac, content), found: 'ContentView() without .macAppCommands()' }];
            if (inject >= 0 && commands > inject) return [{ file, line: lineAt(mac, commands), found: '.macAppCommands() after .inject(graph)' }];
            return [];
        },
    },
    {
        id: 'pasteboard-through-platform',
        rule: 'The app writes the pasteboard only in Platform/Pasteboard*.swift (Pasteboard.copySecret: concealed type, current host only, cleared at expiry), so the admin reset link is never copied any other way.',
        doc: `${IOS}, "macOS app" (Windows, sheets and native controls)`,
        check: (tree) => swiftMatches(tree, {
            prefixes: [APP],
            re: /\b(?:NSPasteboard|UIPasteboard)\s*(?:\.\s*general\b|\()|\.\s*(?:setString|clearContents|writeObjects)\s*\(/g,
            allow: (file) => /^iOSClient\/BABOnline\/Platform\/Pasteboard[^/]*\.swift$/.test(file),
        }).map((h) => ({ ...h, found: h.text })),
    },
    {
        id: 'cut-draw-through-emitter',
        rule: 'Every c2s cut draw goes through TournamentEmitter.cutForABuckDraw, which also ends the away strikes (GameAttentionWatcher.cutDrawSent).',
        doc: `${IOS}, "macOS app" (Main room and lobbies)`,
        check: (tree) => [
            ...swiftMatches(tree, {
                prefixes: [APP],
                re: /\bSocketEvents\s*\.\s*Client\s*\.\s*cutForABuckDraw\b/g,
                allow: (file) => file === `${APP}Networking/Emitters/TournamentEmitter.swift` || /^iOSClient\/BABOnline\/Debug\/UIFixture[^/]*\.swift$/.test(file),
            }),
            ...swiftMatches(tree, {
                prefixes: [APP],
                view: 'literals',
                re: /"cutForABuckDraw"/g,
                allow: (file) => file === `${APP}Constants/SocketEvents.swift`,
            }),
        ].map((h) => ({ ...h, found: h.text })),
    },
    {
        id: 'mac-native-targets-only',
        rule: 'The Mac app is the iOS targets built natively for macOS: never Catalyst or Designed for iPad (SUPPORTS_MACCATALYST and SUPPORTS_MAC_DESIGNED_FOR_IPHONE_IPAD = NO, set on the app target), no macOS-only target (SDKROOT = macosx), and the Mac Debug bundle id is com.bab-online.BABOnline.dev.',
        doc: `${IOS}, "macOS app" (Code and project); docs/claude/mac-app.md, "Project, targets and build settings"`,
        check: (tree) => {
            const text = tree.read(PBXPROJ);
            if (text == null) return missing(PBXPROJ);
            const { targets, projectConfigs } = pbxTargets(text);
            const out = [];
            const all = [...targets.flatMap((t) => t.configs), ...projectConfigs];
            for (const c of all) {
                for (const s of c.settings) {
                    if (/^SUPPORTS_(MACCATALYST|MAC_DESIGNED_FOR_IPHONE_IPAD)\b/.test(s.key) && s.value !== 'NO') out.push({ file: PBXPROJ, line: s.line, found: `${s.key} = ${s.value}` });
                    if (/^SDKROOT\b/.test(s.key) && /^macosx/.test(s.value)) out.push({ file: PBXPROJ, line: s.line, found: `${s.key} = ${s.value}` });
                }
            }
            const app = targets.find((t) => t.name === APP_TARGET);
            if (!app) return [...out, { file: PBXPROJ, line: 1, found: `no ${APP_TARGET} target` }];
            for (const c of app.configs) {
                for (const key of ['SUPPORTS_MACCATALYST', 'SUPPORTS_MAC_DESIGNED_FOR_IPHONE_IPAD']) {
                    if (!c.settings.some((s) => s.key === key)) out.push({ file: PBXPROJ, line: c.line, found: `${APP_TARGET} ${c.name} does not set ${key} = NO` });
                }
            }
            const debug = app.configs.find((c) => c.name === 'Debug');
            const id = debug && debug.settings.find((s) => s.key === 'PRODUCT_BUNDLE_IDENTIFIER[sdk=macosx*]');
            if (!id || id.value !== 'com.bab-online.BABOnline.dev') {
                out.push({ file: PBXPROJ, line: id ? id.line : debug ? debug.line : 1, found: `${APP_TARGET} Debug PRODUCT_BUNDLE_IDENTIFIER[sdk=macosx*] is ${id ? id.value : 'not set'}` });
            }
            return out;
        },
    },
    {
        id: 'voice-room-change-from-socket',
        rule: 'Voice room changes (VoiceChatManager.changeRoom) happen in the socket\'s event order, from Networking/Handlers/, never at a screen\'s onAppear / onDisappear (buffered peers would be dropped).',
        doc: 'docs/claude/voice.md, "iOS tournament voice"',
        check: (tree) => swiftMatches(tree, {
            prefixes: [APP],
            re: /\bchangeRoom\s*\(/g,
            allow: (file, h) => file.startsWith(`${APP}Networking/Handlers/`) || file === `${APP}Voice/VoiceChatManager.swift`,
        }).map((h) => ({ ...h, found: h.lineText })),
    },
    {
        id: 'info-plist-not-a-resource',
        rule: 'Info.plist stays in the BABOnline folder\'s membershipExceptions (PBXFileSystemSynchronizedBuildFileExceptionSet of the BABOnline target), so it is used through INFOPLIST_FILE and never copied as a bundle resource; and the project has no XcodeGen spec (iOSClient/project.yml).',
        doc: 'docs/claude/ios-project.md, "Xcode project layout"; docs/ios-development.md, "iOS project layout"',
        check: (tree) => {
            const out = [];
            if (tree.tracked().includes('iOSClient/project.yml')) out.push({ file: 'iOSClient/project.yml', line: 1, found: 'an XcodeGen spec' });
            const text = tree.read(PBXPROJ);
            if (text == null) return [...out, ...missing(PBXPROJ)];
            const { objects, targets } = pbxTargets(text);
            const app = targets.find((t) => t.name === APP_TARGET);
            const folder = Object.values(objects).find((o) => o.isa === 'PBXFileSystemSynchronizedRootGroup' && pbxField(o, 'path') === APP_TARGET);
            const sets = ((folder && pbxList(folder, 'exceptions')) || []).map((id) => objects[id])
                .filter((o) => o && o.isa === 'PBXFileSystemSynchronizedBuildFileExceptionSet' && app && pbxField(o, 'target') === app.id);
            if (!sets.some((o) => (pbxList(o, 'membershipExceptions') || []).includes('Info.plist'))) {
                out.push({ file: PBXPROJ, line: sets[0] ? lineAt(text, sets[0].offset) : folder ? lineAt(text, folder.offset) : 1, found: 'Info.plist is not in the BABOnline folder\'s membershipExceptions for the BABOnline target' });
            }
            return out;
        },
    },
    {
        id: 'mac-ui-plan-lock',
        rule: 'Only BABOnlineUI-macOS.xctestplan sets TEST_RUNNER_BAB_MAC_UI (no plan sets the at-the-keyboard escape, and no scheme sets either), and it is never the scheme\'s default plan, so a plain test run never drives the Mac\'s cursor.',
        doc: 'docs/claude/mac-testing.md, "macOS UI tests: the VM and the four locks"',
        check: (tree) => {
            const out = [];
            const envKeys = (node, acc = []) => {
                if (Array.isArray(node)) node.forEach((n) => envKeys(n, acc));
                else if (node && typeof node === 'object') {
                    for (const [k, v] of Object.entries(node)) {
                        if (k === 'environmentVariableEntries' && Array.isArray(v)) v.forEach((e) => e && e.key && acc.push(e.key));
                        else envKeys(v, acc);
                    }
                }
                return acc;
            };
            const keyLine = (text, key) => { const i = text.indexOf(`"${key}"`); return i < 0 ? 1 : lineAt(text, i); };
            const plans = tree.tracked().filter((f) => f.endsWith('.xctestplan') && f.startsWith('iOSClient/'));
            for (const file of plans) {
                const text = tree.read(file);
                let json;
                try { json = JSON.parse(text); } catch (e) { out.push({ file, line: 1, found: `not JSON (${e.message})` }); continue; }
                for (const key of envKeys(json)) {
                    if (/^(TEST_RUNNER_)?BAB_MAC_UI_AT_KEYBOARD$/.test(key)) out.push({ file, line: keyLine(text, key), found: `sets ${key}` });
                    else if (/^(TEST_RUNNER_)?BAB_MAC_UI$/.test(key) && path.posix.basename(file) !== MAC_UI_PLAN) out.push({ file, line: keyLine(text, key), found: `sets ${key}` });
                }
            }
            for (const file of tree.tracked().filter((f) => f.endsWith('.xcscheme') && f.startsWith('iOSClient/'))) {
                const text = tree.read(file);
                const env = text.search(/\bBAB_MAC_UI/);
                if (env >= 0) out.push({ file, line: lineAt(text, env), found: 'the scheme sets BAB_MAC_UI…' });
                const re = /<TestPlanReference\b([^>]*)>/g;
                let m;
                while ((m = re.exec(text))) {
                    if (/\bdefault\s*=\s*"YES"/.test(m[1]) && m[1].includes(MAC_UI_PLAN)) out.push({ file, line: lineAt(text, m.index), found: `${MAC_UI_PLAN} is the default plan` });
                }
            }
            return out;
        },
    },
    {
        id: 'mac-ci-never-on-push',
        rule: 'A workflow with a macOS runner (macos-* / xcode-*) never runs on push or on a schedule: Railway waits for every check suite of a main commit, and a slow macOS job must never hold a deploy (pull requests and manual runs only).',
        doc: 'docs/claude/mac-testing.md, "Builds and CI (apple.yml)"',
        check: (tree) => tree.tracked().filter((f) => /^\.github\/workflows\/[^/]+\.ya?ml$/.test(f)).flatMap((file) => {
            const lines = tree.read(file).split('\n');
            if (!lines.some((l) => /^\s+runs-on\s*:.*\b(macos|xcode)/i.test(l))) return [];
            const start = lines.findIndex((l) => /^["']?on["']?\s*:/.test(l));
            if (start < 0) return [];
            const out = [];
            const inline = lines[start].replace(/^["']?on["']?\s*:/, '').replace(/#.*$/, '');
            if (/\b(push|schedule)\b/.test(inline)) out.push({ file, line: start + 1, found: `on: ${inline.trim()}` });
            let indent = null;
            for (let i = start + 1; i < lines.length; i += 1) {
                const l = lines[i];
                if (/^\S/.test(l) && !/^#/.test(l)) break;
                const m = l.match(/^(\s+)(?:-\s*)?["']?(\w+)["']?\s*(?::|$)/);
                if (!m || /^\s*#/.test(l)) continue;
                if (indent === null) indent = m[1].length;
                if (m[1].length === indent && (m[2] === 'push' || m[2] === 'schedule')) out.push({ file, line: i + 1, found: `on: ${m[2]}` });
            }
            return out;
        }),
    },
    {
        id: 'one-main-window',
        rule: 'macOS compiles one scene with ContentView (BABOnlineApp\'s Window("BAB Online", id: "main")) and no WindowGroup: one socket per process means one ContentView.',
        doc: 'docs/claude/mac-app.md, "App delegate and the main window"',
        check: (tree) => {
            const out = [];
            const groups = swiftMatches(tree, { prefixes: [APP], re: /\bWindowGroup\b/g, macOSOnly: true });
            groups.forEach((h) => out.push({ ...h, found: 'WindowGroup in code macOS compiles' }));
            const contents = swiftMatches(tree, { prefixes: [APP], re: /\bContentView\s*\(/g, macOSOnly: true });
            contents.slice(1).forEach((h) => out.push({ ...h, found: `a second ContentView( in code macOS compiles (first: ${contents[0].file}:${contents[0].line})` }));
            return out;
        },
    },
    {
        id: 'one-version-everywhere',
        rule: 'MARKETING_VERSION and CURRENT_PROJECT_VERSION each have one value in every configuration of every target (bumped together in the BABOnline target\'s Debug and Release, the test targets kept in step; a release that overrides them does so on the command line), and Info.plist reads them as $(MARKETING_VERSION) / $(CURRENT_PROJECT_VERSION).',
        doc: 'docs/ios-releases.md, "Version and build number"',
        check: (tree) => {
            const text = tree.read(PBXPROJ);
            if (text == null) return missing(PBXPROJ);
            const { targets } = pbxTargets(text);
            const out = [];
            for (const key of ['MARKETING_VERSION', 'CURRENT_PROJECT_VERSION']) {
                const all = targets.flatMap((t) => t.configs.flatMap((c) => c.settings.filter((s) => s.key === key || s.key.startsWith(`${key}[`))
                    .map((s) => ({ ...s, where: `${t.name} ${c.name}` }))));
                const first = all[0];
                all.filter((s) => s.value !== first.value).forEach((s) => out.push({ file: PBXPROJ, line: s.line, found: `${s.where} ${s.key} = ${s.value}, not ${first.value} (${first.where})` }));
                const app = targets.find((t) => t.name === APP_TARGET);
                for (const c of (app ? app.configs : [])) {
                    if (!c.settings.some((s) => s.key === key)) out.push({ file: PBXPROJ, line: c.line, found: `${APP_TARGET} ${c.name} does not set ${key}` });
                }
            }
            const plist = tree.read(INFO_PLIST);
            if (plist == null) return [...out, ...missing(INFO_PLIST)];
            for (const [key, want] of [['CFBundleShortVersionString', '$(MARKETING_VERSION)'], ['CFBundleVersion', '$(CURRENT_PROJECT_VERSION)']]) {
                const m = plist.match(new RegExp(`<key>${key}</key>\\s*<string>([^<]*)</string>`));
                if (!m || m[1] !== want) out.push({ file: INFO_PLIST, line: m ? lineAt(plist, m.index) : 1, found: `${key} is ${m ? m[1] : 'missing'}, not ${want}` });
            }
            return out;
        },
    },
    {
        id: 'no-screenshots-in-repo',
        rule: 'Screenshots and test results are review material, never committed: no FixtureScreenshotTests image (<pose>-<fixture>-screen<i>-<WxH>.png) and no .xcresult bundle in the repo.',
        doc: 'docs/ios-development.md, "UI tests and screenshots (BABOnlineUITests)"',
        check: (tree) => tree.tracked().filter((f) => /-screen\d+-\d+x\d+\.(png|jpe?g)$/i.test(f) || /\.xcresult(\/|$)/.test(f))
            .map((file) => ({ file, line: 1, found: 'a screenshot or test result' })),
    },
    {
        id: 'turn-notifications-one-path',
        rule: 'Every user notification goes through TurnNotifications.post(title:) (Platform/TurnAttention+macOS.swift, identifier "bab.turn"), and the settings keys stay "macBouncesOnTurn" / "macNotifiesOnTurn" (renaming one loses every user\'s choice).',
        doc: `${IOS}, "macOS app" (Main room and lobbies); docs/claude/mac-app.md, "Voice and attention"`,
        check: (tree) => {
            const attention = `${APP}Platform/TurnAttention+macOS.swift`;
            const settings = `${APP}State/MacSettings.swift`;
            const out = swiftMatches(tree, {
                prefixes: [APP],
                re: /\bUNNotificationRequest\s*\(/g,
                allow: (file) => file === attention,
            }).map((h) => ({ ...h, found: 'UNNotificationRequest outside TurnNotifications' }));
            const need = (file, re, what) => {
                const v = views(tree, file);
                if (!v) { out.push(...missing(file)); return; }
                if (!re.test(v.kept)) out.push({ file, line: 1, found: `no ${what}` });
            };
            need(attention, /\bstatic\s+let\s+identifier\s*=\s*"bab\.turn"/, 'static let identifier = "bab.turn"');
            need(settings, /\bstatic\s+let\s+bouncesOnTurn\s*=\s*"macBouncesOnTurn"/, 'static let bouncesOnTurn = "macBouncesOnTurn"');
            need(settings, /\bstatic\s+let\s+notifiesOnTurn\s*=\s*"macNotifiesOnTurn"/, 'static let notifiesOnTurn = "macNotifiesOnTurn"');
            return out;
        },
    },
    {
        id: 'game-screens-lobby-link',
        rule: 'GameScreen (GameContainerView.swift) and GameEndView read LobbyState through @Environment(\\.lobbyStateLink), never @EnvironmentObject, so lobby events behind the table or the results do not rebuild them.',
        doc: `${IOS}, "iOS family lobbies"`,
        check: (tree) => [`${APP}Views/Game/GameContainerView.swift`, `${APP}Views/Game/GameEndView.swift`].flatMap((file) => {
            if (!views(tree, file)) return missing(file);
            return swiftMatches(tree, {
                prefixes: [file],
                re: /@EnvironmentObject\s+(?:(?:private|fileprivate|internal|public)\s*(?:\(\s*set\s*\)\s*)?)*var\s+\w+\s*:\s*LobbyState\b/g,
            }).map((h) => ({ ...h, found: h.text }));
        }),
    },
    {
        id: 'lobby-header-no-view-that-fits',
        rule: 'LobbyHeaderView picks its layout by measured width, never ViewThatFits (its sizing passes leak frames).',
        doc: `${IOS}, "iOS family lobbies"`,
        check: (tree) => {
            const file = `${APP}Views/GameLobby/LobbyHeaderView.swift`;
            if (!views(tree, file)) return missing(file);
            return swiftMatches(tree, { prefixes: [file], re: /\bViewThatFits\b/g }).map((h) => ({ ...h, found: h.text }));
        },
    },
];

/** Every problem in `tree`: [{ id, file, line, found, rule, doc }], sorted by rule then place. */
function runRules(tree = diskTree(), rules = RULES) {
    return rules.flatMap((r) => r.check(tree).map((p) => ({ id: r.id, file: p.file, line: p.line, found: p.found, rule: r.rule, doc: r.doc })));
}

/** One problem as a line: where, what was found, the rule and where it is documented. */
const formatProblem = (p) => `${p.file}:${p.line}: [${p.id}] ${p.found}. ${p.rule} (${p.doc})`;

if (require.main === module) {
    if (process.argv.includes('--list')) {
        for (const r of RULES) console.log(`${r.id}: ${r.rule} (${r.doc})`);
        process.exit(0);
    }
    const problems = runRules();
    if (problems.length) {
        problems.forEach((p) => console.error(formatProblem(p)));
        console.error(`\n${problems.length} Apple rule violation(s). Each line names the rule and the doc that explains it; \`node scripts/check-apple-rules.js --list\` lists them all.`);
        process.exit(1);
    }
    console.log(`Apple source and project rules: ok (${RULES.length} rules)`);
}

module.exports = { RULES, runRules, formatProblem, diskTree, memoryTree, overlayTree, swiftViews, pbxTargets };
